#!/usr/bin/env bash
# Tests for scripts/factory/task-status.sh (guide step 6: git shows where each task
# stands, agents never edit the task file) and scripts/factory/prove-test.sh.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

P=$(new_project)
cat > "$P/docs/tasks.md" <<'EOF'
# Tasks

## Phase 1

### T1.1 First

- **Covers:** R1 · **Read:** §1 · **Needs:** none
- **Files:** `a.go`, `a_test.go`

### T1.2 Second

- **Covers:** R2 · **Needs:** T1.1
- **Files:** `b.go`

### T1.3 Third, shares a file with T1.4

- **Needs:** none
- **Files:** `shared.go`

### T1.4 Fourth

- **Needs:** none
- **Files:** `shared.go`, `d.go`

### T1.5 Needs a person

- **Needs:** access to the production cluster
- **Files:** `e.go`
EOF
git -C "$P" add -A && git -C "$P" commit -q -m "tasks"
status() { (cd "$P" && scripts/factory/task-status.sh "$@" 2>&1); }
state() { status "$1" | awk '{print $2}'; }

it "states before any work"
assert_eq "$(state T1.1)" ready "no needs"
assert_eq "$(status T1.2 | awk '{print $2, $3}')" "waiting T1.1" "waits for its need"
assert_eq "$(state T1.5)" manual "prose needs a person"
assert_eq "$(status --next)" T1.1 "next is the first ready task"

it "a commit on main whose subject starts with the ID marks it done"
git -C "$P" commit -q --allow-empty -m "T1.1: first (#3)"
assert_eq "$(state T1.1)" "done" "done"
assert_eq "$(state T1.2)" ready "its dependant is ready"

it "a mention in a commit body or another subject doesn't count"
git -C "$P" commit -q --allow-empty -m "docs: mention T1.3" -m "T1.3: not a subject"
assert_eq "$(state T1.3)" ready "still ready"

it "a branch marks a task taken; a blocked note marks it blocked"
git -C "$P" branch task/T1.3
assert_eq "$(state T1.3)" taken "taken"
git -C "$P" switch -q task/T1.3
mkdir -p "$P/docs/factory/blocked" && echo "stuck" > "$P/docs/factory/blocked/T1.3.md"
git -C "$P" add -A && git -C "$P" commit -q -m "T1.3: blocked"
git -C "$P" switch -q main
assert_eq "$(state T1.3)" blocked "blocked"

it "--next skips a ready task that shares a file with a taken one"
assert_eq "$(status --next)" T1.2 "T1.2 is next, not T1.4"
git -C "$P" commit -q --allow-empty -m "T1.2: second"
out=$(status --next); rc=$?
assert_eq "$rc" 1 "nothing left that is safe to start"

it "--entry prints the task's entry and nothing after it"
out=$(status --entry T1.2)
assert_contains "$out" "### T1.2 Second" "heading"
assert_contains "$out" '`b.go`' "body"
assert_not_contains "$out" "T1.3" "stops at the next task"

it "an unknown ID is an error"
out=$(status T7.7); rc=$?
assert_eq "$rc" 1 "exit code"

# --- prove-test.sh ------------------------------------------------------------------
it "prove-test: PROVEN when the test fails without the fix"
Q=$(new_project)
mkdir -p "$Q/src" "$Q/tests"
echo 'two() { echo 1; }' > "$Q/src/two.sh"
git -C "$Q" add -A && git -C "$Q" commit -q -m base
base=$(git -C "$Q" rev-parse HEAD)
echo 'two() { echo 2; }' > "$Q/src/two.sh"
printf '. ./src/two.sh\n[ "$(two)" = 2 ]\n' > "$Q/tests/two_test.sh"
git -C "$Q" add -A && git -C "$Q" commit -q -m fix
out=$(cd "$Q" && scripts/factory/prove-test.sh "$base" --test-path tests -- sh tests/two_test.sh 2>&1); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "PROOF: status=PROVEN" "proven"
assert_contains "$(cat "$Q/src/two.sh")" "echo 2" "the fix is put back"

it "prove-test: FAILED when the test passes without the fix"
printf 'true\n' > "$Q/tests/two_test.sh"
git -C "$Q" commit -qam "weak test"
out=$(cd "$Q" && scripts/factory/prove-test.sh "$base" --test-path tests -- sh tests/two_test.sh 2>&1); rc=$?
assert_eq "$rc" 1 "exit code"
assert_contains "$out" "PROOF: status=FAILED" "not proven"

finish_tests
