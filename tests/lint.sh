#!/usr/bin/env bash
# lint.sh syntax|shellcheck - lint every shell script in the repository.
# Exit 127 when shellcheck isn't installed, so check.sh reports it as missing.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

files=()
while IFS= read -r f; do files+=("$f"); done < <(
  { git ls-files -co --exclude-standard '*.sh'; } | LC_ALL=C sort -u
)
[ "${#files[@]}" -gt 0 ] || { echo "no shell scripts found"; exit 1; }

case "${1:-}" in
  syntax)
    rc=0
    for f in "${files[@]}"; do bash -n "$f" || rc=1; done
    exit "$rc"
    ;;
  shellcheck)
    command -v shellcheck >/dev/null 2>&1 || { echo "shellcheck is not installed" >&2; exit 127; }
    shellcheck -x -P template/shared/scripts/factory -P tests -S warning "${files[@]}"
    ;;
  *)
    echo "usage: $0 syntax|shellcheck" >&2
    exit 2
    ;;
esac
