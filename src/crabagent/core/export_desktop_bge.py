"""Build-time only: export the pinned BGE checkpoint, never user memory."""

import shutil
import sys
from pathlib import Path

REVISION = "7999e1d3359715c523056ef9478215996d62a620"


def export(dest: Path):
    import torch
    from huggingface_hub import snapshot_download
    from transformers import AutoModel

    args = dict(revision=REVISION, allow_patterns=["config.json", "model.safetensors", "tokenizer.json"])
    try:
        source = Path(snapshot_download("BAAI/bge-small-zh-v1.5", local_files_only=True, **args))
    except FileNotFoundError:
        source = None
    if source is None or not all((source / name).is_file() for name in args["allow_patterns"]):
        source = Path(snapshot_download("BAAI/bge-small-zh-v1.5", **args))

    class Encoder(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.bert = AutoModel.from_pretrained(source, local_files_only=True, attn_implementation="eager")

        def forward(self, input_ids, attention_mask):
            mask = (1.0 - attention_mask[:, None, None, :].float()) * -10000.0
            return self.bert(input_ids=input_ids, attention_mask=mask).last_hidden_state[:, 0, :]

    dest.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source / "tokenizer.json", dest / "tokenizer.json")
    x = torch.ones((2, 12), dtype=torch.long)
    names = ["input_ids", "attention_mask"]
    torch.onnx.export(
        Encoder().eval(),
        (x, x),
        str(dest / "model.onnx"),
        input_names=names,
        output_names=["cls"],
        dynamic_axes={k: {0: "batch", 1: "seq"} for k in names},
        opset_version=17,
        dynamo=False,
    )


if __name__ == "__main__":
    export(Path(sys.argv[1]))
