#!/usr/bin/env bash
# Checks on the role and skill files: Claude Code skips an agent file with a missing
# name or description, so a typo would silently drop a role.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

A="$REPO/template/shared/.claude/agents"
S="$REPO/template/shared/.claude/skills"

field() { # FILE KEY -> the frontmatter value
  awk -v k="$2" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }' "$1"
}

it "each role file has the frontmatter Claude Code needs"
for role in architect tester developer reviewer; do
  f="$A/$role.md"
  assert_file "$f" "$role"
  assert_eq "$(head -n 1 "$f")" "---" "$role: frontmatter on line 1"
  assert_eq "$(field "$f" name)" "$role" "$role: name"
  [ -n "$(field "$f" description)" ] || fail "$role: no description"
  [ -n "$(field "$f" tools)" ] || fail "$role: no tools list"
  case "$(field "$f" model)" in opus|sonnet|haiku|fable|inherit) ;; *) fail "$role: model alias" ;; esac
done

it "every role file carries the five rules"
for role in architect tester developer reviewer; do
  body=$(cat "$A/$role.md")
  for rule in "Say what you're assuming" "Stop and ask" "Push back on a bad idea" "Prefer the boring solution" "Touch only what the task names"; do
    assert_contains "$body" "$rule" "$role"
  done
done

it "tools and isolation follow the role table"
assert_eq "$(field "$A/developer.md" isolation)" worktree "developer works in a worktree"
case "$(field "$A/reviewer.md" tools)" in *Edit*|*Write*) fail "the reviewer can edit" ;; esac
assert_contains "$(cat "$A/developer.md")" "check-before-done.sh developer" "developer's stop hook"
[ "$(field "$A/reviewer.md" model)" != "$(field "$A/developer.md" model)" ] || fail "reviewer should use a different model"

it "settings make subagent worktrees start from the task branch"
assert_eq "$(jq -r '.worktree.baseRef' "$REPO/template/shared/.claude/settings.json")" head "worktree.baseRef"

it "each skill has a name and a description under 1,536 characters"
for d in "$S"/*/; do
  s=$(basename "$d")
  f="$d/SKILL.md"
  assert_file "$f" "$s"
  assert_eq "$(field "$f" name)" "$s" "$s: name matches its folder"
  len=$(field "$f" description | wc -c | tr -d ' ')
  [ "$len" -gt 20 ] && [ "$len" -le 1536 ] || fail "$s: description length $len"
done
assert_eq "$(find "$S" -name SKILL.md | wc -l | tr -d ' ')" 5 "five skills"

finish_tests
