"""Regression tests for auto-recall quality (P0/P1 of the recall optimisation).

Covers the three failures observed in production:

1. Long ``always`` project decisions were injected on *every* turn and crowded
   the prompt with the same fixed block.
2. Chinese bigram matching had no discriminative power: "文档" / "方案" alone
   dragged unrelated memories in, while a genuinely distinctive term with a
   single bigram ("大屏") was dropped by the ``>= 2`` rule.
3. Semantic recall was never wired into auto-injection, so paraphrases never
   matched.
"""

import json

from crabagent.core import database
from crabagent.core.agent import loop
from crabagent.core.agent import session_memory as sm
from tests.test_session_memory_guard import add_source, payload


async def test_always_policy_is_inert_unless_relevant(sessions, tmp_path):
    # ``recall_policy="always"`` used to inject these on *every* turn. It is now
    # inert: an unrelated turn gets nothing, a related turn recalls on demand.
    await add_source(
        sessions,
        "decision:nonexclusive_file_collaboration",
        "CrabAgent 项目协作里的认领是非排他的编辑意向。" * 80,
        recall_policy="always",
        importance=0.92,
    )
    await add_source(
        sessions,
        "convention:release_pipeline_pypi",
        "版本源 pyproject.toml → sync_version.py",
        recall_policy="always",
        importance=0.7,
    )
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    # Unrelated query: nothing at all.
    assert not await memory.prepare(1, "大屏一般在大电视上，不太可能用键盘打字操作", set(), "coder")
    # Related query: still recallable on demand.
    assert await memory.prepare(2, "非排他认领和文件协作怎么设计的", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {2}, "coder"))[2]]
    assert "decision:nonexclusive_file_collaboration" in keys


async def _seed_corpus(sessions, filler: int = 25):
    """Add enough unrelated memories for corpus statistics to kick in.

    Production has hundreds of memories; with fewer than
    ``_MIN_CORPUS_FOR_IDF`` the ranker deliberately falls back to the static
    stop list, which is a different code path.
    """
    for i in range(filler):
        await add_source(sessions, f"lesson:filler:{i}", f"filler lesson {i} about topic{i % 7}", importance=0.3)


async def test_generic_nouns_alone_do_not_recall(sessions, tmp_path):
    # "文档" matched a MiniMax note purely by accident in production: it is a
    # generic noun that appears across many memories and must not carry a hit.
    await _seed_corpus(sessions)
    for i in range(6):
        await add_source(sessions, f"note:docs:{i}", "文档说明和记录整理")
    await add_source(
        sessions,
        "project:minimax-h3-selfhost",
        "用户正在本机 M3 16GB MacBook Pro 上通过 VPIPE 自部署 MiniMax H3 视频生成模型。关键事实：安装 vpipe、"
        "下载权重、文档说明。",
    )
    await add_source(sessions, "lesson:hunter-llm-shot", "狼人杀猎人开枪由 LLM 决策，失败回退随机方案。")
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "这这边建一个文件夹，来放文档和原型。", set(), "coder")
    # A distinctive term must still reach the right memory.
    assert await memory.prepare(2, "VPipe 本地部署 MiniMax 视频模型怎么装", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {1, 2}, "coder"))[2]]
    assert keys == ["project:minimax-h3-selfhost"]


async def test_single_distinctive_bigram_is_enough(sessions, tmp_path):
    # "大屏" is distinctive; the old ">= 2 overlapping bigrams" rule dropped it.
    await _seed_corpus(sessions)
    await add_source(
        sessions,
        "convention:dashboard_jump_id",
        "大屏跳转 ID 因租户而异，不存在通用 ID，需向用户索取。",
    )
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert await memory.prepare(1, "大屏一般在大电视上，不太可能用键盘打字操作", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {1}, "coder"))[1]]
    assert keys == ["convention:dashboard_jump_id"]


async def test_vector_hits_are_fused_with_keyword_hits(sessions, tmp_path, monkeypatch):
    # No lexical overlap at all; only an embedding can connect these.
    await add_source(sessions, "lesson:electron-offscreen", "离屏渲染可截图但无法直接挂到可见窗口显示")
    calls = []

    async def fake_candidates(query, limit, *, visible=None):
        calls.append(query)
        return [{"memory_uid": uid, "key": "lesson:electron-offscreen", "similarity": 0.81} for uid in visible_uids]

    async with sessions() as db:
        visible_uids = [
            r.memory_uid
            for r in (
                await db.execute(
                    __import__("sqlalchemy")
                    .select(database.AgentMemory)
                    .where(database.AgentMemory.key == "lesson:electron-offscreen")
                )
            ).scalars()
        ]
    monkeypatch.setattr(database, "agent_memory_vector_candidates", fake_candidates)
    monkeypatch.setattr(loop.settings, "memory_vector_threshold", 0.45)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert await memory.prepare(1, "后台 BrowserWindow 截图怎么显示到界面上", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {1}, "coder"))[1]]
    assert keys == ["lesson:electron-offscreen"]
    assert calls and "后台" in calls[0]


