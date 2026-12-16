#!/bin/bash
# Debug variant of replay.sh: keeps the build directory and prints the failing precondition.
set -u
cd "$(dirname "$0")"
tmp=${CRAB_KEEP_DIR:-/tmp/crab588-replay-keep}
rm -rf "$tmp"
mkdir -p "$tmp"
{
  printf 'import AppKit\nimport Vision\n'
  sed -n '/^struct OcrLine {/,/^func navNode(/{ /^func navNode(/!p; }' ../../helper/macos-helper.swift
  cat replay.swift
} > "$tmp/main.swift"
swiftc -g -Onone "$tmp/main.swift" -o "$tmp/replay" 2>&1 | head -20
echo "built: $tmp/replay"
"$tmp/replay" "${1:-1}"
echo "exit=$?"
