#!/bin/bash
# Prepares the embedded CPython runtime for the iOS app target.
#
# Outputs (git-ignored, rebuilt on demand):
#   ios/App/Python.xcframework      - BeeWare CPython 3.13
#   ios/App/app_packages           - pure-Python deps + cross-compiled wheels
#
# Usage: ios/scripts/prepare_python.sh [--device]
#   --device  also cross-compiles the iphoneos (arm64) pydantic-core wheel.
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
app=$(cd "$here/../App" && pwd)
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
export PATH="$HOME/.cargo/bin:$HOME/.local/bin:$PATH"

support=${PYTHON_IOS_SUPPORT:-}
if [[ -z $support ]]; then
    cache="$here/.cache"
    if [[ ! -d $cache/support/Python.xcframework ]]; then
        echo "Downloading BeeWare CPython 3.13-b18 ..." >&2
        mkdir -p "$cache/support"
        curl -fsSL --retry 3 -o "$cache/python.tgz" \
            https://github.com/beeware/Python-Apple-support/releases/download/3.13-b18/Python-3.13-iOS-support.b18.tar.gz
        tar -xzf "$cache/python.tgz" -C "$cache/support"
    fi
    support="$cache/support"
fi
[[ -d $support/Python.xcframework ]] || { echo "PYTHON_IOS_SUPPORT has no Python.xcframework" >&2; exit 2; }
support=$(cd "$support" && pwd)
echo "Using CPython support: $support" >&2

# --- 1. Framework + stdlib ----------------------------------------------------
if [[ "$(cd "$support" && pwd)" != "$app" ]]; then
    rm -rf "$app/Python.xcframework" "$app/Resources"
    cp -R "$support/Python.xcframework" "$app/Python.xcframework"
fi
# build/ holds the plist template install_python needs at build time.
# BeeWare ships Headers but no clang module map, which Swift needs to
# `import Python`. Generate one for each slice.
for framework in "$app/Python.xcframework"/*/Python.framework; do
    mkdir -p "$framework/Modules"
    cat > "$framework/Modules/module.modulemap" <<'MAP'
framework module Python {
    umbrella header "Python.h"
    export *
    link framework "Python"
}
MAP
done
# The stdlib is copied into the bundle by the "Process Python libraries"
# build phase from the xcframework; nothing to stage under Resources/.

# --- 2. Pure-Python dependencies ----------------------------------------------
build="$here/.build"
rm -rf "$build/app_packages" && mkdir -p "$build/app_packages"
python3 - "$build/app_packages" "$here/requirements.txt" <<'PY'
import json, os, sys, zipfile
from concurrent.futures import ThreadPoolExecutor
from urllib.request import urlopen

site, lock = sys.argv[1], sys.argv[2]
specs = [l.strip() for l in open(lock) if l.strip() and not l.startswith("#") and "pydantic-core" not in l]

def fetch(spec):
    name, _, version = spec.partition("==")
    d = json.load(urlopen(f"https://pypi.org/pypi/{name}/{version}/json", timeout=30))
    wheels = [x for x in d["urls"] if x["filename"].endswith(".whl")
              and ("py3-none-any" in x["filename"] or "py2.py3-none-any" in x["filename"])]
    if not wheels:
        raise SystemExit(f"no pure wheel for {spec}")
    wheel = wheels[0]
    dest = os.path.join(site, wheel["filename"])
    with urlopen(wheel["url"], timeout=180) as r, open(dest, "wb") as f:
        f.write(r.read())
    with zipfile.ZipFile(dest) as z:
        z.extractall(site)
    os.remove(dest)
    return wheel["filename"]

with ThreadPoolExecutor(max_workers=6) as pool:
    for name in pool.map(fetch, specs):
        print("  ", name, file=sys.stderr)
PY

# --- 3. Cross-compiled pydantic-core ------------------------------------------
pdc_version=$(grep -o 'pydantic-core==[0-9.]*' "$here/requirements.txt" | cut -d= -f3)
[[ -n $pdc_version ]] || { echo "requirements.txt must pin pydantic-core" >&2; exit 2; }

ensure_maturin() {
    command -v maturin >/dev/null && return
    [[ -x $build/venv/bin/maturin ]] && { export PATH="$build/venv/bin:$PATH"; return; }
    mkdir -p "$build/wheels"
    local wheel
    wheel=$(ls -1 "$build/wheels"/maturin-*.whl 2>/dev/null | head -1 || true)
    if [[ -z $wheel ]]; then
        local url
        url=$(python3 -c '
import json
from urllib.request import urlopen
d = json.load(urlopen("https://pypi.org/pypi/maturin/json", timeout=30))
print(next(x["url"] for x in d["urls"] if "universal2" in x["filename"] and "py3-none" in x["filename"]))
')
        wheel="$build/wheels/${url##*/}"
        curl -fsSL --retry 3 -o "$wheel" "$url"
    fi
    if command -v uv >/dev/null 2>&1; then
        uv venv -q --python 3.13 --allow-existing "$build/venv"
        uv pip install -q --python "$build/venv/bin/python" "$wheel"
    else
        python3 -m venv "$build/venv"
        "$build/venv/bin/pip" install -q "$wheel"
    fi
    export PATH="$build/venv/bin:$PATH"
}

