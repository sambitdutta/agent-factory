#!/usr/bin/env bash
# Tests for the hooks in .claude/hooks/. Guide step 4 is done when a test agent tries to
# force-push and is stopped.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

P=$(new_project)
H="$P/.claude/hooks"
git -C "$P" switch -q -c task/T1.2

# run_hook HOOK [ENV=VALUE...] -- KEY=VALUE...  ->  sets RC, OUT (stdout), ERR (stderr)
run_hook() {
  local hook=$1; shift
  local envs=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  local input
  input=$(hook_input "cwd=$P" "$@")
  OUT=$(printf '%s' "$input" | env ${envs[@]+"${envs[@]}"} "$H/$hook" 2>"$TMPROOT/err"); RC=$?
  ERR=$(cat "$TMPROOT/err")
}

blocked() { # COMMAND [ENV...]
  local cmd=$1; shift
  run_hook guard-bash.sh FACTORY_ROLE=developer "$@" -- "command=$cmd"
  assert_eq "$RC" 2 "should block: $cmd"
  assert_contains "$ERR" "BLOCKED" "reason shown for: $cmd"
}
allowed() { # COMMAND
  run_hook guard-bash.sh FACTORY_ROLE=developer -- "command=$1"
  assert_eq "$RC" 0 "should allow: $1"
  assert_eq "$OUT" "" "no decision printed for: $1"
}

it "guard-bash stops a test agent's force-push, in every spelling"
blocked "git push --force origin task/T1.2"
blocked "git push -f"
blocked "git push --force-with-lease origin task/T1.2"
blocked "git push origin +task/T1.2"
blocked "git -C $P push --force"
blocked "make && git push -f origin task/T1.2"

it "guard-bash blocks pushes to main and remote branch deletion"
blocked "git push origin main"
blocked "git push origin HEAD:main"
blocked "git push origin task/T1.2:refs/heads/main"
blocked "git push origin --delete task/T1.1"
blocked "git push origin :task/T1.1"
blocked "git push --all origin"
git -C "$P" switch -q main
blocked "git push"
blocked "git push origin HEAD"
git -C "$P" switch -q task/T1.2

it "guard-bash blocks merges, history rewrites and skipped hooks"
blocked "gh pr merge 5 --squash"
blocked "gh api -X PUT repos/o/r/pulls/5/merge"
blocked "gh api graphql -f query='mutation { mergePullRequest(input: {}) { clientMutationId } }'"
blocked "git filter-branch --tree-filter true HEAD"
blocked "git commit --no-verify -m x"

it "guard-bash blocks changes to GitHub settings"
blocked "gh api -X PUT repos/o/r/rulesets/1 --input r.json"
blocked "gh api repos/o/r/rulesets -f name=x"
blocked "gh repo edit --visibility private"
blocked "gh secret set TOKEN"
blocked "gh api -X DELETE repos/o/r"

it "guard-bash allows normal work"
allowed "git push -u origin task/T1.2"
allowed "git push origin task/T1.2:task/T1.2"
allowed "gh pr create --fill --head task/T1.2"
allowed "gh api repos/o/r/rulesets"
allowed "git status && git diff HEAD"
allowed "go test ./... 2>&1 | tail -n 20"
allowed "cat .claude/settings.json"
allowed "ls .claude 2>/dev/null"

it "guard-bash: rule files through the shell are blocked for agents, asked for you"
blocked "echo x > .claude/settings.json"
blocked "echo x >> AGENTS.md"
blocked "sed -i '' s/a/b/ AGENTS.md"
blocked "rm docs/factory/CHARTER.md"
blocked "cd sub && cp ../x scripts/factory/lib.sh"
blocked "git checkout main -- .github/workflows/ci.yml"
allowed "scripts/factory/prove-test.sh abc --test-path tests -- sh t.sh > /tmp/proof.txt"
allowed "git stash && scripts/factory/prove-test.sh abc -- sh t.sh"
allowed "scripts/factory/task-status.sh | tee /tmp/status.txt"
run_hook guard-bash.sh FACTORY_ROLE= -- "command=echo x > .claude/settings.json"
assert_eq "$RC" 0 "interactive: not blocked"
assert_contains "$OUT" '"permissionDecision":"ask"' "interactive: asks"
run_hook guard-bash.sh FACTORY_ROLE= -- "command=echo x > .claude/settings.json" "agent=tester"
assert_eq "$RC" 2 "a subagent (agent_type) is an agent"

edit() { # ROLE FILE  (ROLE "-" = your own session)
  local role=$1
  [ "$role" = - ] && role=""
  run_hook guard-files.sh "FACTORY_ROLE=$role" -- "file=$2"
}

