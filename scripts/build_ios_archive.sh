#!/usr/bin/env bash
# CrabAgent iOS TestFlight Archive & Preflight Script (Phase 4.3).
# Runs contract check -> Swift package tests -> xcodegen -> Release xcarchive.
# Usage: bash scripts/build_ios_archive.sh [archive-output-path]

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARCHIVE_PATH="${1:-$ROOT/ios/App/build/CrabAgent.xcarchive}"
export PATH="/opt/homebrew/bin:$PATH"
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"

echo "==> 1. Verifying provider catalog contract..."
CRAB_DB_URL="sqlite+aiosqlite:////tmp/crab-preflight.db" python3 "$ROOT/scripts/export_provider_catalog.py" --check

echo "==> 2. Running CrabAgentCore Swift Package tests..."
(cd "$ROOT/ios/Packages/CrabAgentCore" && xcrun swift test)

echo "==> 3. Regenerating Xcode project..."
(cd "$ROOT/ios/App" && xcodegen generate)

echo "==> 4. Archiving Release build for iOS..."
mkdir -p "$(dirname "$ARCHIVE_PATH")"
xcodebuild \
  -project "$ROOT/ios/App/CrabAgent.xcodeproj" \
  -scheme CrabAgent \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  archive

echo ""
echo "Archive created at: $ARCHIVE_PATH"
echo "Open in Xcode Organizer or run xcodebuild -exportArchive to upload to TestFlight."
