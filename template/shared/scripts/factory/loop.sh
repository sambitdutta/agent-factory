#!/usr/bin/env bash
# loop.sh - run one task through tester, developer and reviewer, with hard limits.
#
#   scripts/factory/loop.sh [--local] [--dry-run] <task-id | next>
#
#   --local     local worktree only: no claim push, no PR, no PR-queue brake
#   --dry-run   show the task, limits and paths, then stop
#
# Every step is a fresh Claude session (a Ralph loop). The tester writes failing tests.
# The developer then gets up to MAX_ATTEMPTS fresh sessions to make
# "scripts/check.sh full" green, each starting from the code plus a short note on why
# the last attempt failed. The reviewer judges the result; a rejection sends its
# must-fix list back to the developer and costs an attempt. The charter sets the limits:
#
#   MAX_ATTEMPTS         developer sessions per task                       (default 8)
#   MAX_SAME_FAILURE     stop when the checks fail the same way this often (default 3)
#   BUDGET_USD_PER_TASK  model spend for the whole task, all roles         (default 10)
#   MAX_PRS_WAITING      don't start while more task PRs than this are open (default 3)
#
# The task is claimed by pushing branch task/<ID>; only the first push succeeds. Agents
# never push: this script pushes and opens the PR, as the builder GitHub App when
# scripts/factory/as-app.sh and ~/.config/agent-apps/builder.env exist, otherwise as you.
#
# If it can't finish, it commits docs/factory/blocked/<ID>.md on the task branch and
# opens a draft PR, so the task stays taken until you decide.
#
# Needs: claude, git, jq; gh unless --local. Worktrees go in ../<repo>-tasks/<ID>
# (FACTORY_WORKTREES changes that). FACTORY_MODEL_<ROLE> overrides a role's model.
#
# Exit: 0 PR opened (or --local finished), 1 can't start, 3 blocked, 4 too many PRs
# waiting, 5 another run claimed the task first.

set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh
. "$HERE/lib.sh"

LOCAL=0 DRY=0 TASK=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --local) LOCAL=1 ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "error: unknown option $1" >&2; exit 1 ;;
    *) TASK=$1 ;;
  esac
  shift
done
die() { echo "error: $*" >&2; exit 1; }
[ -n "$TASK" ] || die "name a task ID, or 'next'"

ROOT=$(factory_root) || die "not in a git repository"
cd "$ROOT" || exit 1
for tool in claude git jq; do command -v "$tool" >/dev/null 2>&1 || die "$tool is not installed"; done
[ "$LOCAL" -eq 1 ] || command -v gh >/dev/null 2>&1 || die "gh is not installed (or use --local)"
[ -x scripts/check.sh ] && [ -x "$HERE/task-status.sh" ] || die "the factory isn't installed here"

# --- the charter's limits -------------------------------------------------------------
status=$(charter_value CHARTER_STATUS 2>/dev/null) || status=missing
[ "$status" = ready ] || die "the charter says CHARTER_STATUS: $status. Fill it in and set it to ready first."
MAX_ATTEMPTS=$(charter_number MAX_ATTEMPTS 8)
MAX_SAME=$(charter_number MAX_SAME_FAILURE 3)
MAX_PRS=$(charter_number MAX_PRS_WAITING 3)
BUDGET=$(charter_value BUDGET_USD_PER_TASK 2>/dev/null) || BUDGET=10
[[ $BUDGET =~ ^[0-9]+(\.[0-9]+)?$ ]] || BUDGET=10
MODE=$(charter_value AGENT_PERMISSION_MODE 2>/dev/null) || MODE=auto
TASK_FILE=$(charter_value TASK_FILE 2>/dev/null) || TASK_FILE=docs/tasks.md

# --- identity: the builder app if it exists, else you ----------------------------------
APPS=${AGENT_APPS_DIR:-$HOME/.config/agent-apps}
WARNED=0
as_builder() {
  if [ -x "$HERE/as-app.sh" ] && [ -f "$APPS/builder.env" ]; then
    "$HERE/as-app.sh" builder "$@"
  else
    [ "$WARNED" -eq 1 ] || echo "note: no builder app set up, so pushes and PRs are made as you" >&2
    WARNED=1
    "$@"
  fi
}
if [ -f "$APPS/builder.env" ]; then
  # Optional GIT_NAME and GIT_EMAIL in builder.env give agent commits the app's name.
  read_bot() {
    # shellcheck disable=SC1091
    . "$APPS/builder.env"
    printf '%s\t%s' "${GIT_NAME:-}" "${GIT_EMAIL:-}"
  }
  bot=$(read_bot)
  if [ -n "${bot%%$'\t'*}" ] && [ -n "${bot#*$'\t'}" ]; then
    export GIT_AUTHOR_NAME="${bot%%$'\t'*}" GIT_COMMITTER_NAME="${bot%%$'\t'*}"
    export GIT_AUTHOR_EMAIL="${bot#*$'\t'}" GIT_COMMITTER_EMAIL="${bot#*$'\t'}"
  fi