async def test_vector_hits_below_threshold_are_ignored(sessions, tmp_path, monkeypatch):
    await add_source(sessions, "lesson:electron-offscreen", "离屏渲染可截图但无法直接挂到可见窗口显示")
    async with sessions() as db:
        uid = (
            (
                await db.execute(
                    __import__("sqlalchemy")
                    .select(database.AgentMemory)
                    .where(database.AgentMemory.key == "lesson:electron-offscreen")
                )
            )
            .scalar_one()
            .memory_uid
        )

    async def weak(query, limit, *, visible=None):
        return [{"memory_uid": uid, "key": "lesson:electron-offscreen", "similarity": 0.2}]

    monkeypatch.setattr(database, "agent_memory_vector_candidates", weak)
    monkeypatch.setattr(loop.settings, "memory_vector_threshold", 0.45)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "今天天气怎么样", set(), "coder")


async def test_backfill_embeddings_is_idempotent(sessions, tmp_path, monkeypatch):
    from crabagent.core import memory_embed

    await add_source(sessions, "a", "first")
    await add_source(sessions, "b", "second")
    encoded = []

    async def fake_encode(text):
        encoded.append(text)
        return b"\x00" * 4

    monkeypatch.setattr(memory_embed, "encode", fake_encode)
    from sqlalchemy import func, select

    async with sessions() as db:
        monkeypatch.setattr(database, "async_session_factory", sessions)
    assert await database.agent_memory_backfill_embeddings(7) == 2
    assert await database.agent_memory_backfill_embeddings(7) == 0
    async with sessions() as db:
        assert await db.scalar(select(func.count()).select_from(database.MemoryEmbedding)) == 2
    assert sorted(encoded) == ["a: first", "b: second"]


async def test_summary_does_not_change_injection(sessions, tmp_path, monkeypatch):
    """``summary`` is a UI digest only; injection always uses the full content,
    truncated to the per-item budget. No resident digest channel exists."""
    monkeypatch.setattr(loop.settings, "memory_max_inject", 4)
    body = (
        "发布流程：版本源 pyproject.toml → sync_version.py → 更新 README → git push → build → twine upload 到 PyPI。"
        * 12
    )
    await add_source(
        sessions,
        "convention:release_pipeline_pypi",
        body,
        recall_policy="always",
        importance=0.7,
        summary="发版：改版本号→sync→README→push→build→twine upload",
    )
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    # Unrelated query: nothing, summary or not.
    assert not await memory.prepare(1, "今天天气怎么样", set(), "coder")
    # Related query: full text, never the summary digest.
    assert await memory.prepare(2, "发布新版本到 PyPI 的流程", set(), "coder")
    records = [json.loads(item) for item in (await payload(memory, {2}, "coder"))[2]]
    hit = [r for r in records if r["key"] == "convention:release_pipeline_pypi"][0]
    assert "summary_of" not in hit
    assert "sync_version.py" in hit["content"]
    assert hit["content"] != "发版：改版本号→sync→README→push→build→twine upload"


async def test_always_entries_count_against_the_same_limit(sessions, tmp_path, monkeypatch):
    """``always`` entries take no reserved slots; relevance alone decides."""
    monkeypatch.setattr(loop.settings, "memory_max_inject", 4)
    for i in range(8):
        await add_source(sessions, f"rule-{i}", f"规则{i}", recall_policy="always", importance=0.9 - i * 0.01)
    await add_source(sessions, "backend", "修复 Python 后端后重启验证", importance=0.3)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert await memory.prepare(1, "修复 Python 后端", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {1}, "coder"))[1]]
    assert keys == ["backend"]


async def test_long_always_without_summary_is_not_injected_when_unrelated(sessions, tmp_path):
    """No summary and too long → still nothing on an unrelated turn."""
    await add_source(sessions, "decision:long-note", "很长的决策说明。" * 60, recall_policy="always", importance=0.95)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "今天天气怎么样", set(), "coder")


