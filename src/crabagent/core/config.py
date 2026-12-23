from pathlib import Path

from pydantic_settings import BaseSettings


def _default_db_url() -> str:
    d = Path.home() / ".crabagent"
    d.mkdir(exist_ok=True)
    return f"sqlite+aiosqlite:///{d / 'crabagent.db'}"


_ENCRYPTION_KEY_CACHE: dict[Path, str] = {}


class Settings(BaseSettings):
    model_config = {
        "env_prefix": "CRAB_",
        "env_file": ".env",
        "env_file_encoding": "utf-8",
        "extra": "ignore",
    }

    workspace: Path = Path.cwd()

    max_iterations: int = 200
    max_tokens: int = 16384
    reasoning_effort: str = "medium"

    skills_dir: Path | None = None
    skills_paths: list[str] = []
    disable_opencode_skills: bool = False

    db_url: str = ""
    redis_url: str = "redis://localhost:6379/0"
    jwt_secret: str = "crabagent-secret-change-me"
    jwt_expire_minutes: int = 43_200
    # iOS companion pairing (roadmap F1). Fallback for the phone-facing base
    # URL when no value is saved in settings (``mobile_link_config``).
    mobile_server_url: str = ""
    mobile_device_token_days: int = 90

    serve_host: str = "0.0.0.0"
    serve_port: int = 5210

    web_proxy: str = ""

    language: str = "en"

    default_model: str = "gpt-4o"

    encryption_key: str = ""

    auto_approve_tools: bool = False

    bash_blocked_patterns: list[str] = [
        "rm -rf /",
        "rm -rf /*",
        "mkfs",
        "dd if=",
        "dd of=/dev/",
        "shutdown",
        "reboot",
        "init 0",
        "init 6",
        ":(){ :|:& };:",
        "fork bomb",
    ]
    bash_block_privilege_escalation: bool = True
    bash_max_output_length: int = 50000
    bash_block_background: bool = False

    model_token_limits: dict[str, int] = {}
    model_vision_support: dict[str, bool] = {}
    supports_vision: bool | None = None
    context_compression_threshold: float = 0.8
    context_keep_recent: int = 6

    memory_auto_extract: bool = True
    memory_auto_recall: bool = True
    memory_max_inject: int = 5
    # Minimum cosine similarity for a vector hit to be fused into auto-recall.
    # Calibrated for BAAI/bge-small-zh-v1.5 (cosine scores sit ~0.12 higher than MiniLM).
    memory_vector_threshold: float = 0.58
    # Local sentence-transformers model for memory embeddings (512-dim, 512 tokens, ~95 MB).
    memory_embedding_model: str = "BAAI/bge-small-zh-v1.5"
    # P1: evidence-gated, closed-vocabulary preference extraction.
    memory_extraction_v2: bool = True
    session_memory_models: list[str] = []  # Explicit provider-name:wire-model allowlist.

    # ── LLM retry / resilience ──
    llm_retry_max: int = 3
    llm_retry_base_delay: float = 2.0
    llm_retry_max_delay: float = 60.0
    llm_request_timeout: int = 120

    browser_strategy: str = "dom"
    browser_screenshot_to_llm: bool = True
    browser_screenshot_history: int = 3
    browser_screenshot_max_bytes: int = 1_500_000

    molt_keep_count: int = 20
    molt_keep_days: int = 7

    def model_post_init(self, __context) -> None:
        if not self.db_url:
            self.db_url = _default_db_url()

    @staticmethod
    def _user_config_dir() -> Path:
        d = Path.home() / ".crabagent"
        d.mkdir(exist_ok=True)
        return d

    def get_encryption_key(self) -> str:
        if self.encryption_key:
            return self.encryption_key
        home = Path.home()
        cached = _ENCRYPTION_KEY_CACHE.get(home)
        if cached:
            return cached
        key_path = self._user_config_dir() / "encryption_key"
        if key_path.exists():
            key = key_path.read_text().strip()
            if key:
                _ENCRYPTION_KEY_CACHE[home] = key
            return key
        from cryptography.fernet import Fernet

        key = Fernet.generate_key().decode()
        key_path.write_text(key)
        _ENCRYPTION_KEY_CACHE[home] = key
        return key

    def save_last_model(self, model: str) -> None:
        (self._user_config_dir() / "last_model").write_text(model)

    def load_last_model(self) -> str | None:
        p = self._user_config_dir() / "last_model"
        if p.exists():
            model = p.read_text().strip()
            return model or None
        return None

    def skill_discovery_dirs(self) -> list[Path]:
        dirs: list[Path] = []
        if self.skills_dir:
            dirs.append(self.skills_dir)
        for p in self.skills_paths:
            dirs.append(Path(p))
        candidate = self.workspace / ".crabagent" / "skills"
        if candidate.exists():
            dirs.append(candidate)
        if not self.disable_opencode_skills:
            candidate = self.workspace / ".opencode" / "skills"
            if candidate.exists():
                dirs.append(candidate)
        home = Path.home()
        global_dir = home / ".crabagent" / "skills"
        if global_dir.exists():
            dirs.append(global_dir)
        if not self.disable_opencode_skills:
            global_opencode = home / ".opencode" / "skills"
            if global_opencode.exists():
                dirs.append(global_opencode)
        return dirs


settings = Settings()