fi

# --- the brake, and the task ----------------------------------------------------------
if [ "$LOCAL" -eq 0 ]; then
  git fetch -q origin || die "git fetch failed"
  waiting=$(as_builder gh pr list --state open --limit 200 --json headRefName \
    --jq '[.[] | select(.headRefName | startswith("task/"))] | length') || die "gh pr list failed"
  if [ "${waiting:-0}" -gt "$MAX_PRS" ]; then
    echo "STOP: $waiting task PRs are waiting for you (limit $MAX_PRS). Review some first."
    exit 4
  fi
fi

if [ "$TASK" = next ]; then
  TASK=$("$HERE/task-status.sh" --next) || { echo "No task is ready to start."; exit 1; }
fi
state=$("$HERE/task-status.sh" --state "$TASK") || die "unknown task $TASK"
[ "$state" = ready ] || die "$TASK is $state, not ready"
ENTRY=$("$HERE/task-status.sh" --entry "$TASK")
TITLE=$(printf '%s\n' "$ENTRY" | head -n 1 | sed -E 's/^### +[^ ]+ +//')

BASE_REF=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null) || BASE_REF=""
if [ -z "$BASE_REF" ]; then
  for b in origin/main origin/master main master; do
    git rev-parse --verify --quiet "$b^{commit}" >/dev/null && { BASE_REF=$b; break; }
  done
