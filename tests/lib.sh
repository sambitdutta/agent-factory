# lib.sh - tiny test helpers. Source it from a tests/test-*.sh file.
# shellcheck shell=bash

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/af-tests.XXXXXX")
trap 'rm -rf "$TMPROOT"' EXIT
T_COUNT=0 T_FAILS=0

it() { T_COUNT=$((T_COUNT + 1)); echo "  - $1"; }
fail() { T_FAILS=$((T_FAILS + 1)); echo "      FAIL: $*"; }
assert_eq() { [ "$1" = "$2" ] || fail "$3: expected [$2], got [$1]"; }
assert_contains() {
  case "$1" in *"$2"*) ;; *) fail "$3: expected [$2] in: $(printf '%s' "$1" | head -c 600)" ;; esac
}
assert_not_contains() {
  case "$1" in *"$2"*) fail "$3: did not expect [$2] in: $(printf '%s' "$1" | head -c 600)" ;; esac
}
assert_file() { [ -e "$1" ] || fail "$2: missing file $1"; }
assert_no_file() { [ ! -e "$1" ] || fail "$2: file should not exist: $1"; }
finish_tests() { echo "  $T_COUNT tests, $T_FAILS failed"; [ "$T_FAILS" -eq 0 ]; }

# new_repo - an empty git repository with one commit; prints its path.
new_repo() {
  local d
  d=$(mktemp -d "$TMPROOT/repo.XXXXXX")
  git -C "$d" init -q -b main
  git -C "$d" config user.email test@example.invalid
  git -C "$d" config user.name test
  git -C "$d" config commit.gpgsign false
  git -C "$d" commit -q --allow-empty -m init
  echo "$d"
}

# new_project - a repository with the template (as it is on disk) installed and committed.
new_project() {
  local d
  d=$(new_repo)
  "$REPO/install.sh" --version WORKTREE --owner tester "$d" >/dev/null || { echo "install failed" >&2; return 1; }
  git -C "$d" add -A
  git -C "$d" commit -q -m install
  echo "$d"
}

# set_checks DIR LINES... - write .factory/checks.conf.
set_checks() {
  local d=$1; shift
  mkdir -p "$d/.factory"
  printf '%s\n' "$@" > "$d/.factory/checks.conf"
}

# hook_input KEY=VALUE... - build a hook's JSON input. Keys: command, file, cwd, agent, session.
hook_input() {
  local command="" file="" cwd="" agent="" session="s1" kv
  for kv in "$@"; do
    case "$kv" in
      command=*) command=${kv#command=} ;;
      file=*) file=${kv#file=} ;;
      cwd=*) cwd=${kv#cwd=} ;;
      agent=*) agent=${kv#agent=} ;;
      session=*) session=${kv#session=} ;;
    esac
  done
  jq -cn --arg c "$command" --arg f "$file" --arg w "$cwd" --arg a "$agent" --arg s "$session" '
    {session_id: $s, cwd: $w, hook_event_name: "PreToolUse", tool_input: {}}
    | if $c != "" then .tool_name = "Bash" | .tool_input.command = $c else . end
    | if $f != "" then .tool_name = "Edit" | .tool_input.file_path = $f else . end
    | if $a != "" then .agent_type = $a else . end'
}
