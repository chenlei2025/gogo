#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/bin"
cd "$ROOT/scanner"
go build -o "$ROOT/bin/gogo-scan" ./cmd/gogo-scan
echo "Built $ROOT/bin/gogo-scan"
