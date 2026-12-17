#!/usr/bin/env bash
set -euo pipefail

# Syncs Sources/OpenUsage/Localizable.xcstrings with the strings the app's code asks to localize.
# The compiler lists them while building; xcstringstool adds new keys and marks gone ones stale.
#
# Usage: script/sync_strings.sh [--check] [--stringsdata DIR]
#   --check            change nothing; fail when a sync would change the catalog, a key lacks Chinese,
#                      a key is stale, a key was added by hand instead of found in the code, or a
#                      translation's placeholders differ from its key's.
#   --stringsdata DIR  read the strings a build already emitted into DIR (swift build -Xswiftc
#                      -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc DIR)
#                      instead of building again.
# A key marked "Don't Translate" (shouldTranslate false) needs no Chinese.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
CATALOG="$ROOT_DIR/Sources/OpenUsage/Localizable.xcstrings"
SCRATCH="$ROOT_DIR/.build/strings"
STRINGSDATA=""
CHECK=0

while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK=1 ;;
    --stringsdata) STRINGSDATA="$2"; shift ;;
    *) echo "usage: script/sync_strings.sh [--check] [--stringsdata DIR]" >&2; exit 2 ;;
  esac
  shift
done

# The compiler names each file's strings after the file, so of two app files with one name, one's strings are lost.
duplicates="$(find "$ROOT_DIR/Sources/OpenUsage" "$ROOT_DIR/Sources/OpenUsageApp" -name '*.swift' -exec basename {} \; | sort | uniq -d)"
if [ -n "$duplicates" ]; then
  echo "Swift files that share a name, so the string check would miss one; rename one of each:" >&2
  echo "$duplicates" >&2
  exit 1
fi

mkdir -p "$SCRATCH"
if [ -z "$STRINGSDATA" ]; then
  STRINGSDATA="$SCRATCH/stringsdata"
  mkdir -p "$STRINGSDATA"
  swift build --product OpenUsage --scratch-path "$SCRATCH" \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$STRINGSDATA"
fi

# The compiler rewrites a file's strings only when it recompiles that file, so the folder keeps them
# between runs. Use the app's own files that still exist; dependencies and tests emit strings too.
sources=()
for file in "$STRINGSDATA"/*.stringsdata; do
  source="$(jq -r .source "$file")"
  case "$source" in
    "$ROOT_DIR"/Sources/OpenUsage/* | "$ROOT_DIR"/Sources/OpenUsageApp/*) [ -f "$source" ] && sources+=("$file") ;;
  esac
done
[ ${#sources[@]} -gt 0 ] || { echo "no strings found in $STRINGSDATA" >&2; exit 1; }

target="$CATALOG"
if [ "$CHECK" = 1 ]; then
  target="$SCRATCH/Localizable.xcstrings"
  cp "$CATALOG" "$target"
fi
xcrun xcstringstool sync "$target" --stringsdata "${sources[@]}"

# xcstringstool sorts keys differently across Xcode versions (Xcode 27.3 reorders some keys). Keep the
# catalog in plain code-point order so CI and local checkouts produce the same file.
python3 -I - "$target" <<'PY'
import json, sys
path = sys.argv[1]
with open(path, encoding="utf-8") as file:
    catalog = json.load(file)
with open(path, "w", encoding="utf-8") as file:
    json.dump(catalog, file, indent=2, separators=(",", " : "), ensure_ascii=False, sort_keys=True)
    file.write("\n")
PY

[ "$CHECK" = 1 ] || exit 0
status=0
if ! diff -q "$CATALOG" "$target" >/dev/null; then
  echo "Localizable.xcstrings is out of date with the code; run script/sync_strings.sh" >&2
  diff "$CATALOG" "$target" | head -40 >&2
  status=1
fi
manual="$(jq -r '.strings | to_entries[] | select(.value.extractionState == "manual") | .key' "$target")"
if [ -n "$manual" ]; then
  echo "Strings added by hand; declare them in code as LocalizedStringResource instead:" >&2
  echo "$manual" >&2
  status=1
fi
untranslated="$(jq -r '.strings | to_entries[]
  | select(.value.extractionState == "stale"
      or (.value.shouldTranslate != false and .value.localizations["zh-Hans"].stringUnit.state != "translated"))
  | .key' "$target")"
if [ -n "$untranslated" ]; then
  echo "Strings that are stale or lack a translated zh-Hans value:" >&2
  echo "$untranslated" >&2
  status=1
fi
# An escaped percent sign (%%) is text, not a placeholder.
mismatched="$(jq -r 'def args: [gsub("%%"; "") | scan("%(?:([0-9]+)\\$)?((?:ll|hh|[lhqztj])?[@a-zA-Z])")] | to_entries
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