async def test_acknowledgement_only_turn_recalls_nothing(sessions, tmp_path):
    """A turn that is only an acknowledgement carries no topic to match."""
    await _seed_corpus(sessions)
    await add_source(sessions, "convention:cn_report", "问数模型工具约定：不要用 query_data_models")
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "不用。", set(), "coder")
    assert not await memory.prepare(2, "好的", set(), "coder")


async def test_single_content_word_turn_recalls_nothing(sessions, tmp_path, monkeypatch):
    """A one-content-word turn must not pull anything in, resident or not.

    Production: "后续问题需要处理一下。" had one content word ("后续", not in the
    stop list at the time). Two ``always`` entries happened to contain it, were
    scored as *relevant*, and were injected in full — turning a topic-less turn
    into four injected memories. "后续" is now a stop word, and even if it were
    not, a single content word cannot pass the ``_MIN_QUERY_TERMS`` gate.
    """
    monkeypatch.setattr(loop.settings, "memory_max_inject", 4)
    await _seed_corpus(sessions)
    await add_source(
        sessions,
        "user_preference:collab_no_claim",
        "协作偏好：改完后让后续其他 Agent 知道文件被修改了什么",
        recall_policy="always",
        importance=0.5,
        summary="协作偏好：轻量变更可见性取代认领",
    )
    await add_source(
        sessions,
        "convention:unrelated_rule",
        "完全无关的项目约定",
        recall_policy="always",
        importance=0.9,
        summary="无关约定",
    )
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "后续问题需要处理一下。", set(), "coder")
    # The same entry is still reachable when the query actually names it.
    assert await memory.prepare(2, "协作时不要显式认领文件锁", set(), "coder")


async def test_single_incidental_word_does_not_promote(sessions, tmp_path):
    """A multi-word query matching one incidental word must not recall.

    "electron" lives in packaging notes; a question about offscreen rendering
    must not pull the release pipeline in.
    """
    await _seed_corpus(sessions)
    await add_source(
        sessions,
        "convention:release_pipeline_pypi",
        "发版流程：同步两个 electron 目录的 package.json 后 build 并 twine upload",
        importance=0.9,
    )
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "帮我看看 Electron 离屏渲染的截图怎么显示到界面上", set(), "coder")


async def test_subject_word_at_query_start_still_recalls(sessions, tmp_path):
    """The same rule must keep a genuine subject match: "大屏" leads the query."""
    await _seed_corpus(sessions)
    await add_source(sessions, "convention:dashboard_jump_id", "大屏跳转 ID 因租户而异，需向用户索取")
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert await memory.prepare(1, "大屏一般在大电视上，不太可能用键盘打字操作", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {1}, "coder"))[1]]
    assert keys == ["convention:dashboard_jump_id"]


async def test_two_word_query_single_hit_on_common_word_does_not_recall(sessions, tmp_path):
    """A two-word query matching one moderately common word must not recall.

    Production (2026-11-26): "已经看到窗口了" — the user meant the *app* window
    had appeared — recalled a preference about the model *context* window. The
    weak-single-word gate used to start at three content words, so a two-word
    query with one hit ("窗口", df=6) passed as a full match. The gate now
    applies from two words; a hit above ``_SINGLE_WORD_MAX_DF`` is rejected,
    while a rare hit still recalls.
    """
    await _seed_corpus(sessions, filler=100)
    # Push "窗口" past _SINGLE_WORD_MAX_DF (3) but keep it under the generic
    # threshold (int(105 * 0.06) = 6), as in production where six memories
    # mention a window of some kind.
    for i in range(4):
        await add_source(sessions, f"lesson:window_filler:{i}", f"第 {i} 条提到窗口的无关经验", importance=0.3)
    await add_source(
        sessions,
        "user_preference:new_model_context_limit",
        "新模型默认上下文 1,000,000 tokens；接口报告的窗口仍用于动态注册。",
        importance=0.8,
        summary="新模型默认上下文 1,000,000 tokens",
        workspace_path=str(tmp_path),
    )
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    # Two content words ("界面", "窗口"); only "窗口" matches, and it is common.
    assert not await memory.prepare(1, "主界面窗口显示了", set(), "coder")
    # Naming the subject still recalls it.
    assert await memory.prepare(2, "新模型默认上下文窗口设多少", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {2}, "coder"))[2]]
    assert "user_preference:new_model_context_limit" in keys


