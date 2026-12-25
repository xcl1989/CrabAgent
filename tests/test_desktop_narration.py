"""Guard against desktop builds silently omitting optional-at-import narration modules."""

import ast
import tomllib
from pathlib import Path

from packaging.requirements import Requirement

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "src/crabagent"


def test_desktop_narration_dependencies():
    manifest = PACKAGE / "desktop-requirements.txt"
    desktop = {Requirement(line) for line in manifest.read_text().splitlines() if line and not line.startswith("#")}
    runtime = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["dependencies"]
    required = {Requirement(line).name: Requirement(line) for line in runtime}
    for name in ("edge-tts", "tinytag"):
        assert required[name] in desktop
    # 7.2.8 was bundled successfully but failed the live WebSocket handshake with HTTP 403.
    assert "7.2.8" not in required["edge-tts"].specifier
    for entry in (ROOT / "scripts/build-desktop.sh", ROOT / "scripts/build-desktop.ps1", PACKAGE / "cli/__main__.py"):
        assert manifest.name in entry.read_text(encoding="utf-8")
    for spec in (ROOT / "crabagent.spec", PACKAGE / "crabagent.spec"):
        tree = ast.parse(spec.read_text(encoding="utf-8"))
        hidden = next(
            node.value
            for node in tree.body
            if isinstance(node, ast.Assign)
            and any(isinstance(t, ast.Name) and t.id == "HIDDEN_IMPORTS" for t in node.targets)
        )
        imports = {node.value for node in hidden.elts if isinstance(node, ast.Constant)}
        assert {"edge_tts", "tinytag", "crabagent.core.agent.tools.narration"} <= imports
        checks = next(
            node.iter
            for node in tree.body
            if isinstance(node, ast.For) and isinstance(node.target, ast.Name) and node.target.id == "dep"
        )
        assert {"edge_tts", "tinytag"} <= set(ast.literal_eval(checks))
