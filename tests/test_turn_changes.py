from types import SimpleNamespace

from crabagent.core.agent.tools.edit import edit_file
from crabagent.core.agent.tools.write import write_file
from crabagent.core.molt.turn import TurnChanges


def test_net_managed_diff_survives_later_turn(tmp_path):
    changes = TurnChanges(tmp_path)
    ctx = SimpleNamespace(workspace=tmp_path, metadata={"_turn_changes": changes})
    assert write_file("a", "first\n", ctx).startswith("Successfully")
    assert edit_file("a", "first", "last", ctx).startswith("Successfully")
    assert edit_file("a", "unknown", "wrong", ctx).startswith("Error")
    (tmp_path / "a").write_text("other")
    (row,) = changes.freeze(None)["files"]
    assert row["created"] and row["added"] == 1 and not row["removed"]
    assert "+last" in row["diff"] and "first" not in row["diff"] and "other" not in row["diff"]


def test_intervening_writer_and_reverted_changes(tmp_path):
    changes = TurnChanges(tmp_path)
    changes.record(tmp_path / "a", b"a", b"b")
    changes.record(tmp_path / "a", b"b", b"a")
    changes.record(tmp_path / "b", b"one", b"two")
    changes.record(tmp_path / "b", b"someone else", b"three")
    changes.record(tmp_path / ".env", None, b"SECRET")
    assert changes.freeze("m")["files"] == [{"file": "b"}, {"file": ".env"}]
