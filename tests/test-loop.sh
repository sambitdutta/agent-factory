#!/usr/bin/env bash
# Tests for scripts/factory/loop.sh, with fake claude and gh (tests/fakes/).
# Guide step 7: one task in a loop that stops after 8 attempts, after the same failure
# three times, or when the budget runs out; a fresh session for every step.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

export PATH="$REPO/tests/fakes:$PATH"
export AGENT_APPS_DIR="$TMPROOT/no-apps"

# A project with one small task: add() in src/add.sh, tested by tests/add_test.sh.
project() {
  local p
  p=$(new_project)
  cat > "$p/docs/factory/CHARTER.md" <<'EOF'
```
CHARTER_STATUS: ready
MAX_ATTEMPTS: 4
MAX_SAME_FAILURE: 3
BUDGET_USD_PER_TASK: 10
MAX_PRS_WAITING: 3
TASK_FILE: docs/tasks.md
```
EOF
  cat > "$p/docs/tasks.md" <<'EOF'
# Tasks

### T9.1 Add numbers

- **Covers:** R1 · **Read:** none · **Needs:** none
- **Files:** `src/add.sh`, `tests/add_test.sh`
- **Acceptance:**
  1. `add 2 3` prints 5

### T9.2 Multiply

- **Covers:** R2 · **Needs:** T9.1
- **Files:** `src/mul.sh`
EOF
  set_checks "$p" "fast syntax true" \
    "full test sh -c 'for t in tests/*_test.sh; do [ -e \"\$t\" ] || continue; sh \"\$t\" || exit 1; done'"
  git -C "$p" add -A && git -C "$p" commit -q -m "set up the task"
  echo "$p"
}

# fakes DIR - the default scripted roles: good tests, good code, approving reviewer.
fakes() {
  export FAKE_DIR=$1
  mkdir -p "$FAKE_DIR"
  cat > "$FAKE_DIR/tester.sh" <<'EOF'
mkdir -p tests
cat > tests/add_test.sh <<'T'
[ -f ./src/add.sh ] && . ./src/add.sh
got=$(add 2 3 2>/dev/null)
[ "$got" = 5 ] || { echo "add 2 3 gave [$got], want 5"; exit 1; }
T
echo "tests: tests/add_test.sh -> acceptance 1"
EOF
  cat > "$FAKE_DIR/developer.sh" <<'EOF'
mkdir -p src
echo 'add() { echo $(($1 + $2)); }' > src/add.sh
echo "changed: src/add.sh"
EOF
  cat > "$FAKE_DIR/reviewer.sh" <<'EOF'
printf 'Looks fine.\nverdict: approve\nrisk: low\nchecks: CHECK: level=full status=GREEN\nmust_fix: none\nlook_first: src/add.sh:1\n'
EOF
}

loop() { (cd "$P" && scripts/factory/loop.sh "$@" 2>&1); }

it "a good task finishes: tests first, then code, then an approving review"
P=$(project); fakes "$TMPROOT/f1"
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "DONE (local)" "finished"
W="$(dirname "$P")/$(basename "$P")-tasks/T9.1"
subjects=$(git -C "$W" log --format=%s main..HEAD)
assert_contains "$subjects" "T9.1: claim" "claim commit"
assert_contains "$subjects" "T9.1: failing tests" "tester commit"
assert_contains "$subjects" "T9.1: attempt 1" "developer commit"
assert_contains "$(git -C "$W" log --format=%B -1 --grep 'failing tests')" "Agent-Role: tester" "role trailer"
assert_eq "$(tr '\n' ' ' < "$FAKE_DIR/roles.seen")" "tester developer reviewer " "one fresh session per step, FACTORY_ROLE set"
assert_contains "$(cat "$FAKE_DIR/developer.prompts")" "add 2 3 gave []" "the developer saw the failing test output"
assert_eq "$(cd "$P" && scripts/factory/task-status.sh T9.1 | awk '{print $2}')" taken "the branch marks the task taken"

it "the same failure 3 times in a row stops the task as blocked"
P=$(project); fakes "$TMPROOT/f2"
echo 'mkdir -p src; echo "add() { echo 0; }" > src/add.sh' > "$FAKE_DIR/developer.sh"
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 3 "exit code"
assert_contains "$out" "failed the same way 3 times" "reason"
assert_eq "$(grep -c '^----$' "$FAKE_DIR/developer.prompts")" 3 "three developer sessions"
W="$(dirname "$P")/$(basename "$P")-tasks/T9.1"
assert_file "$W/docs/factory/blocked/T9.1.md" "blocked note"
assert_eq "$(cd "$P" && scripts/factory/task-status.sh T9.1 | awk '{print $2}')" blocked "status shows blocked"

