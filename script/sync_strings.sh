#!/usr/bin/env bash
set -euo pipefail

# Syncs Sources/OpenUsage/Localizable.xcstrings with the strings the app's code asks to localize.
# The compiler lists them while building; xcstringstool adds new keys and marks gone ones stale.
#
# Usage: script/sync_strings.sh [--check]
#   --check  change nothing; fail when a sync would change the catalog, or a key lacks Chinese,
#            or a key is stale, or a translation's placeholders differ from its key's.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CATALOG="$ROOT_DIR/Sources/OpenUsage/Localizable.xcstrings"
SCRATCH="$ROOT_DIR/.build/strings"
STRINGSDATA="$SCRATCH/stringsdata"

mkdir -p "$STRINGSDATA"
swift build --product OpenUsage --scratch-path "$SCRATCH" \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$STRINGSDATA"

# The compiler rewrites a file's strings only when it recompiles that file, so the folder keeps them
# between runs. Use the app's own files that still exist; dependencies emit strings too.
sources=()
for file in "$STRINGSDATA"/*.stringsdata; do
  source="$(jq -r .source "$file")"
  case "$source" in
    "$ROOT_DIR"/Sources/OpenUsage/* | "$ROOT_DIR"/Sources/OpenUsageApp/*) [ -f "$source" ] && sources+=("$file") ;;
  esac
done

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
mismatched="$(jq -r 'def args: [scan("%(?:([0-9]+)\\$)?((?:ll|hh|[lhqztj])?[@a-zA-Z])")] | to_entries
    | map("\(.value[0] // (.key + 1 | tostring)):\(.value[1])") | sort;
  .strings | to_entries[]
  | select(.value.localizations["zh-Hans"])
  | select((.key | args) != (.value.localizations["zh-Hans"].stringUnit.value | args))
  | .key' "$target")"
if [ -n "$mismatched" ]; then
  echo "Strings whose zh-Hans value has different placeholders:" >&2
  echo "$mismatched" >&2
  status=1
fi
exit "$status"
