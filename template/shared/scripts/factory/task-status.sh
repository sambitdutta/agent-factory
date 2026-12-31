#!/usr/bin/env bash
# task-status.sh - where each task stands, read from git. Agents never edit the task
# file to show progress; this script works it out instead.
#
#   scripts/factory/task-status.sh            every task: ID, state, title
#   scripts/factory/task-status.sh T1.2 T1.3  just these
#   scripts/factory/task-status.sh --next     the first task an agent may start now
#   scripts/factory/task-status.sh --entry T1.2   print the task's entry from the file
#   scripts/factory/task-status.sh --state T1.2   print only its state, e.g. "waiting T1.1"
#
# States:
#   done      a commit on the main branch has a subject starting "<ID>: "
#   blocked   branch task/<ID> has docs/factory/blocked/<ID>.md, waiting for you
#   taken     branch task/<ID> exists (local or on origin)
#   ready     none of the above, and every task it Needs is done
#   waiting   it Needs a task that isn't done (listed after the state)
#   manual    its Needs line names no task IDs, so a person has to judge it
#
# --next also skips a ready task that shares a file with a taken one, because two
# open tasks never share a file. Run "git fetch" first to see other machines' work.

set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh
. "$HERE/lib.sh"

ROOT=$(factory_root) || { echo "error: not in a git repository" >&2; exit 2; }
cd "$ROOT" || exit 2
TASK_FILE=$(charter_value TASK_FILE 2>/dev/null) || TASK_FILE=docs/tasks.md
TASK_ID=$(charter_value TASK_ID 2>/dev/null) || TASK_ID='T[0-9]+(\.[0-9]+)*'
[ -f "$TASK_FILE" ] || { echo "error: task file $TASK_FILE not found (charter TASK_FILE)" >&2; exit 2; }

MODE=list
IDS=()
case "${1:-}" in
  --next) MODE=next; shift ;;
  --entry) MODE=entry; shift ;;
  --state) MODE=state; shift ;;
  -h|--help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
IDS=("$@")

if [ "$MODE" = entry ]; then
  [ "${#IDS[@]}" -eq 1 ] || { echo "usage: $0 --entry <ID>" >&2; exit 2; }
  awk -v id="${IDS[0]}" '
    /^#{1,3} / { if (on) exit; if ($1 == "###" && $2 == id) on = 1 }
    on { print }' "$TASK_FILE"
  exit 0
fi

main_ref() {
  local d
  d=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null) && { echo "$d"; return; }
  for d in origin/main origin/master main master; do
    git rev-parse --verify --quiet "$d^{commit}" >/dev/null && { echo "$d"; return; }
  done
  echo HEAD
}
MAIN=$(main_ref)

TMP=$(mktemp -d "${TMPDIR:-/tmp}/task-status.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

# Tasks, in file order: id <TAB> title <TAB> needs <TAB> files
RE="^(${TASK_ID})$" awk '
  BEGIN { re = ENVIRON["RE"] }
  function flush() { if (id != "") printf "%s\t%s\t%s\t%s\n", id, title, needs, files }
  /^#{1,3} / {
    flush(); id = ""; title = ""; needs = ""; files = ""
    if ($1 == "###" && $2 ~ re) { id = $2; title = $0; sub(/^### +[^ ]+ */, "", title) }
    next
  }
  id != "" && /\*\*Needs:\*\*/ {
    n = $0; sub(/.*\*\*Needs:\*\* */, "", n); sub(/ ·.*/, "", n); needs = n
  }
  id != "" && /\*\*Files:\*\*/ {
    f = $0; sub(/.*\*\*Files:\*\* */, "", f); files = f
  }
  END { flush() }' "$TASK_FILE" > "$TMP/tasks"

# Done: subjects on the main branch that start with "<ID>: ".
git log "$MAIN" --format=%s 2>/dev/null | RE="^(${TASK_ID})$" awk '
  BEGIN { re = ENVIRON["RE"] }
  { p = index($0, ": "); if (p > 1) { id = substr($0, 1, p - 1); if (id ~ re) print id } }' \
  | sort -u > "$TMP/done"

# Task branches, local and remote.
git for-each-ref --format='%(refname)' refs/heads/task/ refs/remotes/origin/task/ 2>/dev/null \
  | sed -E 's#^refs/(heads|remotes/origin)/task/##' | sort -u > "$TMP/branches"

branch_of() {
  if git rev-parse --verify --quiet "refs/heads/task/$1" >/dev/null; then echo "task/$1"
  else echo "origin/task/$1"; fi
}
is_in() { grep -qxF -- "$1" "$2"; }
files_of() { printf '%s\n' "$1" | grep -oE '`[^`]+`' | tr -d '`'; }

state_of() { # ID NEEDS -> prints "state [detail]"
  local id=$1 needs=$2 dep missing="" deps
  if is_in "$id" "$TMP/done"; then echo "done"; return; fi
  if is_in "$id" "$TMP/branches"; then
    if git cat-file -e "$(branch_of "$id"):docs/factory/blocked/$id.md" 2>/dev/null; then echo blocked
    else echo taken; fi
    return
  fi
  deps=$(printf '%s\n' "$needs" | grep -oE "$TASK_ID" | sort -u)
  if [ -z "$deps" ]; then
    case "$(printf '%s' "$needs" | tr '[:upper:]' '[:lower:]')" in
      ''|none|none.|'-') echo ready ;;
      *) echo manual ;;
    esac
    return
  fi
  for dep in $deps; do is_in "$dep" "$TMP/done" || missing="$missing $dep"; done
  if [ -n "$missing" ]; then echo "waiting${missing}"; else echo ready; fi
}

if [ "$MODE" = state ]; then
  [ "${#IDS[@]}" -eq 1 ] || { echo "usage: $0 --state <ID>" >&2; exit 2; }
  while IFS=$'\t' read -r id _title needs _files; do
    [ "$id" = "${IDS[0]}" ] && { state_of "$id" "$needs"; exit 0; }
  done < "$TMP/tasks"
  echo "error: unknown task ${IDS[0]}" >&2
  exit 1
fi

if [ "$MODE" = next ]; then
  # Files held by taken tasks.
  : > "$TMP/held"
  while IFS=$'\t' read -r id _title needs files; do
    case "$(state_of "$id" "$needs")" in
      taken|blocked) files_of "$files" >> "$TMP/held" ;;
    esac
  done < "$TMP/tasks"
  while IFS=$'\t' read -r id _title needs files; do
    [ "$(state_of "$id" "$needs")" = ready ] || continue
    clash=0
    while IFS= read -r f; do
      [ -n "$f" ] && is_in "$f" "$TMP/held" && clash=1
    done < <(files_of "$files")
    [ "$clash" -eq 0 ] && { echo "$id"; exit 0; }
  done < "$TMP/tasks"
  exit 1
fi

found=0
while IFS=$'\t' read -r id title needs _files; do
  if [ "${#IDS[@]}" -gt 0 ]; then
    want=0
    for w in "${IDS[@]}"; do [ "$w" = "$id" ] && want=1; done
    [ "$want" -eq 1 ] || continue
  fi
  found=$((found + 1))
  printf '%-8s %-22s %s\n' "$id" "$(state_of "$id" "$needs")" "$title"
done < "$TMP/tasks"
[ "${#IDS[@]}" -eq 0 ] || [ "$found" -eq "${#IDS[@]}" ] || { echo "error: unknown task ID in: ${IDS[*]}" >&2; exit 1; }
