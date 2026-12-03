#!/usr/bin/env bash
set -euo pipefail

# Syncs Sources/OpenUsage/Localizable.xcstrings with the strings the app's code asks to localize.
# The compiler lists them while building; xcstringstool adds new keys and marks gone ones stale.
#
# Usage: script/sync_strings.sh [--check]
#   --check  change nothing; fail when a sync would change the catalog, or a key lacks Chinese,
#            or a key is stale.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CATALOG="$ROOT_DIR/Sources/OpenUsage/Localizable.xcstrings"
SCRATCH="$ROOT_DIR/.build/strings"
STRINGSDATA="$SCRATCH/stringsdata"

rm -rf "$STRINGSDATA"
mkdir -p "$STRINGSDATA"
swift build --product OpenUsage --scratch-path "$SCRATCH" \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$STRINGSDATA"

# Dependencies emit their own strings too; keep only the app's.
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(
  grep -lE "\"source\" *: *\"$ROOT_DIR/Sources/OpenUsage(App)?/" "$STRINGSDATA"/*.stringsdata
)

target="$CATALOG"
if [ "${1:-}" = "--check" ]; then
  target="$SCRATCH/Localizable.xcstrings"
  cp "$CATALOG" "$target"
fi
xcrun xcstringstool sync "$target" --stringsdata "${sources[@]}"

[ "${1:-}" = "--check" ] || exit 0
status=0
if ! diff -q "$CATALOG" "$target" >/dev/null; then
  echo "Localizable.xcstrings is out of date with the code; run script/sync_strings.sh" >&2
  diff "$CATALOG" "$target" | head -40 >&2
  status=1
fi
untranslated="$(jq -r '.strings | to_entries[]
  | select(.value.extractionState == "stale" or .value.localizations["zh-Hans"].stringUnit.state != "translated")
  | .key' "$target")"
if [ -n "$untranslated" ]; then
  echo "Strings that are stale or lack a translated zh-Hans value:" >&2
  echo "$untranslated" >&2
  status=1
fi
exit "$status"
