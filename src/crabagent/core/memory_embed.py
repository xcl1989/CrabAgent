"""Memory vector encoding module — non-blocking lazy load, mirror fallback, graceful degrade.

Provides ``encode(text)`` → bytes, ``encode_batch(texts)`` → list[bytes],
and ``encode_query(text)`` → ndarray for semantic similarity search. If
``sentence-transformers`` is not installed or the model is still downloading,
callers receive ``None`` immediately and fall back to keyword/LIKE recall.

Default model: ``BAAI/bge-small-zh-v1.5`` (512-dim, 512 tokens, ~95 MB, strong
Chinese + solid English/cross-lingual retrieval). Configurable via
``CRAB_MEMORY_EMBEDDING_MODEL``.

Loading strategy:
  1. Offline local cache first (``local_files_only=True``, ~70 ms, 0 network).
  2. Online download using ``settings.web_proxy`` if configured.
  3. Automatic fallback to ``https://hf-mirror.com`` when default HF fails and
     ``HF_ENDPOINT`` is not explicitly overridden.
  4. Never blocks an active chat turn on a cold download — hot paths return
     ``None`` while a single background task fetches the model, and failed
     downloads retry after a cooldown instead of locking out the whole process.

Environment variable ``CRAB_MEMORY_EMBEDDING`` controls behaviour:
  - "auto" (default): use vector search if model is available, else keyword/LIKE
  - "off": never attempt to load the model (skip entirely)
  - "on": require the model, log error on failure
"""

from __future__ import annotations

import asyncio
import logging
import os
import sys
import time
from pathlib import Path

logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Model configuration
# ---------------------------------------------------------------------------

_MODEL_NAME = "BAAI/bge-small-zh-v1.5"
_EMBEDDING_DIM = 512
_HF_MIRROR_ENDPOINT = "https://hf-mirror.com"
_RETRY_COOLDOWN_SECONDS = 300.0

# Singleton state
_MODEL = None
_LOADED_MODEL_NAME: str | None = None
_AVAILABLE: bool | None = None
_MISSING_DEPENDENCY = False
_LAST_FAIL_TIME: float | None = None
_LAST_FAIL_MODEL: str | None = None
_LOAD_TASK: asyncio.Task | None = None
_LOAD_TASK_MODEL: str | None = None


_LAST_FAILURE: dict | None = None


def _record_failure(model: str, exc: Exception) -> None:
    global _LAST_FAILURE
    # Never expose exception messages (paths, proxy credentials or URLs).
    _LAST_FAILURE = {"model": model, "at": int(time.time()), "type": type(exc).__name__}


def runtime_status() -> dict:
    """Snapshot only: no cache probes, loading, encoding or scheduling."""
    target = get_model_name()
    loaded = _LOADED_MODEL_NAME if _MODEL is not None else None
    loading = _LOAD_TASK_MODEL if _LOAD_TASK and not _LOAD_TASK.done() else None
    if _get_mode() == "off":
        state = "disabled"
    elif _MISSING_DEPENDENCY:
        state = "dependency"
    elif loaded == target and _AVAILABLE:
        state = "ready"
    elif loading == target:
        state = "loading"
    elif _LAST_FAIL_MODEL == target and _LAST_FAIL_TIME is not None:
        state = "cooldown" if time.monotonic() - _LAST_FAIL_TIME < _RETRY_COOLDOWN_SECONDS else "failed"
    else:
        state = "mismatch" if loaded else "idle"
    return dict(configured=target, loaded=loaded, loading=loading, state=state, failure=_LAST_FAILURE)


def get_model_name() -> str:
    """Return the configured embedding model name."""
    try:
        from crabagent.core.config import settings

        configured = (getattr(settings, "memory_embedding_model", "") or "").strip()
        if configured:
            return configured
    except Exception:
        pass
    return _MODEL_NAME


def _get_mode() -> str:
    """Return embedding mode from env var."""
    return os.environ.get("CRAB_MEMORY_EMBEDDING", "auto").lower()


def _bundled_bge(model_name: str) -> Path | None:
    if model_name == _MODEL_NAME and getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS) / "memory_bge"
    return None


