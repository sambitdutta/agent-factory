#!/usr/bin/env bash
# Tests for scripts/factory/risk.sh: the guide's PR risk labels.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

P=$(new_project)
cat > "$P/docs/factory/CHARTER.md" <<'EOF'
```
PROTECTED:
  - "internal/token/*"
  - "docs/spec.md"
TEST_FILES:
  - "*_test.go"
  - "testdata/*"
HIGH_RISK_LINES: 400
LOW_RISK_LINES: 100
```
EOF
mkdir -p "$P/internal/token" "$P/internal/web" "$P/docs"
printf 'package web\n\n// Serve answers.\nfunc Serve() int {\n\treturn 1\n}\n' > "$P/internal/web/web.go"
printf 'package web\n\nfunc TestServe(t *testing.T) {}\n' > "$P/internal/web/web_test.go"
printf 'package token\n' > "$P/internal/token/token.go"
printf '# Guide\n\nHello.\n' > "$P/docs/guide.md"
printf 'module x\n' > "$P/go.mod"
git -C "$P" add -A && git -C "$P" commit -q -m base
BASE=$(git -C "$P" rev-parse HEAD)
APPROVED='```
verdict: approve
risk: low
```'

# change NAME COMMANDS... - run the commands on a fresh branch from BASE and commit.
change() {
  git -C "$P" switch -q -C "c-$1" "$BASE"; shift
  (cd "$P" && eval "$*")
  git -C "$P" add -A && git -C "$P" commit -q -m change
}
risk() { (cd "$P" && scripts/factory/risk.sh "$BASE" HEAD --reviewer-text "${1-$APPROVED}" 2>&1); }
level() { risk "$@" | sed -n 's/^RISK: level=\([a-z]*\).*/\1/p'; }

it "docs only, small, approved: low, agent-merge"
change docs 'echo "More." >> docs/guide.md'
assert_eq "$(level)" low "level"
assert_contains "$(risk)" "LABELS: risk:low agent-merge" "labels"

it "low needs the reviewer's approval, else medium"
assert_eq "$(level "verdict: reject")" medium "rejected"
assert_eq "$(level "")" medium "no verdict"

it "comment-only and whitespace-only code changes are low"
change comment 'sed -i.bak "s|// Serve answers.|// Serve answers requests.|" internal/web/web.go && rm internal/web/web.go.bak'
assert_eq "$(level)" low "comment"
change space 'printf "\n" >> internal/web/web.go'
assert_eq "$(level)" low "whitespace"

it "a new test is low; a changed or deleted test is high"
change newtest 'printf "package web\n" > internal/web/more_test.go'
assert_eq "$(level)" low "new test"
change edittest 'echo "// x" >> internal/web/web_test.go'
assert_eq "$(level)" high "changed test"
assert_contains "$(risk)" "test-changed:internal/web/web_test.go" "reason"
change deltest 'git rm -q internal/web/web_test.go'
assert_eq "$(level)" high "deleted test"
change mvtest 'git mv internal/web/web_test.go internal/web/renamed_test.go'
assert_eq "$(level)" high "renamed test counts as deleted"

it "code, dependencies and binaries are medium"
change code 'sed -i.bak "s/return 1/return 2/" internal/web/web.go && rm internal/web/web.go.bak'
assert_eq "$(level)" medium "code"
assert_contains "$(risk)" "LABELS: risk:medium needs-human" "labels"
change deps 'echo "require y v1.0.0" >> go.mod'
assert_eq "$(level)" medium "go.mod"
change bin 'printf "\000\001\002" > blob.bin'
assert_eq "$(level)" medium "binary"
change star 'sed -i.bak "s|// Serve answers.|*p = 3|" internal/web/web.go && rm internal/web/web.go.bak'
assert_eq "$(level)" medium "a line starting with * is code, not a comment"

it "protected paths and factory rule files are high"
change prot 'echo "// note" >> internal/token/token.go'
assert_eq "$(level)" high "protected, even a comment"
change spec 'echo "x" > docs/spec.md'
assert_eq "$(level)" high "protected doc"
change rules 'echo "x" >> AGENTS.md'
assert_eq "$(level)" high "AGENTS.md"
change ci 'mkdir -p .github/workflows && echo "x: 1" > .github/workflows/ci.yml'
assert_eq "$(level)" high "CI file"

it "size: over 100 lines is not low; over 400 is high"
change docs101 'for i in $(seq 1 101); do echo "line $i" >> docs/guide.md; done'
assert_eq "$(level)" medium "101 doc lines"
change code401 'for i in $(seq 1 401); do echo "// $i" >> internal/web/web.go; done'
assert_eq "$(level)" high "401 lines"
assert_contains "$(risk)" "lines:401>400" "reason"

it "the reviewer can raise the level, never lower it"
change raise 'echo "More." >> docs/guide.md'
assert_eq "$(level "verdict: approve
risk: high")" high "raised to high"
change lower 'sed -i.bak "s/return 1/return 2/" internal/web/web.go && rm internal/web/web.go.bak'
assert_eq "$(level "verdict: approve
risk: low")" medium "can't lower medium"

finish_tests
