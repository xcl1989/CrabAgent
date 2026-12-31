"""Per-run browser feedback. Never persist page contents or field values here."""

from dataclasses import dataclass
from typing import Any


def resolve_label(snapshot, action):
    if "label" not in action:
        return action
    kind = action.get("type")
    label = action["label"]
    if (
        not isinstance(label, str)
        or not label.strip()
        or "index" in action
        or kind not in {"click_element", "type_text", "select_option"}
    ):
        raise ValueError("Use one nonempty label instead of index for a field or click")
    matches = []
    for el in (snapshot or {}).get("elements") or []:
        if not el.get("in_viewport") or el.get("sensitive"):
            continue
        if snapshot.get("visible_dialogs") and not el.get("in_dialog"):
            continue
        if kind == "type_text" and not (el.get("tag") in {"input", "textarea"} or el.get("editable")):
            continue
        if kind == "select_option" and el.get("tag") != "select":
            continue
        if any(label.strip().casefold() == el.get(k, "").strip().casefold() for k in ("text", "accessible")):
            matches.append(el["index"])
    if len(matches) != 1:
        raise ValueError("LABEL_NOT_UNIQUE: use an explicit observed index; no action dispatched")
    return {**action, "index": matches[0]}


def compact_snapshot(snapshot, previous=None):
    """Keep live fingerprints private to revalidation. Deltas always name their base."""
    data = dict(snapshot)
    elements = data.get("elements") or []
    if previous and all(previous.get(k) == data.get(k) for k in ("url", "page_version", "viewport")):
        old = {el["index"]: el for el in previous.get("elements") or []}
        if previous.get("observation_id") and len(old) <= 20 and len(elements) <= 20:
            data["delta_from"] = previous["observation_id"]
            data["removed_indices"] = sorted(old.keys() - {el["index"] for el in elements})
            elements = [el for el in elements if old.get(el["index"]) != el]
            if previous.get("text") == data.get("text"):
                data.pop("text", None)
    data["elements"] = [
        {k: v for k, v in el.items() if k not in {"selector", "fingerprint"} and v != ""}
        for el in sorted(elements, key=lambda e: not e.get("in_dialog"))
    ]
    return data


def click_key(snapshot, actions):
    if not snapshot or len(actions) != 1 or snapshot.get("visual_surface"):
        return None
    action = actions[0]
    if action.get("type") not in {"click_element", "click_point", "double_click"}:
        return None
    return tuple(action.get(k) for k in ("type", "index", "x", "y"))


@dataclass
class BrowserFeedback:
    attempted: int = 0
    executed: int = 0
    elapsed_ms: int = 0
    prevented: int = 0
    dom: int = 0
    visual: int = 0
    last: Any = None
    repeats: int = 0

    def guard(self, key, snapshot):
        if key is None:
            return False
        state = (
            key,
            tuple(snapshot.get(k) for k in ("url", "page_version", "viewport", "elements", "text", "visible_dialogs")),
        )
        if self.last != state:
            self.last, self.repeats = state, 0
        if self.repeats >= 2:
            self.prevented += 1
            return True
        return False

    def record(self, results, ms):
        self.attempted += sum(r["status"] != "not_executed" for r in results)
        self.executed += sum(r["status"] == "executed" for r in results)
        self.elapsed_ms += ms
        return {
            "attempted": self.attempted,
            "executed": self.executed,
            "execution_pct": round(100 * self.executed / self.attempted, 1) if self.attempted else None,
            "batch_ms": ms,
            "total_ms": self.elapsed_ms,
            "repeat_blocks": self.prevented,
            "dom": self.dom,
            "visual": self.visual,
        }
