#!/bin/bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Compile the actual recognition routines without linking the daemon or input code.
{
  printf 'import AppKit\nimport Vision\n'
  sed -n '/^struct OcrLine {/,/^func navNode(/{ /^func navNode(/!p; }' ../../helper/macos-helper.swift
  cat replay.swift
} > "$tmp/main.swift"
swiftc -O "$tmp/main.swift" -o "$tmp/replay"
"$tmp/replay" "${1:-1}"
