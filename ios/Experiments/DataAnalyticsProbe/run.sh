#!/bin/bash
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
support=${PYTHON_IOS_SUPPORT:?Set PYTHON_IOS_SUPPORT to the extracted BeeWare 3.13-b18 directory}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
skill=${DATA_ANALYTICS_SKILL:-"$HOME/.crabagent/skills/data-analytics"}
destination=${1:?Pass an Xcode destination, e.g. platform=iOS Simulator,id=...}
work=$(mktemp -d "${TMPDIR:-/tmp}/data-analytics-ios.XXXXXX")
cp -R "$support/testbed" "$work/testbed"
rm "$work/testbed/Python.xcframework"
ln -s "$(cd "$support" && pwd)/Python.xcframework" "$work/testbed/Python.xcframework"
mkdir -p "$work/testbed/iOSTestbed/app/data-analytics/scripts"
cp "$here/probe.py" "$work/testbed/iOSTestbed/app/crab_probe.py"
cp "$skill/SKILL.md" "$work/testbed/iOSTestbed/app/data-analytics/"
for file in calculator.py information_get.py execute_dsl_query.py call_api_get_models.py logger.py DSL.md; do
    cp "$skill/scripts/$file" "$work/testbed/iOSTestbed/app/data-analytics/scripts/"
done
# Optional single-tenant config for a live read-only probe. Never picked up
# from the skill directory; the caller must pass an explicit file.
live=()
if [[ -n ${API_CONFIG_FILE:-} ]]; then
    cp "$API_CONFIG_FILE" "$work/testbed/iOSTestbed/app/data-analytics/api_config.json"
    chmod 600 "$work/testbed/iOSTestbed/app/data-analytics/api_config.json"
    live+=(--live)
fi
args=()
# Never reuse the shipping app's identifier: xcodebuild installs the test host
# under this id and replaces the real CrabAgent on the device.
if [[ ${TEST_BUNDLE_ID:-} == com.crabagent.ios ]]; then
    echo "TEST_BUNDLE_ID must not be the shipping app id (com.crabagent.ios)" >&2
    exit 2
fi
if [[ -n ${TEST_BUNDLE_ID:-} ]]; then
    [[ $TEST_BUNDLE_ID =~ ^[A-Za-z0-9.-]+$ ]]
    sed -i '' "s/org\.python\.iOSTestbed/${TEST_BUNDLE_ID}/g" "$work/testbed/iOSTestbed.xcodeproj/project.pbxproj"
fi
signing=()
if [[ ${DEVICE_BUILD:-0} == 1 ]]; then
    signing+=(-allowProvisioningUpdates DEVELOPMENT_TEAM="${DEVICE_TEAM:?Set DEVICE_TEAM to the Apple Development team}")
    sed -i '' "s/DEVELOPMENT_TEAM = \"\";/DEVELOPMENT_TEAM = $DEVICE_TEAM;/g" "$work/testbed/iOSTestbed.xcodeproj/project.pbxproj"
    sed -i '' "s#<string>org.python.iOSTestbed</string>#<string>${TEST_BUNDLE_ID:?Device builds require TEST_BUNDLE_ID}</string>#" "$work/testbed/iOSTestbed/iOSTestbed-Info.plist"
fi
python3 - "$work/testbed/iOSTestbed.xctestplan" "${APP_PACKAGES:-}" "${live[*]:-}" <<'PY'
import json
from pathlib import Path
import shutil
import sys

plan = Path(sys.argv[1])
entries = [{'argument': 'crab_probe'}]
if sys.argv[2]:
    shutil.copytree(sys.argv[2], plan.parent / 'iOSTestbed' / 'app_packages', dirs_exist_ok=True)
    entries.append({'argument': '--dependencies'})
for flag in filter(None, sys.argv[3].split()):
    entries.append({'argument': flag})
obj = json.loads(plan.read_text())
obj['defaultOptions']['commandLineArgumentEntries'] = entries
plan.write_text(json.dumps(obj))
PY
printf 'Probe build and test results: %s\n' "$work"
xcodebuild test -project "$work/testbed/iOSTestbed.xcodeproj" -scheme iOSTestbed \
    -destination "$destination" -derivedDataPath "$work/build" \
    -resultBundlePath "$work/probe.xcresult" ${signing[@]+"${signing[@]}"}