def _is_cached_locally(model_name: str) -> bool:
    """Fast (<1 ms) check for whether *model_name* already exists on disk."""
    if _bundled_bge(model_name) or Path(model_name).is_dir():
        return True
    try:
        from huggingface_hub import try_to_load_from_cache

        cached = try_to_load_from_cache(model_name, "config.json")
        return isinstance(cached, str)
    except Exception:
        return False


def _configured_web_proxy() -> str:
    try:
        from crabagent.core.config import settings

        return (getattr(settings, "web_proxy", "") or "").strip()
    except Exception:
        return ""


def _load_model_sync(target_model: str):
    """Load *target_model* synchronously (runs inside a worker thread).

    Tries offline cache first, then default HF Hub (honouring ``web_proxy``),
    and finally falls back to ``hf-mirror.com`` when ``HF_ENDPOINT`` is unset.
    """
    directory = _bundled_bge(target_model)
    if directory is not None:
        from crabagent.core.desktop_bge import DesktopBGE

        return DesktopBGE(directory)

    from sentence_transformers import SentenceTransformer

    # 1. Instant offline load when already cached locally.
    try:
        return SentenceTransformer(target_model, local_files_only=True)
    except Exception:
        pass

    # 2. Online download: respect explicit env proxies, otherwise apply web_proxy.
    proxy = _configured_web_proxy()
    saved_env: dict[str, str | None] = {}
    if proxy:
        for key in ("HTTPS_PROXY", "HTTP_PROXY", "https_proxy", "http_proxy"):
            if not os.environ.get(key):
                saved_env[key] = None
                os.environ[key] = proxy
    try:
        try:
            logger.info("Downloading embedding model %s...", target_model)
            return SentenceTransformer(target_model)
        except Exception as primary_exc:
            if os.environ.get("HF_ENDPOINT"):
                raise
            logger.info(
                "Primary HuggingFace download failed for %s (%s); trying mirror %s",
                target_model,
                primary_exc,
                _HF_MIRROR_ENDPOINT,
            )
            from huggingface_hub import snapshot_download

            local_dir = snapshot_download(target_model, endpoint=_HF_MIRROR_ENDPOINT)
            return SentenceTransformer(local_dir, local_files_only=True)
    finally:
        for key, prev in saved_env.items():
            if prev is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = prev


async def _load_in_background(target_model: str, *, schedule_backfill: bool = False) -> bool:
    global _MODEL, _LOADED_MODEL_NAME, _AVAILABLE, _MISSING_DEPENDENCY, _LAST_FAIL_TIME, _LAST_FAIL_MODEL

    try:
        logger.info("loading embedding model %s (async in thread)...", target_model)
        model = await asyncio.to_thread(_load_model_sync, target_model)
        _MODEL = model
        _LOADED_MODEL_NAME = target_model
        _AVAILABLE = True
        _LAST_FAIL_TIME = None
        _LAST_FAIL_MODEL = None
        logger.info("embedding model loaded: %s", target_model)
        if schedule_backfill:
            asyncio.create_task(_backfill_after_download())
        return True
    except ImportError as exc:
        _record_failure(target_model, exc)
        _MISSING_DEPENDENCY = True
        _AVAILABLE = False
        logger.warning("Embedding dependency unavailable for %s; keyword fallback: %s", target_model, exc)
        return False
    except Exception as exc:
        _AVAILABLE = False
        _record_failure(target_model, exc)
        _LAST_FAIL_TIME = time.monotonic()
        _LAST_FAIL_MODEL = target_model
        logger.warning("embedding model load failed (will retry after %ds): %s", int(_RETRY_COOLDOWN_SECONDS), exc)
        return False


async def _backfill_after_download() -> None:
    try:
        from crabagent.core.database import agent_memory_backfill_embeddings

        count = await agent_memory_backfill_embeddings()
        if count:
            logger.info("Backfilled %s memory embeddings after model download", count)
    except Exception:
        logger.debug("Post-download embedding backfill failed", exc_info=True)


