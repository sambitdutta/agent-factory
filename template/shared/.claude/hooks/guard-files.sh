#!/usr/bin/env bash
# guard-files.sh - PreToolUse hook for Edit, Write and NotebookEdit.
#
#   factory rule files    agents: blocked. You: asked first.
#   reviewer              may not edit anything
#   architect             may edit only docs/ and the task file
#   developer             may not edit test files (the charter's TEST_FILES)
#
# The role comes from the subagent's name (agent_type) or from FACTORY_ROLE, which the
# loop script sets. No role means your own interactive session.

set -uo pipefail
# shellcheck source=lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/factory/lib.sh"

INPUT=$(cat)
if ! FILE=$(json_field "$INPUT" .tool_input.file_path); then
  echo "BLOCKED: the factory's file guard needs jq or python3, and neither is installed." >&2
  exit 2
fi
[ -n "$FILE" ] || FILE=$(json_field "$INPUT" .tool_input.notebook_path)
[ -n "$FILE" ] || exit 0
ROLE=$(json_field "$INPUT" .agent_type); ROLE=${ROLE:-${FACTORY_ROLE:-}}

# Find the repository that holds the file; files outside any repository aren't ours.
dir=$(dirname "$FILE")
while [ ! -d "$dir" ]; do dir=$(dirname "$dir"); done
ROOT=$(factory_root "$dir") || exit 0
real_dir=$(cd "$dir" && pwd -P)
real_file=$real_dir${FILE#"$dir"}
real_root=$(cd "$ROOT" && pwd -P)
case "$real_file" in "$real_root"/*) ;; *) exit 0 ;; esac
REL=${real_file#"$real_root"/}
CHARTER="$ROOT/$FACTORY_CHARTER"

block() {
  {
    echo "BLOCKED by the factory guard: $1"
    echo "If the task can't be done without this edit, stop and say why."
  } >&2
  exit 2
}

[ "$ROLE" = reviewer ] && block "the reviewer reads and runs checks; it never edits ($REL)"

if is_rule_file "$REL"; then
  [ -n "$ROLE" ] && block "agents don't edit the factory's rule files ($REL)"
  reason="factory guard: $REL is one of the factory's rule files. Agents may not edit it; approve only if you meant it."
  if command -v jq >/dev/null 2>&1; then
    jq -cn --arg r "$reason" \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
  else
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$reason"
  fi
  exit 0
fi

if [ "$ROLE" = architect ]; then
  task_file=$(charter_value TASK_FILE "$CHARTER" 2>/dev/null) || task_file=""
  path_matches "$REL" "docs/*" "${task_file:-docs/tasks.md}" || block "the architect writes tasks and docs, not code ($REL)"
fi

if [ "$ROLE" = developer ] && is_test_file "$REL" "$CHARTER"; then
  block "developers don't change tests ($REL). If a test looks wrong, stop and explain why"
fi

exit 0
