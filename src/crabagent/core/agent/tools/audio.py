"""Built-in audio_generate tool with the same permission model as image_generate."""

from __future__ import annotations

import asyncio
import json
import os
import re
import tempfile
from pathlib import Path
from uuid import uuid4

from crabagent.core.agent.tools.registry import registry
from crabagent.core.audio import sound

_KINDS = {"sfx": "Sound effect", "ambience": "Ambient soundscape", "instrumental": "Instrumental music, no vocals"}


def _audio_dir(context) -> Path:
    root = Path(getattr(context, "workspace", None) or Path.cwd()).resolve()
    if root == Path(root.anchor):
        root = Path.home()
    folder = root
    for part in (".crabagent", "assets", "audio"):
        folder = folder / part
        if folder.is_symlink():
            raise OSError("unsafe audio directory")
        folder.mkdir(mode=0o700, exist_ok=True)
    return folder


def _save(folder: Path, stem: str, data: bytes) -> Path:
    if folder.resolve() != folder:
        raise OSError("unsafe audio directory")
    path = folder / f"{stem}-{uuid4().hex[:12]}.wav"
    with tempfile.NamedTemporaryFile(dir=folder, delete=False) as tmp:
        temp = Path(tmp.name)
        try:
            tmp.write(data)
            tmp.close()
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)
    return path


def _error(code: str) -> str:
    messages = {
        "login_required": "Sign in to ChatGPT in CrabAgent settings.",
        "access_denied": "Check Sound availability for the signed-in ChatGPT account.",
        "rate_limited": "Sound usage or rate limit reached.",
        "unknown": "No definitive receipt. The request may have consumed quota.",
        "download_failed": "Sound responded but the audio could not be downloaded.",
        "save_failed": "Audio could not be saved in the workspace.",
        "invalid_input": "Provide a prompt, a supported kind and an integer duration of 1 to 30 seconds.",
    }
    return json.dumps(
        {
            "error": messages.get(code, "Sound did not deliver a usable WAV."),
            "code": code,
            "retryable": False,
            "instruction": "Do not resubmit automatically.",
        }
    )


@registry.register(
    name="audio_generate",
    description=(
        "Generate one WAV with OpenAI Sound for sound effects, ambience or instrumental music. "
        "Uses the configured ChatGPT login and may consume its quota. Not for speech, singing or cloning. "
        "Return the markdown playback link to the user. Do not automatically retry a failed request."
    ),
    parameters={
        "type": "object",
        "properties": {
            "prompt": {
                "type": "string",
                "description": "Describe the sound, timing and mood.",
                "minLength": 1,
                "maxLength": 2000,
            },
            "kind": {"type": "string", "enum": list(_KINDS), "default": "sfx"},
            "seconds": {"type": "integer", "minimum": 1, "maximum": 30, "default": 5},
            "output_name": {"type": "string", "description": "Optional base filename without extension."},
        },
        "required": ["prompt"],
    },
)
async def audio_generate(prompt: str, kind: str = "sfx", seconds: int = 5, output_name: str = "", context=None) -> str:
    if (
        not isinstance(prompt, str)
        or not 1 <= len(prompt.strip()) <= 2000
        or not isinstance(kind, str)
        or kind not in _KINDS
        or type(seconds) is not int
        or not 1 <= seconds <= 30
        or not isinstance(output_name, str)
    ):
        return _error("invalid_input")
    stem = re.sub(r"[^\w-]+", "-", output_name.removesuffix(".wav")).strip("-")[:48] or kind
    try:
        folder = _audio_dir(context)
        data, info = await sound.generate(f"{_KINDS[kind]}: {prompt.strip()}", seconds)
        path = await asyncio.to_thread(_save, folder, stem, data)
    except sound.SoundError as exc:
        return _error(str(exc))
    except OSError:
        return _error("save_failed")
    relative = path.relative_to(folder.parents[2]).as_posix()
    return json.dumps(
        {
            "generated": 1,
            "provider": "chatgpt",
            "model": "OpenAI Sound",
            "kind": kind,
            "files": [str(path)],
            "audio": [{"path": str(path), "filename": path.name, **info}],
            "workspace_relative": relative,
            "markdown": f"[▶ AI 音频 · {info['seconds']} s]({relative})",
        },
        ensure_ascii=False,
    )
