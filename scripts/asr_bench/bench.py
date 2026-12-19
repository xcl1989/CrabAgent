"""Run in an isolated cache directory with apple2 and local MLX model folders."""

import json
import os
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

from rapidfuzz.distance import Levenshtein

samples = [
    "打开系统设置",
    "帮我查一下今天还有哪些待办事项",
    "先不要发送，等我确认后再发",
    "把这个窗口移到左边，然后打开右边的文件夹",
    "帮我检查一下 CrabAgent 里面的 MCP 服务",
    "把 FastAPI 接口改成异步的",
    "帮我看一下 GitHub 上的代码",
    "查一下红圈 CRM 里面的回款情况",
    "把这份合同的付款日期改成下周三，不要修改金额",
    "帮我看看这个项目为什么回款比上个月少，然后把相关合同列出来",
]
paths = [f"synth{i}.wav" for i in range(len(samples))]
for text, path in zip(samples, paths):
    if not Path(path).exists():
        subprocess.run(["say", "-v", "Tingting", "-o", "sample.aiff", text], check=True)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", "sample.aiff", path], check=True)
engine = sys.argv[1]
if engine in ("speech", "dictation"):
    rows = [
        json.loads(line) for line in subprocess.check_output(["./apple2", engine, *paths], timeout=120).splitlines()
    ]
else:
    from mlx_audio.stt import load

    model = load(str(Path(engine).resolve()))
    rows = []
    for path in paths:
        start = time.perf_counter()
        text = model.generate(path).text
        rows.append(dict(text=text, seconds=time.perf_counter() - start))
assert len(rows) == len(samples)
for row, ref in zip(rows, samples):
    row["ref"] = ref
    print(row["text"])
if engine in ("speech", "dictation") and os.getenv("ASR_HINTS"):
    engine += "-hints"
Path(engine + ".results").write_text(json.dumps(rows, ensure_ascii=False, indent=2))


def norm(text):
    return "".join(c for c in unicodedata.normalize("NFKC", text).casefold() if c.isalnum())


pairs = [(norm(r["ref"]), norm(r["text"])) for r in rows]
print(
    engine,
    sum(a == b for a, b in pairs),
    sum(Levenshtein.distance(a, b) for a, b in pairs),
    sum(len(a) for a, b in pairs),
)
