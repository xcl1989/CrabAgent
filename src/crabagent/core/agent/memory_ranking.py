"""Pure eligibility and fusion policy; no database access or prompt mutation."""

import math
import re
from collections.abc import Sequence
from collections.abc import Set as AbstractSet
from dataclasses import dataclass
from heapq import nsmallest

from crabagent.core.agent.lesson_dedup import looks_like_meta_lesson
from crabagent.core.agent.memory_lifecycle import classify

# Ignore directory/user names without losing the extension or filename.
_PATH = re.compile(r"(?<![\w:])(?:[a-z]:)?(?:[/\\][a-z0-9_.~@+-]+){2,}[/\\]([a-z0-9_.@+-]+)", re.I)


def _normalize_query(query: str) -> str:
    # A versioned distribution filename mostly identifies the current project,
    # not the topic. Keep its file type; keep ordinary source filenames intact.
    def filename(match):
        # A dated note's year is not independent evidence for a release note.
        name = re.sub(r"[-_]\d{4}[-_]\d{2}[-_]\d{2}(?=\.)", "", match[1])
        if re.search(r"[-_]v?\d+\.\d+.*\.[a-z0-9]+$", name):
            name = name.rsplit(".", 1)[1]
        return " " + name

    return _PATH.sub(filename, query[:2048].casefold())


@dataclass(frozen=True)
class LexicalHit:
    exact: bool
    coverage: float
    strength: float
    topical: frozenset[str]
    local: bool

    def sort_key(self):
        return not self.exact, -(self.coverage + 0.02 * self.local), -self.strength


_TROUBLE = re.compile(r"报错|错误|故障|失败|异常|为啥|为什么|打不开|无法|不能|error|failed|crash", re.I)


def _exact_key(key, query):
    return len(key) >= 3 and bool(re.search(r"(?<![a-z0-9_])" + re.escape(key) + r"(?![a-z0-9_])", query))


def intent_pool(pool, query):
    """Do not turn a failure report into a request to execute a routine.

    Keep technical notes and troubleshooting preferences. Explicit keys
    always remain available. This filter applies to both retrieval channels.
    """
    # Quarantine old automatic draft fragments without deleting user data.
    pool = {
        uid: row
        for uid, row in pool.items()
        if not (
            row.memory_type in {"agent_lesson", "lesson"}
            and (row.source == "llm" or ":llm:" in row.key)
            and looks_like_meta_lesson(row.content)
        )
    }
    # Exclude stale status before lexical top-k and semantic runner-up checks.
    pool = {
        uid: row for uid, row in pool.items()
        if classify(row).weight() or _exact_key((row.key or "").casefold(), query)
    }
    if not _TROUBLE.search(query):
        return pool
    return {
        uid: source
        for uid, source in pool.items()
        if source.memory_type not in {"user_preference", "user_profile"}
        or (source.key and source.key.casefold() in query)
        or not re.search(r"流程|重新构建|重新打包|每次|默认|always|workflow", source.content or "", re.I)
        or _TROUBLE.search(source.content or "")
    }


