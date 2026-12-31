#!/usr/bin/env bash
# run.sh - run every tests/test-*.sh, or the ones named. Exit 1 if any test fails.

set -uo pipefail
cd "$(dirname "$0")" || exit 2

files=("$@")
[ "${#files[@]}" -gt 0 ] || files=(test-*.sh)

failed=0
for f in "${files[@]}"; do
  echo "== $f"
  bash "$f" || failed=$((failed + 1))
done
echo
if [ "$failed" -eq 0 ]; then echo "all test files passed"; else echo "$failed test file(s) failed"; fi
[ "$failed" -eq 0 ]