it "different failures stop after MAX_ATTEMPTS"
P=$(project); fakes "$TMPROOT/f3"
cat > "$FAKE_DIR/developer.sh" <<'EOF'
n=$(cat "$FAKE_DIR/n" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$FAKE_DIR/n"
mkdir -p src; echo "add() { echo $((n + 100)); }" > src/add.sh
EOF
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 3 "exit code"
assert_contains "$out" "used all 4 attempts" "reason"
assert_eq "$(cat "$FAKE_DIR/n")" 4 "exactly 4 developer sessions"

it "the budget stops the task"
P=$(project); fakes "$TMPROOT/f4"
echo 'mkdir -p src; echo "add() { echo $RANDOM; }" > src/add.sh' > "$FAKE_DIR/developer.sh"
out=$(FAKE_COST=4 loop --local T9.1); rc=$?
assert_eq "$rc" 3 "exit code"
assert_contains "$out" "spent the task's budget" "reason"
assert_eq "$(grep -c '^----$' "$FAKE_DIR/developer.prompts")" 2 "stopped once \$10 was spent"

it "a reviewer rejection goes back to the developer with the must-fix list"
P=$(project); fakes "$TMPROOT/f5"
cat > "$FAKE_DIR/reviewer.sh" <<'EOF'
if [ ! -f "$FAKE_DIR/rejected" ]; then
  touch "$FAKE_DIR/rejected"
  printf 'verdict: reject\nrisk: medium\nmust_fix: 1. name the magic number\n'
else
  printf 'verdict: approve\nrisk: low\n'
fi
EOF
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$(cat "$FAKE_DIR/developer.prompts")" "name the magic number" "must-fix reached the developer"
assert_eq "$(grep -c '^----$' "$FAKE_DIR/reviewer.prompts")" 2 "reviewed twice"

it "a developer who edits the tests is stopped"
P=$(project); fakes "$TMPROOT/f6"
echo 'mkdir -p src; echo "add() { echo 0; }" > src/add.sh; echo "exit 0" > tests/add_test.sh' > "$FAKE_DIR/developer.sh"
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 3 "exit code"
assert_contains "$out" "the developer changed tests: tests/add_test.sh" "reason"

it "tests that already pass are rejected before any code"
P=$(project); fakes "$TMPROOT/f7"
echo 'mkdir -p tests; echo "exit 0" > tests/add_test.sh' > "$FAKE_DIR/tester.sh"
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 3 "exit code"
assert_contains "$out" "already pass" "reason"

it "a tester who writes nothing blocks the task"
P=$(project); fakes "$TMPROOT/f8"
echo 'echo "I could not write tests"' > "$FAKE_DIR/tester.sh"
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 3 "exit code"
assert_contains "$out" "the tester wrote nothing" "reason"

it "refuses while the charter isn't ready, or the task isn't"
P=$(project); fakes "$TMPROOT/f9"
out=$(loop --local T9.2); rc=$?
assert_eq "$rc" 1 "waiting task"
assert_contains "$out" "T9.2 is waiting T9.1" "says why"
sed -i.bak 's/CHARTER_STATUS: ready/CHARTER_STATUS: incomplete/' "$P/docs/factory/CHARTER.md"
out=$(loop --local T9.1); rc=$?
assert_eq "$rc" 1 "incomplete charter"
assert_contains "$out" "CHARTER_STATUS: incomplete" "says why"

it "next picks the first ready task"
P=$(project); fakes "$TMPROOT/f10"
out=$(loop --local --dry-run next); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "task:    T9.1" "picked T9.1"

# Projects with a remote, for the claim, the brake and the PR.
remote_project() {
  local p r
  p=$(project)
  r=$(mktemp -d "$TMPROOT/remote.XXXXXX")
  git init -q --bare "$r"
  git -C "$p" remote add origin "$r"
  git -C "$p" push -q origin main
  echo "$p"
}

it "with a remote: claims by pushing, then pushes and opens the PR"
P=$(remote_project); fakes "$TMPROOT/f11"
out=$(FAKE_PRS=1 loop T9.1); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$(git -C "$P" ls-remote origin)" "refs/heads/task/T9.1" "branch pushed"
log=$(cat "$FAKE_DIR/gh.log")
assert_contains "$log" "--title T9.1: Add numbers" "PR title"
assert_contains "$log" "CHECK: level=full status=GREEN" "proof in the body"
assert_contains "$log" "verdict: approve" "verdict in the body"

it "with a remote: doesn't start while more than MAX_PRS_WAITING PRs wait"
P=$(remote_project); fakes "$TMPROOT/f12"
out=$(FAKE_PRS=4 loop T9.1); rc=$?
assert_eq "$rc" 4 "exit code"
assert_contains "$out" "4 task PRs are waiting" "says why"

it "with a remote: losing the claim race stops cleanly"
P=$(remote_project); fakes "$TMPROOT/f13"
R=$(git -C "$P" remote get-url origin)
printf '#!/bin/sh\necho "taken" >&2\nexit 1\n' > "$R/hooks/pre-receive"; chmod +x "$R/hooks/pre-receive"
out=$(loop T9.1); rc=$?
assert_eq "$rc" 5 "exit code"
assert_contains "$out" "claimed T9.1 first" "says why"
git -C "$P" rev-parse --verify --quiet refs/heads/task/T9.1 >/dev/null && fail "local branch left behind"
[ -f "$FAKE_DIR/tester.prompts" ] && fail "the tester ran without a claim"

it "with a remote: a blocked task opens a draft PR"
P=$(remote_project); fakes "$TMPROOT/f14"
echo 'echo nothing' > "$FAKE_DIR/tester.sh"
out=$(loop T9.1); rc=$?
assert_eq "$rc" 3 "exit code"
assert_contains "$(cat "$FAKE_DIR/gh.log")" "--draft" "draft PR"
assert_contains "$(cat "$FAKE_DIR/gh.log")" "T9.1: blocked: the tester wrote nothing" "title says why"

finish_tests
