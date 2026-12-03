"""Cross-platform contract: streamed tool-call assembly.

The same fixture (``contracts/stream/tool_calls.json``) is consumed by the
iOS ``ToolCallAssembler``. Both must reach identical ``(id, name,
arguments)`` or an ``ambiguous`` verdict. Keep the harness minimal; the
fixture, not this file, defines completion semantics.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from types import SimpleNamespace

import pytest

from crabagent.core.agent.tool_call_stream import ToolCallStream

FIXTURE = Path(__file__).resolve().parents[1] / "contracts" / "stream" / "tool_calls.json"


@dataclass(frozen=True)
class Delta:
    index: int | None
    id: str | None
    name: str | None
    arguments: str


def _deltas(fragment: dict) -> list[Delta]:
    """A fragment without index/id/name but with arguments is anonymous."""
    has_identity = any(k in fragment for k in ("index", "id", "name"))
    if not has_identity:
        return [Delta(index=None, id=None, name=None, arguments=fragment.get("arguments", ""))]
    return [Delta(
        index=fragment.get("index"),
        id=fragment.get("id"),
        name=fragment.get("name"),
        arguments=fragment.get("arguments", ""),
    )]


@pytest.mark.parametrize("case", json.loads(FIXTURE.read_text(encoding="utf-8"))["cases"], ids=lambda c: c["name"])
def test_fixture_assembles_identically(case: dict) -> None:
    stream = ToolCallStream()
    for fragment in case["fragments"]:
        for delta in _deltas(fragment):
            fn = SimpleNamespace(name=delta.name, arguments=delta.arguments or None)
            stream.add(SimpleNamespace(index=delta.index, id=delta.id, function=fn))

    calls, ambiguous = stream.finish()
    expected = case["expected"]
    assert ambiguous is expected["ambiguous"], f"{case['name']}: ambiguous {ambiguous} != {expected['ambiguous']}"
    if ambiguous:
        assert all(c["function"]["arguments"] == "" for c in calls)
        return
    got = [(c["id"], c["function"]["name"], c["function"]["arguments"]) for c in calls]
    want = [(c["id"], c["name"], c["arguments"]) for c in expected["calls"]]
    assert got == want, case["name"]
