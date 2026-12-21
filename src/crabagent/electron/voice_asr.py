"""Offline MLX worker. Only private pipes carry clips."""

import base64
import contextlib
import json
import os
import re
import sys
from pathlib import Path


def clean(text):
    text = text.strip()
    if not text or len(text) > 1200 or "<" in text or ">" in text or "\ufffd" in text:
        return ""
    for pattern, name in [
        (r"crab\s*agent", "CrabAgent"),
        (r"fast\s*api", "FastAPI"),
        (r"github", "GitHub"),
        (r"m\s*c\s*p", "MCP"),
        (r"c\s*r\s*m", "CRM"),
    ]:
        text = re.sub(r"(?<![a-z0-9_])" + pattern + r"(?![a-z0-9_])", name, text, flags=re.I | re.ASCII)
    return text


def run(output):
    os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1")
    import numpy as np
    from mlx_audio.stt import load

    name = {"precise": "Qwen3-ASR-1.7B-4bit", "light": "Qwen3-ASR-0.6B-4bit"}[sys.argv[1]]
    path = Path.home() / ".crabagent" / "asr" / name
    if not (path / "model.safetensors").is_file():
        return
    model = load(str(path))
    print(json.dumps({"ready": True}), file=output, flush=True)
    for line in sys.stdin:
        request = json.loads(line)
        text = ""
        reason = "invalid_audio"
        try:
            pcm = base64.b64decode(request.pop("pcm"), validate=True)
            if 3200 <= len(pcm) <= 992000:
                audio = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768
                text = clean(model.generate(audio, max_tokens=256).text)
                reason = "" if text else "empty"
                del audio
            del pcm
        except Exception:
            reason = "inference_error"
        print(json.dumps({"id": request["id"], "text": text, "reason": reason}), file=output, flush=True)
        del line, request, text


if __name__ == "__main__":
    with contextlib.redirect_stdout(sys.stderr):
        run(sys.__stdout__)
