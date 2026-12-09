"""A stand-in for ``agy acp`` used by the ACP tests.

Speaks the same line-delimited JSON-RPC over stdio. Behaviour is steered with the
``FAKE_ACP_SCRIPT`` env var: a JSON list of actions executed in order while a
``session/prompt`` is open::

    [{"notify": "agent_thought_chunk", "text": "..."},
     {"permission": {"kind": "execute", "title": "bash"}},
     {"notify": "agent_message_chunk", "text": "done"}]

Logs every received message to ``FAKE_ACP_LOG`` (one JSON per line) so tests can
assert on what the client sent.
"""

import json
import os
import sys


def send(msg):
    sys.stdout.write(json.dumps(msg) + "\n")
    sys.stdout.flush()


def reply(req_id, result):
    send({"jsonrpc": "2.0", "id": req_id, "result": result})


def error(req_id, code, message):
    send({"jsonrpc": "2.0", "id": req_id, "error": {"code": code, "message": message}})


def update(session_id, update, **extra):
    """Mimic Antigravity 1.5.x: payload nested under ``params.update``."""
    payload = {"sessionUpdate": update, **extra}
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": session_id, "update": payload}})


def _config_options():
    """Option vocabulary Antigravity advertises on session/new and session/resume."""
    return [
        {
            "id": "model",
            "name": "Model",
            "category": "model",
            "type": "select",
            "currentValue": "gemini-a",
            "options": [{"value": "gemini-a", "name": "Gemini A"}, {"value": "gemini-b", "name": "Gemini B"}],
        },
        {
            "id": "thought_level",
            "name": "Thinking Level",
            "category": "thought_level",
            "type": "select",
            "currentValue": "high",
            "options": [{"value": "low", "name": "Low"}, {"value": "high", "name": "High"}],
        },
        {
            "id": "mode",
            "name": "Mode",
            "category": "mode",
            "type": "select",
            "currentValue": "default",
            "options": [
                {"value": "default", "name": "Default"},
                {"value": "accept-edits", "name": "Accept Edits"},
                {"value": "auto", "name": "Auto"},
            ],
        },
    ]