async def test_two_word_query_single_rare_hit_still_recalls(sessions, tmp_path):
    """The two-word gate must not over-fire: one *rare* hit at the query start
    still recalls (same contract as the three-word case)."""
    await _seed_corpus(sessions)
    await add_source(sessions, "convention:dashboard_jump_id", "大屏跳转 ID 因租户而异，需向用户索取")
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert await memory.prepare(1, "大屏在电视上", set(), "coder")
    keys = [json.loads(item)["key"] for item in (await payload(memory, {1}, "coder"))[1]]
    assert keys == ["convention:dashboard_jump_id"]


async def test_other_workspace_memory_is_invisible(sessions, tmp_path):
    """A workspace-scoped memory never leaks into a different workspace.

    Cross-project leakage ("大屏" pulling in a wolfkill speech note) comes from
    memories that were *stored* as global; visibility itself is enforced by the
    SQL scope filter, so a workspace-scoped row is not even a candidate here.
    """
    await _seed_corpus(sessions)
    other = str(tmp_path / "other-project")
    await add_source(
        sessions,
        "architecture:speech-pipeline",
        "wolfkill 发言流水线：文字与语音合并广播，含打字与键盘输入处理",
        scope="workspace",
        workspace_path=other,
    )
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "大屏一般在大电视上，不太可能用键盘打字操作", set(), "coder")
    assert not await memory.prepare(2, "wolfkill 发言流水线怎么合并语音广播", set(), "coder")
    # The same memory is visible from its own workspace.
    home = sm.SessionMemory(7, 1, "main", other)
    assert await home.prepare(3, "wolfkill 发言流水线怎么合并语音广播", set(), "coder")


async def test_acknowledgement_skips_vector_channel(sessions, tmp_path, monkeypatch):
    await add_source(sessions, "lesson:electron-offscreen", "离屏渲染可截图但无法直接挂到可见窗口显示")
    calls = []

    async def noisy_vector(query, limit, *, visible=None):
        calls.append(query)
        async with sessions() as db:
            uid = (
                await db.execute(
                    __import__("sqlalchemy").select(database.AgentMemory.memory_uid)
                )
            ).scalar_one()
        return [{"memory_uid": uid, "key": "lesson:electron-offscreen", "similarity": 0.92}]

    monkeypatch.setattr(database, "agent_memory_vector_candidates", noisy_vector)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "不用。", set(), "coder")
    assert not await memory.prepare(2, "好的", set(), "coder")
    assert calls == []


async def test_complete_increments_access_count_once_without_bumping_revision(sessions, tmp_path):
    from sqlalchemy import select

    await add_source(sessions, "backend-restart", "修复 Python 后端后重启验证")
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert await memory.prepare(1, "修复 Python 后端", set(), "coder")
    admission = sm.Admission()

    async def send(blocks):
        return blocks

    first = await memory.complete({1}, "coder", admission, dict, send)
    assert 1 in first
    # Replaying the same turn (tool loop / retry) must not double-count access_count.
    second = await memory.complete({1}, "coder", admission, dict, send)
    assert 1 in second

    async with sessions() as db:
        row = (
            await db.execute(select(database.AgentMemory).where(database.AgentMemory.key == "backend-restart"))
        ).scalar_one()
        assert row.access_count == 1
        assert row.content_revision == 1


async def test_vector_skips_stale_model_and_backfill_rebuilds_it(sessions, tmp_path, monkeypatch):
    import base64
    import struct

    from sqlalchemy import select

    from crabagent.core import memory_embed

    monkeypatch.setattr(database, "async_session_factory", sessions)
    await add_source(sessions, "old-model-mem", "离屏渲染截图规则")
    async with sessions.begin() as db:
        row = (await db.execute(select(database.AgentMemory))).scalar_one()
        db.add(
            database.MemoryEmbedding(
                memory_id=row.id,
                embedding=base64.b64encode(struct.pack("ff", 1.0, 0.0)).decode(),
                model_name="legacy-old-model-v1",
            )
        )

    async def fake_query(_):
        return [1.0, 0.0]

    encoded = []

    async def fake_encode(text):
        encoded.append(text)
        return struct.pack("ff", 1.0, 0.0)

    monkeypatch.setattr(memory_embed, "encode_query", fake_query)
    monkeypatch.setattr(memory_embed, "encode", fake_encode)

    # Stale model embedding is ignored before backfill.
    assert await database.agent_memory_vector_candidates("截图", 5) == []

    # Backfill detects model mismatch and re-encodes under current model.
    assert await database.agent_memory_backfill_embeddings(7) == 1
    assert len(encoded) == 1
    hits = await database.agent_memory_vector_candidates("截图", 5)
    assert len(hits) == 1 and hits[0]["key"] == "old-model-mem"


