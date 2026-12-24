import os
import sys
from pathlib import Path

from crabagent._version import resolve_version

os.environ.setdefault("LITELLM_LOG", "ERROR")
os.environ.setdefault("LITELLM_LOCAL_MODEL_COST_MAP", "True")

from crabagent.core.config import settings


def _resolve_version() -> str:
    return resolve_version(Path(__file__).resolve().parent, frozen=getattr(sys, "frozen", False))


__version__ = _resolve_version()
__all__ = ["settings", "__version__"]
