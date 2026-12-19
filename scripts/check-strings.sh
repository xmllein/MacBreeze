#!/usr/bin/env bash
set -euo pipefail

# Checks the interface string tables in Core/DesignKit/Resources/*.lproj:
#   - every .strings and .stringsdict file parses (plutil -lint);
#   - every translation in Localizable.strings keeps the format specifiers of its key
#     (%lld, %@ …) in the same order, so formatting can't read the wrong argument.
#
# Usage: ./scripts/check-strings.sh   (macOS: needs plutil and python3)

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RES_DIR="$ROOT_DIR/Core/DesignKit/Resources"

status=0
for file in "$RES_DIR"/*.lproj/*.strings "$RES_DIR"/*.lproj/*.stringsdict; do
  plutil -lint "$file" >/dev/null || { echo "::error file=${file#"$ROOT_DIR"/}::does not parse"; status=1; }
done
[ "$status" -eq 0 ] || exit "$status"

for file in "$RES_DIR"/*.lproj/Localizable.strings; do
  plutil -convert json -o - "$file" | python3 -c '
import json, re, sys
spec = re.compile(r"%(?:\d+\$)?(?:lld|llu|ld|lu|d|u|@|\.?\d*f|lf)")
bad = [k for k, v in json.load(sys.stdin).items() if spec.findall(k) != spec.findall(v)]
for k in bad:
    print(f"::error file={sys.argv[1]}::format specifiers differ from the key: {k}")
sys.exit(1 if bad else 0)
' "${file#"$ROOT_DIR"/}" || status=1
done
exit "$status"