def fuse(pool, ranked, vector, workspace, limit, threshold, *, trace=None):
    """Rank only eligible candidates. Exact keys win; weak vectors may
    corroborate a lexical hit, but cannot independently fill empty slots.
    """
    lexical = {source.memory_uid: hit for hit, source in ranked}
    used_vectors = {}
    exact = set()
    scores = {}
    evidence = {}
    for i, (rank, source) in enumerate(ranked):
        uid = source.memory_uid
        if rank.exact:
            exact.add(uid)
        evidence[uid] = rank.topical
        coverage = rank.coverage
        scores[uid] = (0.7 + 0.6 * coverage) / (60 + i)

    # BGE returns fairly high cosine scores even for neighbouring topics.
    # Require both absolute confidence and separation for paraphrases.
    semantic = sorted(
        ((uid, sim) for uid, sim in vector.items() if uid in pool and math.isfinite(sim)), key=lambda row: -row[1]
    )
    for i, (uid, sim) in enumerate(semantic):
        path = pool[uid].workspace_path
        minimum = threshold + (0.15 if path and workspace and path != workspace else 0)
        if sim < minimum:
            continue
        if uid not in scores:
            runner_up = semantic[1][1] if len(semantic) > 1 else 0
            if sim < 0.80 and (i or sim < 0.70 or sim - runner_up < 0.04):
                continue
        used_vectors[uid] = sim
        scores[uid] = scores.get(uid, 0) + (1 + sim - minimum) / (60 + i)

    lifecycles = {uid: classify(pool[uid]) for uid in scores}
    for uid, life in lifecycles.items():
        scores[uid] *= life.weight(uid in exact)

    def order(uid):
        source = pool[uid]
        local = bool(workspace and source.workspace_path == workspace)
        return uid not in exact, -scores[uid], not local, -(source.importance or 0), uid

    selected = []
    seen = set()
    covered = {}
    for uid in sorted(scores, key=order):
        if not scores[uid]:
            continue
        source = pool[uid]
        text = " ".join((source.content or "").split())
        if text in seen and uid not in exact:
            continue
        # Repeated preferences often have different generated keys and
        # phrasing but add no new query evidence. Never collapse exact keys.
        signature = (source.memory_type, source.scope, source.workspace_path)
        preference = source.memory_type in {"user_preference", "user_profile"}
        if preference and evidence.get(uid) and uid not in exact:
            if any(evidence[uid] <= prior for prior in covered.get(signature, ())):
                continue
            covered.setdefault(signature, []).append(evidence[uid])
        seen.add(text)
        selected.append(source)
        if trace is not None:
            hit = lexical.get(uid)
            trace[source.id] = {
                "exact": uid in exact,
                "lifecycle": lifecycles[uid].kind,
                "mixed_status": lifecycles[uid].mixed,
                "age_days": lifecycles[uid].age_days,
                "time_weight": lifecycles[uid].weight(uid in exact),
                "terms": sorted(hit.topical) if hit else [],
                "similarity": round(used_vectors[uid], 3) if uid in used_vectors else None,
            }
        if len(selected) >= limit:
            break
    return selected


