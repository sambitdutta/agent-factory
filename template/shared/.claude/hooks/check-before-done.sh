#!/usr/bin/env bash
# check-before-done.sh - Stop and SubagentStop hook. Refuses "done" from a developer
# until "scripts/check.sh full" is green.
#
#   check-before-done.sh [role]
#
# The role comes from the argument, the subagent's name (agent_type) or FACTORY_ROLE.
# Only the developer is held back: the tester's job is tests that fail, and your own
# sessions are judged by you and by CI.
#
# A green result is cached for the exact state of the work tree, so stopping twice
# doesn't run the checks twice. After 3 refusals in one session it lets the agent stop,
# so the loop script can count the attempt instead of the agent spinning.

set -uo pipefail
# shellcheck source=lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/factory/lib.sh"

INPUT=$(cat)
ROLE=${1:-}
[ -n "$ROLE" ] || ROLE=$(json_field "$INPUT" .agent_type)
[ -n "$ROLE" ] || ROLE=${FACTORY_ROLE:-}
[ "$ROLE" = developer ] || exit 0

CWD=$(json_field "$INPUT" .cwd); CWD=${CWD:-$PWD}
ROOT=$(factory_root "$CWD") || exit 0
if [ ! -x "$ROOT/scripts/check.sh" ]; then
  echo "Not done: scripts/check.sh is missing, so nothing proves the work." >&2
  exit 2
fi

STATE="$(git -C "$ROOT" rev-parse --absolute-git-dir)/factory"
mkdir -p "$STATE"
SESSION=$(json_field "$INPUT" .session_id); SESSION=${SESSION:-none}

hash_stdin() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | awk '{print $1}'; }
key=$(
  cd "$ROOT" || exit 1
  git rev-parse HEAD 2>/dev/null
  git status --porcelain=v1 -uall
  git diff HEAD 2>/dev/null
  git ls-files -o --exclude-standard -z | xargs -0 cat 2>/dev/null
  cat .factory/checks.conf 2>/dev/null
) ; key=$(printf '%s' "$key" | hash_stdin)

if [ "$(cat "$STATE/green" 2>/dev/null)" = "$key" ]; then exit 0; fi

out=$(cd "$ROOT" && scripts/check.sh full 2>&1)
if [ $? -eq 0 ]; then
  echo "$key" > "$STATE/green"
  rm -f "$STATE/refusals-$SESSION"
  exit 0
fi

n=$(cat "$STATE/refusals-$SESSION" 2>/dev/null || echo 0)
n=$((n + 1))
if [ "$n" -gt 3 ]; then
  rm -f "$STATE/refusals-$SESSION"
  echo "scripts/check.sh full is still not green after 3 refusals; letting this session stop." >&2
  exit 0
fi
echo "$n" > "$STATE/refusals-$SESSION"
{
  echo "Not done yet: scripts/check.sh full is not green (refusal $n of 3)."
  echo "Fix what fails below, then finish. If you can't, say exactly what blocks you."
  echo
  printf '%s\n' "$out" | tail -n 40
} >&2
exit 2
