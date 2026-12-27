#!/bin/zsh
# Generate the extension icons from the canonical Cue artwork.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
swift scripts/generate_icon.swift --extension-only