fi
[ -n "$BASE_REF" ] || die "can't find the main branch"
DEFAULT_BRANCH=${BASE_REF#origin/}

RUN=$(date -u +%Y%m%dT%H%M%SZ)-$$
WT_ROOT=${FACTORY_WORKTREES:-$(dirname "$ROOT")/$(basename "$ROOT")-tasks}
WT="$WT_ROOT/$TASK"
LOGS="$WT_ROOT/.logs/$TASK/$RUN"

echo "task:    $TASK  $TITLE"
echo "limits:  $MAX_ATTEMPTS attempts, $MAX_SAME same failures, \$$BUDGET, permission mode $MODE"
echo "base:    $BASE_REF   worktree: $WT"
echo "logs:    $LOGS"
[ "$DRY" -eq 1 ] && exit 0

# --- claim ------------------------------------------------------------------------------
mkdir -p "$LOGS"
git worktree add -q -b "task/$TASK" "$WT" "$BASE_REF" || die "couldn't create the worktree"
BASE=$(git -C "$WT" rev-parse HEAD)
git -C "$WT" commit -q --allow-empty -m "$TASK: claim" -m "Run: $RUN" -m "Agent-Role: loop"
if [ "$LOCAL" -eq 0 ] && ! as_builder git -C "$WT" push -q origin "task/$TASK" 2>"$LOGS/claim.err"; then
  git worktree remove --force "$WT"; git branch -q -D "task/$TASK"
  echo "Another run claimed $TASK first."
  exit 5
fi

# --- helpers ------------------------------------------------------------------------------
SPENT=0 RESULT="" attempt=0 note=""

run_agent() { # ROLE PROMPT [N] -> sets RESULT; returns the session's exit code
  local role=$1 prompt=$2 n=${3:-} out rc cost remaining model upper
  out="$LOGS/$role${n:+-$n}.json"
  remaining=$(awk -v b="$BUDGET" -v s="$SPENT" 'BEGIN { r = b - s; printf "%.2f", (r > 0 ? r : 0) }')
  upper=$(printf '%s' "$role" | tr '[:lower:]' '[:upper:]')
  model=$(printenv "FACTORY_MODEL_$upper" 2>/dev/null || true)
  (
    cd "$WT" || exit 1
    export FACTORY_ROLE=$role FACTORY_TASK=$TASK
    if [ -n "$model" ]; then
      claude -p --agent "$role" --model "$model" --permission-mode "$MODE" --max-budget-usd "$remaining" \
        --no-session-persistence --output-format json "$prompt"
    else
      claude -p --agent "$role" --permission-mode "$MODE" --max-budget-usd "$remaining" \
        --no-session-persistence --output-format json "$prompt"
    fi
  ) > "$out" 2> "$out.err"
  rc=$?
  cost=$(jq -r '.total_cost_usd // 0' "$out" 2>/dev/null) || cost=0
  [[ $cost =~ ^[0-9]+(\.[0-9]+)?([eE]-?[0-9]+)?$ ]] || cost=0
  SPENT=$(awk -v a="$SPENT" -v b="$cost" 'BEGIN { printf "%.4f", a + b }')
  RESULT=$(jq -r '.result // ""' "$out" 2>/dev/null) || RESULT=""
  printf '  %-10s exit %s, $%.2f (task total $%.2f of $%s)\n' "$role${n:+ #$n}" "$rc" "$cost" "$SPENT" "$BUDGET"
  return "$rc"
}
over_budget() { awk -v b="$BUDGET" -v s="$SPENT" 'BEGIN { exit !(s >= b) }'; }

commit_step() { # ROLE MESSAGE -> false if there was nothing to commit
  git -C "$WT" add -A
  git -C "$WT" diff --cached --quiet && return 1
  git -C "$WT" commit -q -m "$TASK: $2" -m "Agent-Role: $1"
}

run_checks() { # -> sets CHECK_OUT, CHECK_LINE; returns check.sh's exit code
  local rc
  CHECK_OUT=$(cd "$WT" && scripts/check.sh full 2>&1); rc=$?
  CHECK_LINE=$(printf '%s\n' "$CHECK_OUT" | grep -E '^CHECK:' | tail -n 1)
  return "$rc"
}

# The same failure, ignoring timings, addresses and temp paths.
failure_signature() {
  printf '%s\n' "$CHECK_OUT" | grep -vE 'full log:|^checks: ' \
    | sed -E 's/[0-9]+(\.[0-9]+)?(ms|s)([^A-Za-z]|$)/\3/g; s/0x[0-9a-fA-F]+//g; s#(/private)?/(tmp|var/folders)/[^ ]*##g' \
    | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | awk '{print $1}'
}

pr_body() { # KIND -> stdout
  echo "Task **$TASK**: $TITLE"
  echo
  [ "$1" = blocked ] && { echo "**Blocked:** $BLOCK_REASON. Details in \`docs/factory/blocked/$TASK.md\`."; echo; }
  echo "## What changed"
  echo
  echo '```'
  git -C "$WT" diff --stat "$BASE" HEAD
  echo '```'
  echo
  echo "## Proof"
  echo
  echo "- \`scripts/check.sh full\` after the last attempt: \`${CHECK_LINE:-not run}\`"
  echo "- Attempts: $attempt of $MAX_ATTEMPTS. Spend: \$$(printf '%.2f' "$SPENT") of \$$BUDGET."
  if [ -n "${VERDICT_BLOCK:-}" ]; then
    echo "- Reviewer's verdict:"
    echo
    echo '```'
    printf '%s\n' "$VERDICT_BLOCK"
    echo '```'
  fi
  echo
  echo "<details><summary>Task entry</summary>"
  echo
  printf '%s\n' "$ENTRY"
  echo
  echo "</details>"
  echo
  echo "Opened by scripts/factory/loop.sh, run $RUN."
}

BLOCK_REASON=""
block() { # REASON
  BLOCK_REASON=$1
  mkdir -p "$WT/docs/factory/blocked"
  {
    echo "# $TASK is blocked: $BLOCK_REASON"
    echo
    echo "- Run: $RUN"
    echo "- Attempts: $attempt of $MAX_ATTEMPTS. Spend: \$$(printf '%.2f' "$SPENT") of \$$BUDGET."
    echo "- Checks: \`${CHECK_LINE:-not run}\`"
    echo "- Logs: \`$LOGS\` on the machine that ran the loop."
    echo
    echo "## Last note"
    echo
    echo '```'
    printf '%s\n' "${note:-none}" | tail -n 60
    echo '```'
    echo
    echo "## What you decide"
    echo
    echo "Fix the task or the tests, then delete this branch (and its worktree) so the task"
    echo "is ready again, or finish the work on this branch yourself."
  } > "$WT/docs/factory/blocked/$TASK.md"
  git -C "$WT" add -A
  git -C "$WT" commit -q -m "$TASK: blocked" -m "$BLOCK_REASON" -m "Agent-Role: loop"
  echo "BLOCKED: $BLOCK_REASON"
  if [ "$LOCAL" -eq 0 ]; then
    as_builder git -C "$WT" push -q origin "task/$TASK" &&
      pr_body blocked | as_builder gh pr create --draft --base "$DEFAULT_BRANCH" --head "task/$TASK" \
        --title "$TASK: blocked: $BLOCK_REASON" --body-file -
  fi
  exit 3
}

PROMPT_HEAD="Task $TASK on branch task/$TASK. It started from commit $BASE.
You run inside scripts/factory/loop.sh: leave your changes uncommitted, the loop
commits them. Don't push and don't open a PR.

The task's entry from $TASK_FILE:

$ENTRY"

# --- tester ---------------------------------------------------------------------------
echo "tester:"
run_agent tester "$PROMPT_HEAD

Write the failing tests for this task." || note="The tester's session ended with an error."
commit_step tester "failing tests" || block "the tester wrote nothing"
TESTS_COMMIT=$(git -C "$WT" rev-parse HEAD)
new_tests=$(git -C "$WT" diff --name-only "$BASE" HEAD | while IFS= read -r f; do
  is_test_file "$f" "$WT/$FACTORY_CHARTER" && echo "$f"; done)
[ -n "$new_tests" ] || block "the tester changed no test files"
TEST_LIST=$(printf '%s\n' "$new_tests" | tr '\n' ' ')
run_checks; rc=$?
note=$(printf '%s\n' "$CHECK_OUT" | tail -n 40)
[ "$rc" -eq 0 ] && block "the new tests already pass, so they don't prove anything"
[ "$rc" -eq 2 ] && block "the checks are misconfigured: $CHECK_LINE"
note="The tester's tests fail as expected. Output of scripts/check.sh full:
$note"

# --- developer, then reviewer --------------------------------------------------------
same=0 last_sig="" VERDICT_BLOCK=""
while :; do
  attempt=$((attempt + 1))
  [ "$attempt" -le "$MAX_ATTEMPTS" ] || { attempt=$MAX_ATTEMPTS; block "used all $MAX_ATTEMPTS attempts"; }
  over_budget && block "spent the task's budget"
  echo "developer, attempt $attempt:"
  run_agent developer "$PROMPT_HEAD

Attempt $attempt of $MAX_ATTEMPTS. Make the failing tests pass without changing them.
The tests: $TEST_LIST

Why the work isn't finished yet:
$note" "$attempt" || true

  touched=$( { git -C "$WT" diff --name-only "$TESTS_COMMIT"; git -C "$WT" ls-files -o --exclude-standard; } \
    | while IFS= read -r f; do is_test_file "$f" "$WT/$FACTORY_CHARTER" && echo "$f"; done | sort -u)
  [ -z "$touched" ] || block "the developer changed tests: $(printf '%s\n' "$touched" | tr '\n' ' ')"
  commit_step developer "attempt $attempt" || true

  run_checks; rc=$?
  [ "$rc" -eq 2 ] && block "the checks are misconfigured: $CHECK_LINE"
  if [ "$rc" -ne 0 ]; then
    sig=$(failure_signature)
    if [ "$sig" = "$last_sig" ]; then same=$((same + 1)); else same=1; last_sig=$sig; fi
    note="scripts/check.sh full after attempt $attempt is RED:
$(printf '%s\n' "$CHECK_OUT" | tail -n 40)"
    [ "$same" -ge "$MAX_SAME" ] && block "the checks failed the same way $same times in a row"
    continue
  fi

  over_budget && block "spent the task's budget before the review"
  echo "reviewer:"
  run_agent reviewer "Task $TASK on branch task/$TASK. Base commit: $BASE.
The tester's tests: $TEST_LIST

The task's entry from $TASK_FILE:

$ENTRY

Review the change and return your verdict block." "$attempt" || true
  VERDICT_BLOCK=$(printf '%s\n' "$RESULT" | awk '/^verdict:/ { on = 1 } on { print }' | head -n 40)
  verdict=$(printf '%s\n' "$VERDICT_BLOCK" | awk '/^verdict:/ { print $2; exit }')
  git -C "$WT" checkout -q -- . 2>/dev/null; git -C "$WT" clean -qfd 2>/dev/null
  [ "$verdict" = approve ] && break
  last_sig="" same=0
  note="The reviewer rejected attempt $attempt. Fix what it lists:
${VERDICT_BLOCK:-the reviewer returned no verdict block}"
done

# --- finish -------------------------------------------------------------------------
echo "approved after $attempt attempt(s), \$$(printf '%.2f' "$SPENT")"
if [ "$LOCAL" -eq 1 ]; then
  echo "DONE (local): branch task/$TASK in $WT"
  exit 0
fi
as_builder git -C "$WT" push -q origin "task/$TASK" || die "push failed; the work is on task/$TASK in $WT"
pr_body "done" | as_builder gh pr create --base "$DEFAULT_BRANCH" --head "task/$TASK" \
  --title "$TASK: $TITLE" --body-file - || die "gh pr create failed; the branch is pushed"
exit 0
