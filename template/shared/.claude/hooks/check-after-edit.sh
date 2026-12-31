#!/usr/bin/env bash
# check-after-edit.sh - PostToolUse hook for Edit and Write.
#
# Runs "scripts/check.sh fast" after a code file changes. If it isn't green, Claude sees
# the last lines (exit 2). The edit itself has already happened; this is feedback.
#
# Skipped for docs (*.md, *.txt, *.rst, *.adoc), for files outside the project, before
# .factory/checks.conf exists, and when FACTORY_EDIT_CHECK=off.

set -uo pipefail
# shellcheck source=lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/factory/lib.sh"

[ "${FACTORY_EDIT_CHECK:-on}" = off ] && exit 0
INPUT=$(cat)
FILE=$(json_field "$INPUT" .tool_input.file_path) || exit 0
[ -n "$FILE" ] || exit 0
case "$FILE" in *.md|*.txt|*.rst|*.adoc) exit 0 ;; esac

dir=$(dirname "$FILE")
while [ ! -d "$dir" ]; do dir=$(dirname "$dir"); done
ROOT=$(factory_root "$dir") || exit 0
[ -x "$ROOT/scripts/check.sh" ] && [ -f "$ROOT/.factory/checks.conf" ] || exit 0

out=$(cd "$ROOT" && scripts/check.sh fast 2>&1)
[ $? -eq 0 ] && exit 0
{
  echo "Fast checks are not green after this edit:"
  printf '%s\n' "$out" | tail -n 30
} >&2
exit 2
