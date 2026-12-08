#!/bin/bash
# Prints the notes for a version from CHANGELOG.md, without the heading.
# Usage: Scripts/changelog.sh 1.1
set -euo pipefail
cd "$(dirname "$0")/.."

notes="$(awk -v version="$1" '/^## / { found = ($2 == version); next } found' CHANGELOG.md)"
if [[ -z "${notes//[[:space:]]/}" ]]; then
    echo "CHANGELOG.md has no notes for $1. Add a \"## $1 - <date>\" section." >&2
    exit 1
fi
# Drop the blank line after the heading.
sed '/./,$!d' <<<"$notes"
