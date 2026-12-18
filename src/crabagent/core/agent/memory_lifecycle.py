"""Read-only lifecycle hints. Never infer validity from usage or updated_at."""

import re
from dataclasses import dataclass
from datetime import datetime

_TEMP = {"progress", "task_progress", "temporary", "handoff", "task_status", "进度", "临时进度"}
_STATE = re.compile(
    r"正在(?:下载|部署|安装|上传|编译)|(?:仍未|尚未|还没|暂未)(?:\s*git\s*)?(?:提交|发布|部署|打包|验收)"
    r"|(?:下载|构建|部署)进度\s*[:：]?\s*\d+\s*%|(?:明天|下次)继续(?:处理|测试|下载|开发|部署|$)"
    r"|\b(?:currently downloading|not yet (?:committed|deployed|released)|deployment in progress)\b",
    re.I,
)
_DURABLE = re.compile(
    r"决策|规范|原则|规则|禁止|不得|必须|切勿|注意事项|排障|解决方案|每次|如果|\b(?:always|never|must|when|if)\b", re.I
)


@dataclass(frozen=True)
class Lifecycle:
    kind: str
    mixed: bool
    age_days: int | None

    def weight(self, exact: bool = False) -> float:
        if exact or self.kind != "temporary" or self.age_days is None:
            return 1.0
        if self.age_days >= 30:
            return 0.0
        return 0.5 if self.age_days >= 7 else 1.0


def classify(row, now: datetime | None = None) -> Lifecycle:
    key = (row.key or "").casefold()
    category = (getattr(row, "category", "") or "").casefold()
    text = (row.content or "")[:2048]
    created = getattr(row, "created_at", None)
    age = None
    if isinstance(created, datetime):
        age = max(0, ((now or datetime.now(created.tzinfo)) - created).days)
    state = bool(_STATE.search(text))
    if key.startswith("project:") and "正在" in text and "下载进度" in text:
        state = True
    tagged = category in _TEMP or key.partition(":")[0] in _TEMP
    if key.startswith(("user_pref:", "user_preference:")) or row.memory_type in ("user_preference", "user_profile"):
        kind = "preference"
    elif key.startswith(("lesson:", "tip:")) or row.memory_type in ("lesson", "agent_lesson"):
        kind = "experience"
    else:
        kind = "decision"
    # Avoid ageing a combined project note, policy, or troubleshooting guide.
    protected = kind != "decision" or key.startswith(
        ("decision:", "architecture:", "convention:", "api:", "tech_stack:")
    )
    temporary = (tagged or state) and not protected and category not in {"decision", "architecture", "convention"}
    if temporary and len(row.content or "") <= 240 and not _DURABLE.search(text):
        # A revised record's creation date need not describe its current text.
        if (getattr(row, "content_revision", 1) or 1) > 1:
            age = None
        return Lifecycle("temporary", False, age)
    return Lifecycle(kind, state or tagged, age)