build_pdc() {
    local target=$1 out_dir=$2 slice tag rustflags
    [[ -n $(ls -A "$out_dir" 2>/dev/null) ]] && { echo "pydantic-core cached: $target" >&2; return; }
    ensure_maturin
    local src="$build/pdc-src"
    if [[ ! -d $src ]]; then
        mkdir -p "$src"
        curl -fsSL --retry 3 -o "$src/pdc.tar.gz" \
            "https://files.pythonhosted.org/packages/source/p/pydantic-core/pydantic_core-$pdc_version.tar.gz"
        tar -xzf "$src/pdc.tar.gz" -C "$src"
    fi
    local crate; crate=$(find "$src" -maxdepth 1 -type d -name 'pydantic_core-*' | head -1)
    local cc_prefix platform_cfg
    case $target in
        aarch64-apple-ios-sim)
            slice="$support/Python.xcframework/ios-arm64_x86_64-simulator"
            tag=ios_18_0_arm64_iphonesimulator
            cc_prefix=arm64-apple-ios-simulator
            platform_cfg="$slice/platform-config/arm64-iphonesimulator"
            rustflags="-C link-arg=-undefined -C link-arg=dynamic_lookup" ;;
        aarch64-apple-ios)
            slice="$support/Python.xcframework/ios-arm64"
            tag=ios_18_0_arm64_iphoneos
            cc_prefix=arm64-apple-ios
            platform_cfg="$slice/platform-config/arm64-iphoneos"
            rustflags="-C link-arg=-undefined -C link-arg=dynamic_lookup" ;;
    esac
    mkdir -p "$out_dir"
    local py313="$build/venv/bin/python"
    [[ -x $py313 ]] || py313=$(command -v python3.13)
    (
        cd "$crate"
        export PYTHONPATH="$platform_cfg:$build/app_packages"
        export _PYTHON_HOST_PLATFORM=$tag
        export PYO3_CROSS_LIB_DIR="$slice/lib-arm64" PYO3_CROSS_PYTHON_VERSION=3.13
        export PYO3_CROSS_PYTHON_IMPLEMENTATION=CPython
        export CARGO_TARGET_DIR="$build/cargo-$target"
        export CC="$slice/bin/${cc_prefix}-clang" AR="$slice/bin/${cc_prefix}-ar"
        export CARGO_TARGET_$(echo "$target" | tr 'a-z-' 'A-Z_')_RUSTFLAGS="$rustflags"
        maturin build --release --target "$target" -o "$out_dir" -i "$py313"
    )
}

build_pdc aarch64-apple-ios-sim "$build/pdc-sim"
rm -rf "$app/app_packages_platform"
mkdir -p "$app/app_packages_platform/iphonesimulator"
for w in "$build/pdc-sim"/*.whl; do
    python3 -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$w" "$app/app_packages_platform/iphonesimulator"
done
# Device native slices are built on demand and kept separate from simulator
# slices so the Xcode build phase always embeds the exact matching architecture.
if [[ ${1:-} == --device ]]; then
    rustup target add aarch64-apple-ios >/dev/null 2>&1 || true
    build_pdc aarch64-apple-ios "$build/pdc-device"
    mkdir -p "$app/app_packages_platform/iphoneos"
    for w in "$build/pdc-device"/*.whl; do
        python3 -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$w" "$app/app_packages_platform/iphoneos"
    done
fi

# Pure-Python packages go in app_packages; platform-specific native wheels
# (pydantic_core) are overlaid per EFFECTIVE_PLATFORM_NAME at build time.
rm -rf "$app/app_packages"
cp -R "$build/app_packages" "$app/app_packages"
find "$app/app_packages" "$app/app_packages_platform" -name '__pycache__' -type d -prune -exec rm -rf {} +
find "$app/app_packages" "$app/app_packages_platform" \( -name '*.pyc' -o -name '.DS_Store' \) -delete
echo "Python runtime ready under $app" >&2
