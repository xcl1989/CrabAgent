#!/usr/bin/env bash
# End-to-end: iOS app (simulator) <-> real desktop serve (isolated DB).
#
# Boots a throwaway `crabagent --serve`, registers a user, sets the default
# workspace, mints a pairing code, then runs DesktopLinkFlow with the URL and
# code injected. The phone pairs by typing the code (the simulator has no
# camera), hands off text, relaunches, and unpairs. Nothing touches the real DB.
#
# Usage: scripts/verify_mobile_link_ios.sh [simulator-udid]
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

UDID="${1:-$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; print(next(x["udid"] for v in d.values() for x in v if x.get("state")=="Booted"))')}"

TMP="$(mktemp -d -t crab-ios-link)"
mkdir -p "$TMP/ws" "$TMP/home/.crabagent"
cleanup() { [ -n "${SERVE_PID:-}" ] && kill "$SERVE_PID" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

cd src
HOME="$TMP/home" CRAB_DB_URL="sqlite+aiosqlite:///$TMP/t.db" CRAB_JWT_SECRET=ios-e2e \
  python3 -m crabagent --serve --port 5299 >"$TMP/serve.log" 2>&1 &
SERVE_PID=$!
cd ..
for _ in $(seq 1 60); do curl -sf http://127.0.0.1:5299/health >/dev/null 2>&1 && break; sleep 0.5; done

api() {
  curl -s -m 10 -X "$1" "http://127.0.0.1:5299$2" -H 'Content-Type: application/json' ${3:+-H "Authorization: Bearer $3"} -d "${4:-}"
}
api POST /api/auth/register "" '{"username":"ios","password":"iospass123"}' >/dev/null
TOK="$(api POST /api/auth/login "" '{"username":"ios","password":"iospass123"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')"
api PUT /api/pairing/config "$TOK" "{\"server_url\":\"http://127.0.0.1:5299\",\"default_workspace\":\"$TMP/ws\"}" >/dev/null
PAIR="$(api POST /api/pairing/code "$TOK" '{}')"
CODE="$(printf '%s' "$PAIR" | python3 -c 'import sys,json;print(json.load(sys.stdin)["code"])')"

# Seed a pending approval so the phone has a request to decide.
cd src
HOME="$TMP/home" python3 "$OLDPWD/scripts/seed_mobile_link_request.py" "$TMP/t.db"
cd ..
echo "serve pid=$SERVE_PID  code=$CODE  sim=$UDID"

cd ios/App
# `TEST_RUNNER_*` is not forwarded by `xcodebuild test`; build for testing, then
# write the variables into the xctestrun's TestEnvironmentVariables.
BUILD_DIR="$PWD/build/DerivedData/Build/Products"
if ! xcodebuild -project CrabAgent.xcodeproj -scheme CrabAgent -destination "id=$UDID" \
  -derivedDataPath "$PWD/build/DerivedData" -skipPackageUpdates CODE_SIGNING_ALLOWED=NO build-for-testing \
  >"$TMP/build-for-testing.log" 2>&1; then
  echo "build-for-testing failed:" >&2
  grep -E 'error:' "$TMP/build-for-testing.log" | head -20 >&2
  exit 1
fi

XCTESTRUN="$(ls "$BUILD_DIR"/*.xctestrun | head -1)"
python3 "$OLDPWD/scripts/patch_xctestrun_env.py" "$XCTESTRUN" "DESKTOP_URL=http://127.0.0.1:5299" "DESKTOP_CODE=$CODE"

set +e
xcodebuild -xctestrun "$XCTESTRUN" -destination "id=$UDID" -parallel-testing-enabled NO \
  -only-testing:CrabAgentUITests/DesktopLinkFlow test-without-building >"$TMP/xcodebuild.log" 2>&1
RC=$?
set -e
grep -E 'Test Case|error:|TEST SUCCEEDED|TEST FAILED|skipped' "$TMP/xcodebuild.log" | tail -20
if [ "$RC" -ne 0 ]; then
  # Leave a screenshot of the simulator for post-mortem; the app usually sits on
  # the last screen the test saw.
  xcrun simctl io "$UDID" screenshot "$TMP/failure.png" >/dev/null 2>&1 || true
  cp "$TMP/failure.png" /tmp/crab-ios-link-failure.png 2>/dev/null || true
  echo "screenshot: /tmp/crab-ios-link-failure.png"
fi
exit "$RC"