# Chinese words that carry no topical signal; they match almost any request.
# With jieba segmentation these are whole words, so the list is small and
# stable (unlike the open-ended set of cross-word bigram fragments).
_STOP_BIGRAMS = frozenset(
    "一个 这个 那个 问题 需要 可以 应该 我们 你们 他们 一下 一些 什么 怎么 为什么 是否 不要 "
    "没有 就是 还是 但是 因为 所以 如果 然后 现在 之后 之前 时候 开始 进行 使用 提供 支持 实现 "
    "功能 内容 用户 消息 显示 前端 后端 修改 调整 处理 相关 部分 情况 方式 方法 配置 设置 "
    "一般 专门 操作 帮我 看看 有没 有没有 不好 不太 可能 太可 或者 来放 这边 那边 文件 东西 "
    "目前 已经 以及 方面 记录 数据 信息 结果 效果 质量 优化 方案 卡片 文档".split()
    # Conversational acknowledgements / backchannels. A turn that is only one
    # of these ("不用。", "好的", "行") carries no topic at all.
    + "不用 好的 行吧 好吧 可以 那行 没问题 谢谢 继续 知道 明白 懂了 嗯哦 好嘞 不用了 "
    "等等 等一下 等下 慢着 停 一下 先不 先不用 算了 还是 吧 呢 啊 哦 嗯 好的呀".split()
    + "关于 其他 所有 通过 这里 单独 提示 重新 感觉 比较 整个 结构 系统 为啥 想要 地方 事项 现在 查看".split()
    # Temporal / sequencing words. "后续" matched two unrelated memories in
    # production on the turn "后续问题需要处理一下。" and pulled them in.
    + "后续 接着 随后 后面 前面 刚才 刚刚 接下来 以后 从此 自此 当时 原来 本来 之后 之前".split()
    # Perception verbs name an action, never a subject. "已经看到窗口了" (the
    # app window appeared) matched a memory about "seeing" thinking blocks in
    # the frontend; the verb carried the hit on its own.
    + "看到 看见 听到 收到 发现 找到 打开 点开 试过 试了 用过 碰到 遇到 碰见".split()
)
# ASCII terms shorter than this ("app", "the", "fix") are too weak to count.
_MIN_ASCII_TERM = 4
_SHORT_IDENTIFIERS = frozenset("dmg ipa apk pdf csv zip ssh sql gpu cli mcp acp api ios".split())
# A word present in at least this *share* of the visible memories is treated as
# generic ("可能", "文件") and cannot carry a hit on its own. Derived from the
# corpus at rank time, so no hand-maintained stop list can fall behind the data.
# A ratio rather than an absolute count: with 260 memories a word seen 8 times
# is a real topic ("发布" in a project that ships weekly), while at 20 memories
# 8 occurrences would be a third of everything.
_GENERIC_DF_RATIO = 0.06
# Floor and ceiling so the ratio stays sane for very small and very large
# corpora (20 memories → 2; 500 → 30).
_GENERIC_DF_MIN = 3
_GENERIC_DF_MAX = 40
# Below this corpus size frequency counts are meaningless; fall back to the
# static stop list plus the original two-bigram minimum.
_MIN_CORPUS_FOR_IDF = 20
# A query with fewer content words than this is treated as carrying no topic
# for keyword matching ("不用。", "好的").  Vector recall still applies.
_MIN_QUERY_TERMS = 2
# Tool, library and platform names are never a *subject*: "electron" shows up
# in packaging notes, release logs and UI work alike, so a single match on one
# of these says nothing about what the user is asking. They may still
# contribute when accompanied by other matched words.
_TECH_TERMS = frozenset(
    "安装 打包 构建 下载 更新 测试 运行 "
    "ios electron python node react vue typescript javascript fastapi flask django sqlalchemy "
    "docker git github npm pip pnpm yarn vite webpack pytest asyncio sqlite postgres mysql "
    "redis linux macos windows ubuntu tailwind html css json yaml toml markdown "
    "openai anthropic claude gpt litellm langchain pydantic uvicorn "
    "officecli excel word powerpoint docx xlsx pptx".split()
)
# When a multi-word query matches a memory on exactly one word, that word must
# be rare enough to name the subject rather than a tool or library everyone
# mentions, and it must sit early in the query where Chinese puts the subject.
_SINGLE_WORD_MAX_DF = 3
_SINGLE_WORD_MIN_SHARE = 0.3
# A memory recorded in a *different* workspace must reach this IDF-weighted
# coverage before it may be recalled into the current one. Cross-project
# leakage ("大屏" pulling in a wolfkill speech note) is worse than a miss.
_CROSS_WORKSPACE_MIN_COVERAGE = 0.5


def _bigram_df(documents: Sequence[AbstractSet[str]]) -> dict[str, int]:
    """Return ``{bigram: number of documents containing it}``."""
    df: dict[str, int] = {}
    for terms in documents:
        for term in terms:
            df[term] = df.get(term, 0) + 1
    return df


def _generic_threshold(corpus_size: int) -> int:
    """Document frequency at or above which a word is considered generic.

    Scales with the corpus so that "发布" (df=8) stays a topic in a 260-memory
    project while still being generic in a 40-memory one.
    """
    return max(_GENERIC_DF_MIN, min(_GENERIC_DF_MAX, int(corpus_size * _GENERIC_DF_RATIO)))


def _is_generic(term: str, df_count: int | None, corpus_size: int = 0) -> bool:
    """True when *term* is too weak to trigger a recall on its own.

    ``df_count`` is the number of visible memories containing *term*.
    ``None`` means corpus statistics are unavailable (tiny corpus), in which
    case only the static stop list applies and the caller additionally
    requires a second overlapping bigram.
    """
    if term in _STOP_BIGRAMS:
        return True
    if term.isascii():
        if len(term) < _MIN_ASCII_TERM and term not in _SHORT_IDENTIFIERS:
            return True
    # Unknown terms (df_count None) cannot be judged — keep them.
    return df_count is not None and df_count >= _generic_threshold(corpus_size)


