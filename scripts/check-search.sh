#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/search-checks"; rmdir "$tmp"' EXIT
sources=(macos/Gogo/Gogo/Shared/Models.swift macos/Gogo/Gogo/Shared/IndexSearch.swift)
flags=(-O -parse-as-library)
if [[ "${1:-}" != "--benchmark" ]]; then
    flags+=(-D APP_MODEL_CHECKS)
    sources+=(
        macos/Gogo/Gogo/Shared/AppModel.swift
        macos/Gogo/Gogo/Shared/ResultStore.swift
        macos/Gogo/Gogo/Shared/IndexTSV.swift
        macos/Gogo/Gogo/Shared/Platform.swift
        macos/Gogo/Gogo/Shared/Scanning.swift
        macos/Gogo/Gogo/Shared/SwiftScanner.swift
        macos/Gogo/Gogo/macOS/GoScanner.swift
    )
fi
xcrun swiftc "${flags[@]}" \
    "${sources[@]}" tests/SearchChecks.swift -o "$tmp/search-checks"
if [[ "${1:-}" == "--benchmark" || "${1:-}" == "--index-benchmark" || "${1:-}" == "--scanner-benchmark" ]]; then
    /usr/bin/time -l "$tmp/search-checks" "$1"
else
    "$tmp/search-checks"
fi
