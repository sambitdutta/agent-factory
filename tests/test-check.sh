#!/usr/bin/env bash
# Tests for scripts/check.sh. Guide step 2 is done when breaking the code on purpose
# turns the script red, and a missing check counts as a failure.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

P=$(new_project)
check() { (cd "$P" && scripts/check.sh "$@" 2>&1); }
last() { printf '%s\n' "$1" | tail -n 1; }

it "with no checks.conf it is MISCONFIGURED, not green"
rm "$P/.factory/checks.conf"
out=$(check full); rc=$?
assert_eq "$rc" 2 "exit code"
assert_contains "$(last "$out")" "CHECK: level=full status=MISCONFIGURED" "last line"

it "the starter checks.conf (examples only) is MISCONFIGURED"
git -C "$P" checkout -q -- .factory/checks.conf
out=$(check full); rc=$?
assert_eq "$rc" 2 "exit code"
assert_contains "$out" "missing=no-full-checks" "reason"

it "all checks pass: GREEN, exit 0"
set_checks "$P" "fast lint true" "full test true"
out=$(check full); rc=$?
assert_eq "$rc" 0 "exit code"
assert_eq "$(last "$out")" "CHECK: level=full status=GREEN passed=2 failed=0 failing=none missing=none" "last line"

it "breaking the code on purpose turns it RED, exit 1"
set_checks "$P" "fast lint true" "full test sh -c 'echo boom-detail; exit 3'"
out=$(check full); rc=$?
assert_eq "$rc" 1 "exit code"
assert_contains "$(last "$out")" "status=RED passed=1 failed=1 failing=test missing=none" "last line"
assert_contains "$out" "boom-detail" "the failing check's output is shown"

it "a check whose tool isn't installed is MISCONFIGURED, never skipped"
set_checks "$P" "fast lint true" "full test no-such-tool-xyz --run"
out=$(check full); rc=$?
assert_eq "$rc" 2 "exit code"
assert_contains "$(last "$out")" "status=MISCONFIGURED" "status"
assert_contains "$(last "$out")" "missing=test" "names the check"

it "a command not found inside a check (exit 127) is MISCONFIGURED"
set_checks "$P" "fast lint sh -c 'no-such-tool-xyz'" "full test true"
out=$(check full); rc=$?
assert_eq "$rc" 2 "exit code"
assert_contains "$(last "$out")" "missing=lint" "names the check"

it "no-output fails when the command prints, passes when it is quiet"
set_checks "$P" "fast fmt no-output echo unformatted.go" "full test true"
out=$(check fast); rc=$?
assert_eq "$rc" 1 "printing fails"
assert_contains "$out" "unformatted.go" "shows what was printed"
set_checks "$P" "fast fmt no-output true" "full test true"
out=$(check fast); rc=$?
assert_eq "$rc" 0 "quiet passes"

it "levels: fast runs only fast checks, deep runs everything"
set_checks "$P" "fast a true" "full b false" "deep c true"
out=$(check fast); rc=$?
assert_eq "$rc" 0 "fast ignores the failing full check"
assert_contains "$(last "$out")" "passed=1" "one check"
out=$(check deep); rc=$?
assert_eq "$rc" 1 "deep includes full"
assert_contains "$(last "$out")" "passed=2 failed=1 failing=b" "counts"

it "a level with no checks is MISCONFIGURED"
set_checks "$P" "full test true"
out=$(check fast); rc=$?
assert_eq "$rc" 2 "exit code"
assert_contains "$out" "missing=no-fast-checks" "reason"

it "a line it can't read is MISCONFIGURED"
set_checks "$P" "fast lint true" "sometimes test true"
out=$(check full); rc=$?
assert_eq "$rc" 2 "exit code"
assert_contains "$out" "missing=bad-line-2" "names the line"

it "a bad level argument exits 2"
out=$(check quick); rc=$?
assert_eq "$rc" 2 "exit code"

it "checks run from the project root, wherever it is called from"
set_checks "$P" "fast root test -f .factory/checks.conf" "full test true"
mkdir -p "$P/sub/dir"
out=$(cd "$P/sub/dir" && ../../scripts/check.sh fast 2>&1); rc=$?
assert_eq "$rc" 0 "found the root from a subfolder"

it "--list shows the checks"
set_checks "$P" "fast lint true" "full test go test ./..."
out=$(check --list)
assert_contains "$out" "go test ./..." "command listed"

finish_tests