async def test_installer_failure_is_not_a_rebuild_request(sessions, tmp_path, monkeypatch):
    await _seed_corpus(sessions, 90)
    await add_source(sessions, "collaboration", "CrabAgent 协作提示和编辑认领")
    await add_source(sessions, "lesson:ios", "CrabAgent 真机安装测试注意事项")
    async with sessions.begin() as db:
        db.add(
            database.AgentMemory(
                user_id=7, memory_type="user_preference", key="build-flow", content="重新打包流程：先安装依赖再打包 DMG"
            )
        )

    async def offline(*args, **kwargs):
        return []

    monkeypatch.setattr(database, "agent_memory_vector_candidates", offline)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    q = "刚才我想安装打包好的 dmg，提示这个是为啥 /Users/example/code/CrabAgent/CrabAgent-0.21.1-arm64.dmg"
    assert not await memory.prepare(1, q, set(), "coder")
    await add_source(sessions, "mount-guide", "安装 DMG 时挂载失败，检查磁盘镜像")
    assert await memory.prepare(2, q, set(), "coder")
    assert [json.loads(x)["key"] for x in (await payload(memory, {2}, "coder"))[2]] == ["mount-guide"]
    assert await memory.prepare(3, "重新打包 DMG 安装依赖流程", set(), "coder")
    assert "build-flow" in [json.loads(x)["key"] for x in (await payload(memory, {3}, "coder"))[3]]


async def test_computer_use_rejects_ambiguous_vectors_but_keeps_direct_match(sessions, tmp_path, monkeypatch):
    from sqlalchemy import select

    await _seed_corpus(sessions)
    await add_source(sessions, "share", "CrabAgent 通过其他 app 打开分享对话")
    await add_source(sessions, "assistant", "CrabAgent 其他信息单独查看")
    async with sessions() as db:
        ids = list(await db.scalars(select(sm.Source.memory_uid).where(sm.Source.key.in_(["share", "assistant"]))))

    async def ambiguous(*args, **kwargs):
        return [{"memory_uid": uid, "similarity": sim} for uid, sim in zip(ids, (0.705, 0.687))]

    monkeypatch.setattr(database, "agent_memory_vector_candidates", ambiguous)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    query = "关于computeruse，语音控制其他app时会有单独的小框，但通过CrabAgent对话操作时没有，所有信息都在对话里查看"
    assert not await memory.prepare(1, query, set(), "coder")
    await add_source(sessions, "overlay", "ComputerUse 语音控制和对话操作共用提示小框")
    assert await memory.prepare(2, query, set(), "coder")
    assert [json.loads(x)["key"] for x in (await payload(memory, {2}, "coder"))[2]] == ["overlay"]


async def test_progress_handoff_needs_a_subject(sessions, tmp_path, monkeypatch):
    await _seed_corpus(sessions)
    await add_source(sessions, "project:minimax-h3", "MiniMax H3 权重下载进度")
    await add_source(sessions, "release", "明天发布 PyPI")
    calls = []

    async def offline(query, *args, **kwargs):
        calls.append(query)
        return []

    monkeypatch.setattr(database, "agent_memory_vector_candidates", offline)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    assert not await memory.prepare(1, "进度写一下文档，明天继续", set(), "coder")
    assert not calls
    assert await memory.prepare(2, "查看 MiniMax H3 权重下载进度", set(), "coder")
    assert [json.loads(x)["key"] for x in (await payload(memory, {2}, "coder"))[2]] == ["project:minimax-h3"]


async def test_dated_filename_does_not_match_release_year(sessions, tmp_path, monkeypatch):
    await _seed_corpus(sessions)
    await add_source(sessions, "release-notes", "2026-12-01: memory 模块改版")
    await add_source(sessions, "twine", "2026-11-30: twine upload --disable-progress-bar")

    async def offline(*args, **kwargs):
        return []

    monkeypatch.setattr(database, "agent_memory_vector_candidates", offline)
    memory = sm.SessionMemory(7, 1, "main", str(tmp_path))
    query = "/Users/example/code/CrabAgent/docs/memory-progress-2026-12-17.md\n看一下这个"
    assert not await memory.prepare(1, query, set(), "coder")
    await add_source(sessions, "handover", "memory-progress 记录召回优化")
    assert await memory.prepare(2, query, set(), "coder")
    assert [json.loads(x)["key"] for x in (await payload(memory, {2}, "coder"))[2]] == ["handover"]
