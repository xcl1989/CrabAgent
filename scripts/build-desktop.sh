#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Building CrabAgent Desktop App ==="
echo ""

# Keep user-local and Homebrew Node installations available in non-login shells.
for node_dir in "$HOME/.local/bin" /usr/local/bin /opt/homebrew/bin; do
  if [ -x "$node_dir/node" ]; then
    export PATH="$node_dir:$PATH"
    break
  fi
done

# Some standalone Node installs omit the npm shim from PATH even though npm is installed.
if ! command -v npm >/dev/null 2>&1; then
  for npm_cli in \
    "$HOME/.local/lib/node_modules/npm/bin/npm-cli.js" \
    /usr/local/lib/node_modules/npm/bin/npm-cli.js \
    /opt/homebrew/lib/node_modules/npm/bin/npm-cli.js; do
    if [ -f "$npm_cli" ]; then
      npm() { node "$npm_cli" "$@"; }
      break
    fi
  done
fi
if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
  echo "Error: Node.js and npm are required to build the desktop app."
  exit 127
fi

# 1. Build frontend
echo "[1/5] Building frontend..."
cd "$PROJECT_ROOT/frontend"
npm ci --silent 2>/dev/null
npm run build
echo "  Done."

# 2. Copy static to Python package
echo "[2/5] Copying static assets..."
cd "$PROJECT_ROOT"
mkdir -p src/crabagent/static
rm -rf src/crabagent/static/assets
cp -R frontend/dist/index.html frontend/dist/assets src/crabagent/static/
echo "  Done."

# 3. PyInstaller build
echo "[3/5] Compiling Python backend with PyInstaller..."
cd "$PROJECT_ROOT"
PYTHON="${PYTHON:-python3}"
"$PYTHON" -m pip install -r src/crabagent/desktop-requirements.txt -q
"$PYTHON" -m PyInstaller crabagent.spec --clean --noconfirm 2>&1 | tail -1
"$PYTHON" scripts/check_workbench_bundle.py dist/crabagent-backend/crabagent-backend
ls -lh dist/crabagent-backend
echo "  Done."

# 4. Copy backend binary to Electron resources
echo "[4/5] Copying backend to Electron app..."
mkdir -p src/crabagent/electron/resources
if [ -e src/crabagent/electron/resources/crabagent-backend ]; then
  mv src/crabagent/electron/resources/crabagent-backend "src/crabagent/electron/resources/crabagent-backend.before-$(date +%Y%m%d-%H%M%S)"
fi
cp -R dist/crabagent-backend src/crabagent/electron/resources/
echo "  Done."

# 5. Build Electron .app
echo "[5/6] Building Electron .app..."
cd "$PROJECT_ROOT/src/crabagent/electron"
npm ci --silent 2>/dev/null
npx electron-builder --mac --dir -p never -c.directories.output="${CRAB_DESKTOP_OUTPUT:-dist-electron}" 2>&1 | tail -5

# 6. Build DMG with electron-builder (drag-to-Applications layout from package.json)
echo "[6/6] Creating .dmg with electron-builder..."
npx electron-builder --mac dmg -p never -c.directories.output="${CRAB_DESKTOP_OUTPUT:-dist-electron}" 2>&1 | tail -3

echo ""
echo "=== Build Complete! ==="
ls -lh "${CRAB_DESKTOP_OUTPUT:-dist-electron}"/CrabAgent-*-arm64.dmg | tail -1