it "guard-files: rule files are blocked for agents and asked for you"
edit developer "$P/.claude/settings.json"; assert_eq "$RC" 2 "developer"
edit tester "$P/AGENTS.md"; assert_eq "$RC" 2 "tester"
edit developer "$P/scripts/check.sh"; assert_eq "$RC" 2 "check script"
edit developer "$P/.github/workflows/ci.yml"; assert_eq "$RC" 2 "CI file"
edit - "$P/docs/factory/CHARTER.md"
assert_eq "$RC" 0 "you: not blocked"
assert_contains "$OUT" '"permissionDecision":"ask"' "you: asked"

it "guard-files: the developer may not edit tests, the tester may"
edit developer "$P/internal/token/token_test.go"; assert_eq "$RC" 2 "developer, Go test"
edit developer "$P/tests/e2e/run.sh"; assert_eq "$RC" 2 "developer, tests/"
edit developer "$P/internal/token/token.go"; assert_eq "$RC" 0 "developer, code"
edit tester "$P/internal/token/token_test.go"; assert_eq "$RC" 0 "tester, test"
run_hook guard-files.sh FACTORY_ROLE= -- "file=$P/a_test.go" "agent=developer"
assert_eq "$RC" 2 "developer subagent named by agent_type"

it "guard-files: the charter's TEST_FILES replace the defaults"
cat > "$P/docs/factory/CHARTER.md" <<'EOF'
```
TEST_FILES:
  - "spec/*"
```
EOF
edit developer "$P/spec/models/user_spec.rb"; assert_eq "$RC" 2 "charter glob"
edit developer "$P/a_test.go"; assert_eq "$RC" 0 "default glob no longer applies"
git -C "$P" checkout -q -- docs/factory/CHARTER.md

it "guard-files: the reviewer edits nothing, the architect only docs"
edit reviewer "$P/README.md"; assert_eq "$RC" 2 "reviewer"
edit architect "$P/docs/tasks.md"; assert_eq "$RC" 0 "architect, task file"
edit architect "$P/docs/notes/x.md"; assert_eq "$RC" 0 "architect, docs"
edit architect "$P/main.go"; assert_eq "$RC" 2 "architect, code"

it "guard-files ignores files outside the project"
edit developer "$TMPROOT/elsewhere/x_test.go"; assert_eq "$RC" 0 "outside"

it "check-after-edit reports red fast checks to Claude, skips docs"
set_checks "$P" "fast lint sh -c 'echo lint-broke; exit 1'" "full test true"
run_hook check-after-edit.sh -- "file=$P/main.go"
assert_eq "$RC" 2 "code edit, red"
assert_contains "$ERR" "lint-broke" "shows the failure"
run_hook check-after-edit.sh -- "file=$P/README.md"
assert_eq "$RC" 0 "docs edit"
run_hook check-after-edit.sh FACTORY_EDIT_CHECK=off -- "file=$P/main.go"
assert_eq "$RC" 0 "switched off"
set_checks "$P" "fast lint true" "full test true"
run_hook check-after-edit.sh -- "file=$P/main.go"
assert_eq "$RC" 0 "green"

it "check-before-done refuses a developer's done while the full check is red"
set_checks "$P" "fast lint true" "full test sh -c 'echo test-broke; exit 1'"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=a"
assert_eq "$RC" 2 "red"
assert_contains "$ERR" "refusal 1 of 3" "counts refusals"
assert_contains "$ERR" "test-broke" "shows the failure"
run_hook check-before-done.sh FACTORY_ROLE=tester -- "session=a"
assert_eq "$RC" 0 "the tester is not held back"
run_hook check-before-done.sh FACTORY_ROLE= -- "session=a"
assert_eq "$RC" 0 "your own session is not held back"

it "check-before-done lets go after 3 refusals"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=b"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=b"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=b"
assert_eq "$RC" 2 "third refusal"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=b"
assert_eq "$RC" 0 "fourth stop is allowed"

it "check-before-done passes when green and doesn't rerun for the same tree"
count="$TMPROOT/count"
set_checks "$P" "fast lint true" "full test sh -c 'echo run >> $count'"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=c"
assert_eq "$RC" 0 "green"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=c"
assert_eq "$(wc -l < "$count" | tr -d ' ')" 1 "second stop used the cached result"
echo change > "$P/new.txt"
run_hook check-before-done.sh FACTORY_ROLE=developer -- "session=c"
assert_eq "$(wc -l < "$count" | tr -d ' ')" 2 "a change reruns the checks"

it "settings.json is valid and wires every hook"
s="$P/.claude/settings.json"
jq -e . "$s" >/dev/null || fail "settings.json is not valid JSON"
for h in guard-bash guard-files check-after-edit check-before-done; do
  assert_contains "$(cat "$s")" "$h.sh" "settings wires $h"
  [ -x "$H/$h.sh" ] || fail "$h.sh is not executable"
done

finish_tests
