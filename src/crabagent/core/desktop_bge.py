"""Offline CPU encoder for the desktop bundle. Only supports BGE-small-zh-v1.5."""

from pathlib import Path


class DesktopBGE:
    def __init__(self, directory: Path):
        import onnxruntime as ort
        from tokenizers import Tokenizer

        options = ort.SessionOptions()
        options.intra_op_num_threads = 2
        self.session = ort.InferenceSession(str(directory / "model.onnx"), options, providers=["CPUExecutionProvider"])
        self.tokenizer = Tokenizer.from_file(str(directory / "tokenizer.json"))
        self.tokenizer.enable_truncation(max_length=512)
        self.tokenizer.enable_padding(pad_id=0, pad_token="[PAD]")

    def encode(self, text, *, normalize_embeddings=True):
        import numpy as np

        single = isinstance(text, str)
        texts = [text] if single else text
        output = np.empty((len(texts), 512), dtype=np.float32)
        # Limit peak attention memory during startup backfill.
        for i in range(0, len(texts), 8):
            batch = self.tokenizer.encode_batch([s.strip().lower() for s in texts[i : i + 8]])
            inputs = {
                "input_ids": np.asarray([item.ids for item in batch], dtype=np.int64),
                "attention_mask": np.asarray([item.attention_mask for item in batch], dtype=np.int64),
            }
            (cls,) = self.session.run(["cls"], inputs)
            if normalize_embeddings:
                cls /= np.maximum(np.linalg.norm(cls, axis=1, keepdims=True), 1e-12)
            output[i : i + len(batch)] = cls
        return output[0] if single else output
