"""Edge TTS narration with matching sentence subtitles."""

import asyncio
import json
import re
from pathlib import Path
from tempfile import TemporaryDirectory
from uuid import uuid4

from crabagent.core.agent.tools.audio import _audio_dir
from crabagent.core.agent.tools.registry import registry

_VOICES = {"晓晓": "Xiaoxiao", "晓伊": "Xiaoyi", "云希": "Yunxi", "云扬": "Yunyang"}


@registry.register(
    name="narration_generate",
    requires_permission=True,
    description="When the user requests Edge TTS, send plain text to Microsoft online speech synthesis. "
    "Return both Markdown links for MP3 narration and synchronized SRT subtitles.",
    parameters={
        "type": "object",
        "required": ["text"],
        "properties": {
            "text": {
                "type": "string",
                "minLength": 1,
                "maxLength": 20000,
                "description": "Plain narration script sent to Microsoft.",
            },
            "voice": {
                "type": "string",
                "default": "晓晓",
                "description": "晓晓、晓伊、云希、云扬 or full Edge voice ID, e.g. en-US-JennyNeural.",
            },
            "rate": {
                "type": "integer",
                "minimum": -50,
                "maximum": 100,
                "default": 0,
                "description": "Speed adjustment in percent.",
            },
            "volume": {
                "type": "integer",
                "minimum": -90,
                "maximum": 100,
                "default": 0,
                "description": "Volume adjustment in percent.",
            },
            "pitch": {
                "type": "integer",
                "minimum": -50,
                "maximum": 50,
                "default": 0,
                "description": "Pitch adjustment in Hz.",
            },
            "output_name": {"type": "string", "description": "Optional base filename without extension."},
        },
    },
)
async def narration_generate(
    text: str, voice: str = "晓晓", rate: int = 0, volume: int = 0, pitch: int = 0, output_name: str = "", context=None
) -> str:
    if (
        not isinstance(text, str)
        or not text.strip()
        or len(text) > 20000
        or not isinstance(voice, str)
        or not isinstance(output_name, str)
        or any(type(n) is not int for n in (rate, volume, pitch))
        or not (-50 <= rate <= 100 and -90 <= volume <= 100 and -50 <= pitch <= 50)
    ):
        return "Error: 请检查旁白文案（1–20000 字）、语速、音量和音调。"
    if voice in _VOICES:
        voice = f"zh-CN-{_VOICES[voice]}Neural"
    if not re.fullmatch(r"[a-z]{2,3}-(?:[A-Za-z0-9]+-)+[A-Za-z0-9]+Neural", voice):
        return "Error: 请使用支持的中文别名或完整 Edge 语音 ID。"
    try:
        import edge_tts
        from tinytag import TinyTag
    except ImportError:
        return "Error: 缺少语音依赖，请更新或重新安装 CrabAgent。"
    stem = re.sub(r"[^\w-]+", "-", output_name.removesuffix(".mp3")).strip("-")[:48] or "narration"
    stem += "-" + uuid4().hex[:12]
    try:
        folder = _audio_dir(context)
        audio, subtitles = (folder / (stem + ext) for ext in (".mp3", ".srt"))
        with TemporaryDirectory(dir=folder) as temp:
            mp3, srt = Path(temp) / audio.name, Path(temp) / subtitles.name
            try:
                speech = edge_tts.Communicate(
                    text.strip(),
                    voice,
                    rate=f"{rate:+d}%",
                    volume=f"{volume:+d}%",
                    pitch=f"{pitch:+d}Hz",
                    boundary="SentenceBoundary",
                )
                cues = edge_tts.SubMaker()
                async with asyncio.timeout(300):
                    with mp3.open("wb") as out:
                        async for chunk in speech.stream():
                            if chunk["type"] == "audio":
                                out.write(chunk["data"])
                            elif chunk["type"] == "SentenceBoundary":
                                cues.feed(chunk)
                captions = cues.get_srt()
            except TimeoutError:
                return "Error: 旁白合成超时，请缩短文案或检查网络。"
            except Exception as exc:
                return f"Error: Edge TTS 合成失败（{type(exc).__name__}），请检查网络和语音 ID。"
            if not mp3.stat().st_size or "-->" not in captions:
                return "Error: 未收到完整音频或字幕。"
            try:
                seconds = round((await asyncio.to_thread(TinyTag.get, str(mp3))).duration or 0, 3)
            except Exception:
                return "Error: 无法解析旁白 MP3。"
            if seconds <= 0:
                return "Error: 旁白音频时长无效。"
            srt.write_text(captions, encoding="utf-8")
            mp3.replace(audio)
            try:
                srt.replace(subtitles)
            except OSError:
                audio.unlink(missing_ok=True)
                raise
    except OSError:
        return "Error: 无法在工作区保存旁白和字幕。"
    a, s = (p.relative_to(folder.parents[2]).as_posix() for p in (audio, subtitles))
    return json.dumps(
        {
            "provider": "edge-tts",
            "voice": voice,
            "seconds": seconds,
            "files": [str(audio), str(subtitles)],
            "workspace_relative": a,
            "markdown": f"[▶ 旁白 · {seconds} s]({a})  \n[同步字幕 SRT]({s})",
        },
        ensure_ascii=False,
    )
