import pytest
from pydantic import ValidationError

from crabagent.serve.api.prompt import PromptRequest, _goal_continuation_request


@pytest.mark.parametrize("message", ["查看收款报表", "查询收款明细报表", "打开销售汇总", "点击下一页"])
def test_window_command_is_not_a_skill_or_sticky(message):
    req = PromptRequest(message=message, voice_target={"pid": 123, "windowId": 42, "bundleId": "com.google.Chrome"})
    assert not req.use_skills()
    assert req.message == message
    assert "com.google.Chrome, pid=123, window_id=42" in req.voice_target.hint()
    assert "macos_observe" in req.voice_target.hint()
    assert _goal_continuation_request(req).voice_target is None
    assert PromptRequest(message=message).use_skills()


def test_explicit_skill_and_untrusted_target():
    req = PromptRequest(message="用技能查询收款报表", voice_target={"pid": 23, "bundleId": "foo\nINJECT"})
    assert req.use_skills()
    assert "INJECT" not in req.voice_target.hint()
    assert "window_id=未知" in req.voice_target.hint()
    with pytest.raises(ValidationError):
        PromptRequest(message="查看", voice_target={"pid": -1})
