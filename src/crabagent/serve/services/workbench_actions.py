"""User-scoped conversational operations on existing workbench services.

Undo tokens are process-local, authenticated, single-revision restore points; they
are deliberately invalid after restart and cannot overwrite subsequent edits.
"""

import base64
import hmac
import json
import secrets
from copy import deepcopy

from fastapi import HTTPException
from sqlalchemy import select

from crabagent.core.database import WorkbenchApp
from crabagent.serve.services import workbench_home as home
from crabagent.serve.services import workbench_sources as sources
from crabagent.serve.services.workbench import AppInput, AppUpdate, create_app, update_app

_KEY = secrets.token_bytes(32)


def _token(uid, app_id, revision, old):
    raw = json.dumps([uid, app_id, revision, old], ensure_ascii=False, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(hmac.digest(_KEY, raw, "sha256") + raw).decode()


def _restore(token, uid, app_id, revision):
    try:
        if not isinstance(token, str):
            raise ValueError()
        raw = base64.b64decode(token.encode(), altchars=b"-_", validate=True)
        sig, payload = raw[:32], raw[32:]
        if not hmac.compare_digest(sig, hmac.digest(_KEY, payload, "sha256")):
            raise ValueError()
        owner, ident, rev, data = json.loads(payload)
        if (owner, ident, rev) != (uid, app_id, revision) or not isinstance(data, dict):
            raise ValueError()
        return data
    except (ValueError, TypeError, UnicodeError, OverflowError):
        raise HTTPException(400, "Invalid or expired undo token") from None


async def _row(db, uid, app_id):
    row = await db.scalar(select(WorkbenchApp).where(WorkbenchApp.id == app_id, WorkbenchApp.user_id == uid))
    if row is None:
        raise HTTPException(404, "Application not found")
    return row


def _layout(data, uid, manager, online=True):
    layout = sources.Layout.model_validate({k: data[k] for k in sources.Layout.model_fields if k in data})
    available = sources.catalog(uid, manager)
    sources.validate(layout, available, online)
    schema = {b.source: available[b.source]["columns"] for b in layout.bindings}
    return layout, schema


async def execute(db, uid, action, app_id="", data=None, manager=None):
    data = data if isinstance(data, dict) else {}
    if action == "create_records":
        from crabagent.serve.services.workbench_records import Definition, create

        return await create(db, uid, Definition.model_validate(data))
    if action == "sources":
        return sources.catalog(uid, manager)
    if action == "create_live":
        layout, schema = _layout(data, uid, manager)
        # Reject extra fields rather than quietly discarding untrusted input.
        sources.Layout.model_validate(data)
        return await home.create_live(db, uid, {"kind": "live", **layout.model_dump(), "schema": schema})
    if action == "create":
        return await create_app(db, uid, AppInput.model_validate({**data, "demo": True}))
    row = await _row(db, uid, app_id)
    if row.data.get("kind") == "records":
        raise HTTPException(422, "记录内容请在应用内操作")
    old = deepcopy(row.data)
    live = old.get("kind") == "live"
    if action == "refresh":
        if live:
            layout, schema = _layout(old, uid, manager, False)
            if schema != old.get("schema"):
                raise HTTPException(409, "数据源字段已变更，请重新创建绑定")

            async def fetch(session, user, now):
                return await sources.collect(session, user, now, layout, manager)

            return await home.refresh(db, uid, app_id, fetch)
        if old.get("kind") == "daily":
            return await home.refresh(db, uid, app_id)
        raise HTTPException(400, "Only live and daily workbenches can refresh")
    revision = data.get("revision")
    if type(revision) is not int or not 1 <= revision <= 2147483646:
        raise HTTPException(422, "Valid revision required")
    if revision != row.revision:
        raise HTTPException(409, "Revision conflict")
    if old.get("kind") == "daily":
        raise HTTPException(400, "Daily workspace layout is not editable")
    if action == "undo":
        new = _restore(data.get("undo_token", ""), uid, app_id, revision)
        if (new.get("kind") == "live") != live:
            raise HTTPException(400, "Invalid restore type")
    elif action == "update":
        new = {k: v for k, v in data.items() if k != "revision"}
    elif action in ("add_component", "remove_component", "move_component", "resize_component"):
        new = deepcopy(old)
        key = "bindings" if live else "tiles"
        components = new.get(key, [])
        index = data.get("index")
        if action == "add_component":
            index = data.get("index", len(components))
            if (
                type(index) is not int
                or not 0 <= index <= len(components)
                or not isinstance(data.get("component"), dict)
            ):
                raise HTTPException(422, "Invalid component or index")
            components.insert(index, data["component"])
        else:
            if type(index) is not int or not 0 <= index < len(components):
                raise HTTPException(422, "Invalid component index")
            if action == "remove_component":
                components.pop(index)
            elif action == "move_component":
                target = data.get("to_index")
                if type(target) is not int or not 0 <= target < len(components):
                    raise HTTPException(422, "Invalid target index")
                components.insert(target, components.pop(index))
            else:
                components[index]["width"] = data.get("width")
        new[key] = components
    else:
        raise HTTPException(400, "Invalid action")
    if live:
        # Layout updates must never silently discard extensions or change kind.
        if action == "update":
            new = {"kind": "live", **new}
        unexpected = set(new) - set(sources.Layout.model_fields) - {"kind", "schema"}
        if unexpected or new.get("kind") != "live":
            raise HTTPException(422, "Invalid live layout fields")
        layout, schema = _layout(new, uid, manager)
        config = {"kind": "live", **layout.model_dump(), "schema": schema}

        def data_bindings(bs):
            return [{k: v for k, v in b.items() if k != "width"} for b in (bs or [])]

        reset = data_bindings(old.get("bindings")) != data_bindings(config["bindings"]) or old.get("schema") != schema
        result = await home.update_live(db, uid, app_id, revision, config, reset_snapshot=reset)
    else:
        # Any AI write of model-supplied chart data remains demo, including undo.
        new.pop("id", None)
        new["demo"] = True
        result = await update_app(db, uid, app_id, AppUpdate.model_validate({**new, "revision": revision}))
    result["undo_token"] = _token(uid, app_id, result["revision"], old)
    return result
