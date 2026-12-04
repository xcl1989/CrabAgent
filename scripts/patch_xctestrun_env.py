"""Inject environment variables into an .xctestrun's UI-test target.

``xcodebuild test`` does not forward ``TEST_RUNNER_*`` to the test process
reliably, so companion end-to-end scripts write the variables straight into the
xctestrun plist and run ``test-without-building`` instead.

Usage: patch_xctestrun_env.py <file.xctestrun> KEY=VALUE [KEY=VALUE ...]
"""

import plistlib
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    path = Path(sys.argv[1])
    pairs = [arg.split("=", 1) for arg in sys.argv[2:]]
    with path.open("rb") as fh:
        data = plistlib.load(fh)

    def inject(target: dict) -> None:
        # `EnvironmentVariables` is the xctestrunner process's environment (what
        # UI tests read via ProcessInfo); `TestEnvironmentVariables` goes to the
        # app under test. Write both so either side can consume them.
        for bucket in ("EnvironmentVariables", "TestEnvironmentVariables"):
            env = target.setdefault(bucket, {})
            for key, value in pairs:
                env[key] = value

    # Modern layout: TestConfigurations -> TestTargets
    for config in data.get("TestConfigurations", []):
        for target in config.get("TestTargets", []):
            if "CrabAgentUITests" in str(target.get("BlueprintName", "")):
                inject(target)
    # Legacy flat layout: top-level keys ending with the target name
    for key, target in data.items():
        if key.endswith("CrabAgentUITests") and isinstance(target, dict):
            inject(target)
    with path.open("wb") as fh:
        plistlib.dump(data, fh)
    print(f"patched {path.name}: {', '.join(k for k, _ in pairs)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