def main():
    actions = json.loads(os.environ.get("FAKE_ACP_SCRIPT", "[]"))
    log_path = os.environ.get("FAKE_ACP_LOG")
    auth_required = os.environ.get("FAKE_ACP_AUTH_REQUIRED") == "1"
    pending_permission = None
    new_count = [0]
    known_sessions: list[str] = []

    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        msg = json.loads(raw)
        if log_path:
            with open(log_path, "a", encoding="utf-8") as fh:
                fh.write(json.dumps(msg) + "\n")
        if (
            "id" in msg
            and "method" in msg
            and "result" not in msg
            and "error" not in msg
            and msg["method"].startswith("session/request_permission")
        ):
            continue  # not expected: we are the server
        if "method" not in msg:
            # Client answered our reverse request.
            if pending_permission is not None:
                pending_permission(msg)
                pending_permission = None
            continue
        method = msg["method"]
        req_id = msg.get("id")
        if method == "initialize":
            reply(
                req_id,
                {
                    "protocolVersion": 1,
                    "agentCapabilities": {
                        "loadSession": True,
                        "promptCapabilities": {
                            "image": os.environ.get("FAKE_ACP_IMAGE_CAP", "1") == "1",
                            "audio": False,
                            "embeddedContext": True,
                        },
                        "sessionCapabilities": {"resume": {}, "close": {}, "list": {}},
                        "_meta": {"antigravity": {"systemPrompt": {"append": True}}},
                    },
                    "agentInfo": {"name": "Fake ACP Server", "version": "0.0.1"},
                    "authMethods": [{"id": "oauth-personal", "name": "Log in with Google"}],
                },
            )
        elif method == "session/new":
            if auth_required:
                error(req_id, -32000, "Authentication required")
            else:
                new_count[0] += 1
                reply(
                    req_id,
                    {
                        "sessionId": os.environ.get("FAKE_ACP_SESSION_ID", f"fake-session-{new_count[0]}"),
                        "configOptions": _config_options(),
                        "modes": {"currentModeId": "default"},
                    },
                )
                known_sessions.append(os.environ.get("FAKE_ACP_SESSION_ID", f"fake-session-{new_count[0]}"))
        elif method == "session/set_config_option":
            reply(req_id, {})
        elif method == "session/prompt":
            sid = msg["params"]["sessionId"]
            for action in actions:
                if "notify" in action:
                    if action["notify"] == "agent_message_chunk":
                        update(sid, "agent_message_chunk", content={"type": "text", "text": action["text"]})
                    elif action["notify"] == "agent_thought_chunk":
                        update(sid, "agent_thought_chunk", content={"type": "text", "text": action["text"]})
                    elif action["notify"] == "tool_call":
                        update(
                            sid,
                            "tool_call",
                            toolCallId=action.get("toolCallId", "tc1"),
                            title=action.get("title", "tool"),
                            kind=action.get("kind", "edit"),
                            status="pending",
                            rawInput=action.get("rawInput", {}),
                        )
                    elif action["notify"] == "tool_call_update":
                        # Like Antigravity: an intermediate in_progress precedes the final state.
                        update(
                            sid, "tool_call_update", toolCallId=action.get("toolCallId", "tc1"), status="in_progress"
                        )
                        update(
                            sid,
                            "tool_call_update",
                            toolCallId=action.get("toolCallId", "tc1"),
                            status=action.get("status", "completed"),
                            rawOutput=action.get("rawOutput", ""),
                            content=action.get("content", []),
                        )
                    elif action["notify"] == "usage_update":
                        update(sid, "usage_update", **action.get("usage", {"used": 42, "size": 1048576}))
                elif "permission" in action:
                    spec = action["permission"]
                    options = spec.get(
                        "options",
                        [
                            {"optionId": "allow", "name": "Allow", "kind": "allow"},
                            {"optionId": "reject", "name": "Reject", "kind": "reject"},
                        ],
                    )
                    send(
                        {
                            "jsonrpc": "2.0",
                            "id": 100,
                            "method": "session/request_permission",
                            "params": {
                                "sessionId": sid,
                                "toolCall": {
                                    "toolCallId": spec.get("toolCallId", "tc1"),
                                    "kind": spec.get("kind", "execute"),
                                    "title": spec.get("title", "bash"),
                                    "status": "pending",
                                    "rawInput": spec.get("rawInput", {"command": "ls"}),
                                },
                                "options": options,
                            },
                        }
                    )
                    # Block until the client answers (next message with id=100).
                    for raw2 in sys.stdin:
                        raw2 = raw2.strip()
                        if not raw2:
                            continue
                        m2 = json.loads(raw2)
                        if log_path:
                            with open(log_path, "a", encoding="utf-8") as fh:
                                fh.write(json.dumps(m2) + "\n")
                        if m2.get("id") == 100 and "result" in m2:
                            spec.setdefault("_answer", m2["result"])
                            break
                    # Like Antigravity: a denied permission ends the tool call as failed
                    # and the turn goes silent afterwards (no final agent_message_chunk).
                    chosen = (spec.get("_answer") or {}).get("outcome", {}).get("optionId")
                    if chosen in ("reject", "deny"):
                        update(
                            sid,
                            "tool_call_update",
                            toolCallId=spec.get("toolCallId", "tc1"),
                            status="failed",
                            rawOutput="permission check failed: user denied permission",
                            content=[],
                        )
                elif "sleep" in action:
                    import time

                    time.sleep(action["sleep"])
            reply(
                req_id,
                {
                    "stopReason": os.environ.get("FAKE_ACP_STOP", "end_turn"),
                    "usage": json.loads(os.environ.get("FAKE_ACP_USAGE") or "null")
                    or {
                        "inputTokens": 100,
                        "outputTokens": 20,
                        "totalTokens": int(os.environ.get("FAKE_ACP_TOTAL", "0")),
                    },
                },
            )
        elif method == "session/list":
            # The on-disk catalogue: a fresh process (as in a new HTTP request) still
            # lists ids it never loaded — mirroring Antigravity, where a listed id must
            # still go through session/resume before it can be prompted.
            forced = os.environ.get("FAKE_ACP_LIST_ALL")
            live = [forced] if forced else list(known_sessions)
            reply(req_id, {"sessions": [{"sessionId": s, "cwd": os.getcwd(), "title": "t"} for s in live]})
        elif method == "session/resume":
            wanted = (msg.get("params") or {}).get("sessionId")
            known = wanted in known_sessions or wanted == os.environ.get("FAKE_ACP_LIST_ALL")
            if known:
                reply(req_id, {"sessionId": wanted, "configOptions": _config_options()})
            else:
                error(req_id, -32002, f"Session not found: {wanted}")
        elif method == "session/cancel":
            update(msg["params"]["sessionId"], "agent_message_chunk", content={"type": "text", "text": ""})
        else:
            error(req_id, -32601, f"method not found: {method}")


if __name__ == "__main__":
    main()