def _query_word_order(value: str) -> list[str]:
    """Content words of *value* in their original order (stop words removed).

    Position matters: the subject of a Chinese question usually comes first,
    so a memory matching the leading word is a stronger candidate than one
    matching a trailing detail.
    """
    import jieba

    ordered: list[str] = []
    for chunk in re.findall(r"[a-z0-9_]{3,}|[\u3400-\u9fff]+", value.casefold()):
        if chunk.isascii():
            if (len(chunk) >= _MIN_ASCII_TERM or chunk in _SHORT_IDENTIFIERS) and chunk not in _STOP_BIGRAMS:
                ordered.append(chunk)
            continue
        for word in jieba.lcut(chunk):
            word = word.strip()
            if len(word) >= 2 and word not in _STOP_BIGRAMS:
                ordered.append(word)
    return ordered


def _candidate_rank(
    source,
    query: str,
    terms: set[str],
    corpus: dict[str, int] | None = None,
    query_terms: set[str] | None = None,
    corpus_size_hint: int = 0,
    workspace_hint: str = "",
    doc_terms: AbstractSet[str] | None = None,
    query_order: list[str] | None = None,
):
    """Rank *source* against *query*.

    ``corpus`` maps each bigram to the number of visible memories containing
    it.  ``None`` disables corpus statistics and falls back to the static
    stop list plus a two-bigram minimum — used for tiny corpora where
    frequency counts are meaningless.  ``query_terms`` are the query's content
    words (stop words removed); when the whole query has fewer than
    ``_MIN_QUERY_TERMS`` of them, keyword recall is skipped entirely.
    """
    key = (source.key or "").casefold()
    exact = _exact_key(key, query)
    source_terms = doc_terms if doc_terms is not None else _terms(f"{key} {source.content or ''}"[:4096])
    overlap = terms & source_terms if terms else set()
    counts = corpus or {}
    topical = {t for t in overlap if not _is_generic(t, counts.get(t), corpus_size_hint)}
    # A query that has fewer than two content words carries almost no signal:
    # "不用。" matching a memory that also says "不用" is 100% lexical overlap
    # and zero meaning.  Leave such turns to the semantic channel instead of
    # letting a single shared word pull an unrelated memory in.
    if len(query_terms or ()) < _MIN_QUERY_TERMS and not exact:
        return None
    # One *distinctive* bigram is enough when the rest of the query is generic
    # ("大屏在电视上" → 大屏).  Without corpus statistics a single bigram is
    # too weak, so require two — the original conservative rule.
    enough = bool(topical) and (corpus is not None or len(topical) >= 2)
    if not (exact or enough):
        return None
    # A single matched word out of a multi-word query is weak evidence: the
    # memory merely mentions the word. Two signals decide whether it is still
    # worth recalling, and both must hold:
    #   * the word must be *specific* — "electron" is a tool name, while
    #     "大屏" names the subject;
    #   * it must sit early in the query, where Chinese puts the subject.
    # Position alone let "electron" (first content word of "帮我看看 Electron
    # 离屏渲染…") drag a release note into an offscreen-rendering question.
    # The gate applies to two-word queries too: "已经看到窗口了" (the app
    # window) recalled six memories about the *context* window because "窗口"
    # alone counted as a full hit; with df=6 it is now rejected as too common.
    if len(topical) == 1 and len(query_terms or ()) >= 2 and not exact:
        # A fragment of a compound Markdown filename (e.g. progress in
        # memory-progress.md) is not a standalone topic, even in a small pool.
        hit = next(iter(topical))
        if hit.isascii() and any(
            hit in stem.split("-") for stem in re.findall(r"\b([a-z0-9]+(?:-[a-z0-9]+)+)\.md\b", query)
        ):
            return None
        order = query_order if query_order is not None else [t for t in _query_word_order(query) if t in query_terms]
        pos = order.index(hit) if hit in order else len(order)
        # First word → 1.0, second → 0.59, third → 0.43, …
        total = sum(1.0 / (1.0 + 0.7 * i) for i in range(len(order))) or 1.0
        share = (1.0 / (1.0 + 0.7 * pos)) / total
        if hit in _TECH_TERMS or counts.get(hit, 0) > _SINGLE_WORD_MAX_DF or share < _SINGLE_WORD_MIN_SHARE:
            # A single incidental word is not a reason to inject.
            return None

    # Coverage first, rarity second — but coverage is IDF-weighted so that
    # matching "大屏" (the subject) counts for more than matching an incidental
    # "打字". Comparing the matched weight against the query's *total* weight
    # keeps the score in [0, 1] and independent of how many words the query has.
    #
    # BM25-style IDF rather than a bare 1/df: a word absent from the corpus
    # ("键盘", df=0) must not out-score a rare-but-present subject word
    # ("大屏", df=2). 1/df gave OOV terms the maximum weight, letting any
    # memory containing an incidental rare word beat the one matching the topic.
    corpus_size = corpus_size_hint or 1

    def _w(t: str) -> float:
        d = counts.get(t, 0)
        return math.log(1.0 + (corpus_size - d + 0.5) / (d + 0.5))

    total_weight = sum(_w(t) for t in (query_terms or ())) or 1.0
    coverage = sum(_w(t) for t in topical) / total_weight
    strength = sum(_w(t) for t in topical)
    # Broad notes often mention a subject in passing near the end. Weak
    # matches must describe the note, not just occur somewhere in its body.
    if not exact and coverage < 0.50 and corpus is not None:
        lead = f"{key} {(source.content or '')[:120]}".casefold()
        if not any(t in lead for t in topical):
            return None
        if (
            len(topical) >= 2
            and coverage < 0.35
            and not any(t in lead and counts.get(t, 0) <= max(4, corpus_size // 100) for t in topical)
        ):
            return None
    # Workspace affinity. A global-scope memory is visible from every
    # workspace, so a wolfkill speech-pipeline note competes with a CrabAgent
    # question on equal footing. Memories recorded in the current workspace
    # rank above global ones, and a *different* workspace's memory must earn a
    # clearly stronger match before it is allowed in at all.
    local = bool(source.workspace_path) and source.workspace_path == (workspace_hint or "")
    other_workspace = bool(source.workspace_path) and bool(workspace_hint) and source.workspace_path != workspace_hint
    # Several incidental matches in a long request are not strong evidence.
    # Preserve the leading rare subject exception above.
    if not exact and len(topical) > 1 and coverage < 0.24:
        return None
    if other_workspace and not exact and coverage < _CROSS_WORKSPACE_MIN_COVERAGE:
        return None
    return LexicalHit(exact, coverage, strength, frozenset(topical), local)


def _terms(value: str) -> set[str]:
    """Tokenise *value* into matchable terms.

    Chinese is segmented with jieba so tokens are whole words ("大屏", "离屏",
    "渲染").  A sliding-window bigram over raw characters produced cross-word
    fragments ("个文", "建一", "能用") that matched almost anything; those are
    gone. Do not count multiple substrings of one word as independent hits.
    """
    return set(_query_word_order(value))


def rank_keywords(
    pool,
    query: str,
    excluded: set[str],
    workspace: str,
    limit: int,
    source_terms,
):
    """CPU-bound keyword tokenization and ranking (executed off the event loop)."""
    query_order = _query_word_order(query)
    terms = set(query_order)
    # A handoff without a subject should not trigger either retrieval channel.
    # Keep progress as supporting evidence when a project is actually named.
    if terms <= {"进度", "昨天", "今天", "明天", "后天"}:
        terms.clear()
    term_sets: dict[str, frozenset[str]] = {uid: source_terms(source) for uid, source in pool.items()}
    # Corpus-level document frequency: bigrams present in many memories
    # ("可能", "文件") are generic by construction and cannot carry a hit on
    # their own.  Too small a corpus makes counts meaningless, so the
    # static stop list plus the two-bigram minimum is used instead.
    corpus = _bigram_df(list(term_sets.values())) if len(term_sets) >= _MIN_CORPUS_FOR_IDF else None
    # Content words only: a turn made purely of acknowledgements ("不用。")
    # has no topic to match on.
    query_terms = terms
    ranked = []
    for uid, source in pool.items():
        if uid in excluded:
            continue
        rank = _candidate_rank(
            source,
            query,
            terms,
            corpus,
            query_terms,
            len(pool),
            workspace,
            doc_terms=term_sets[uid],
            query_order=query_order,
        )
        if rank is None:
            continue
        ranked.append((rank, source))
    return query_terms, nsmallest(limit * 2, ranked, key=lambda i: (*i[0].sort_key(), -(i[1].importance or 0), i[1].id))