async def _ensure_model(*, wait: bool = True, schedule_backfill: bool = False) -> bool:
    """Ensure the configured sentence-transformers model is ready.

    When ``wait=False`` and the model is not yet cached locally, triggers a
    single background download and returns ``False`` immediately so live user
    turns never block on downloading model weights.
    """
    global _LOAD_TASK, _LOAD_TASK_MODEL

    if _get_mode() == "off":
        return False
    if _MISSING_DEPENDENCY:
        return False

    target_model = get_model_name()
    if _AVAILABLE is True and _LOADED_MODEL_NAME == target_model and _MODEL is not None:
        return True

    if (
        _LAST_FAIL_TIME is not None
        and _LAST_FAIL_MODEL == target_model
        and (time.monotonic() - _LAST_FAIL_TIME) < _RETRY_COOLDOWN_SECONDS
    ):
        return False

    cached_locally = _is_cached_locally(target_model)

    if _LOAD_TASK is None or _LOAD_TASK.done() or _LOAD_TASK_MODEL != target_model:
        _LOAD_TASK_MODEL = target_model
        _LOAD_TASK = asyncio.create_task(
            _load_in_background(target_model, schedule_backfill=schedule_backfill and not cached_locally),
            name=f"memory-embed-load:{target_model}",
        )

    if not wait and not cached_locally:
        return False

    try:
        await _LOAD_TASK
    except asyncio.CancelledError:
        raise
    except Exception:
        return False

    return bool(_AVAILABLE is True and _LOADED_MODEL_NAME == target_model and _MODEL is not None)


async def warmup() -> bool:
    """Preload (or download) the embedding model in the background."""
    return await _ensure_model(wait=True, schedule_backfill=False)


async def encode(text: str) -> bytes | None:
    """Encode *text* to a float32 vector serialized as bytes.

    Non-blocking on cold downloads: returns ``None`` immediately while the
    model downloads in the background, and a post-download backfill indexes
    any memories written in the meantime.
    """
    if not await _ensure_model(wait=False, schedule_backfill=True):
        return None
    import numpy as np

    vec = await asyncio.to_thread(
        _MODEL.encode, text, normalize_embeddings=True
    )
    return np.array(vec, dtype=np.float32).tobytes()


async def encode_batch(texts: list[str]) -> list[bytes] | None:
    """Encode a batch of *texts* in one model pass → list of float32 bytes.

    Returns ``[]`` for empty input, or ``None`` when the model is unavailable.
    """
    if not texts:
        return []
    if not await _ensure_model(wait=True):
        return None
    import numpy as np

    vecs = await asyncio.to_thread(
        _MODEL.encode, texts, normalize_embeddings=True
    )
    return [np.asarray(vec, dtype=np.float32).tobytes() for vec in vecs]


_DEFAULT_ENCODE = encode


async def encode_query(text: str):
    """Encode a query string to a float32 numpy array.

    Non-blocking on cold downloads: if the model is not cached locally yet,
    triggers a background download and returns ``None`` so the current turn
    immediately falls back to keyword recall.
    """
    if not await _ensure_model(wait=False, schedule_backfill=True):
        return None
    import numpy as np

    vec = await asyncio.to_thread(
        _MODEL.encode, text, normalize_embeddings=True
    )
    return vec.astype(np.float32)


def decode_embedding(blob: bytes):
    """Deserialize a BLOB back to a float32 sequence (numpy array when installed)."""
    try:
        import numpy as np

        return np.frombuffer(blob, dtype=np.float32)
    except ImportError:
        from array import array

        arr = array("f")
        arr.frombytes(blob)
        return arr


def cosine_similarity(a, b) -> float:
    """Compute cosine similarity between two vectors (already L2-normalised → dot product)."""
    try:
        import numpy as np

        return float(np.dot(a, b))
    except ImportError:
        return float(sum(float(x) * float(y) for x, y in zip(a, b, strict=False)))


__all__ = [
    "get_model_name",
    "warmup",
    "encode",
    "encode_batch",
    "encode_query",
    "decode_embedding",
    "cosine_similarity",
]
