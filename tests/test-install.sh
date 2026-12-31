#!/usr/bin/env bash
# Tests for install.sh: one fixed version in, project files never overwritten.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

install() { "$REPO/install.sh" "$@" 2>&1; }

it "--dry-run changes nothing"
P=$(new_repo)
out=$(install --version WORKTREE --dry-run "$P"); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "create          scripts/check.sh" "plans the shared files"
assert_contains "$out" "start           docs/factory/CHARTER.md" "plans the starters"
assert_eq "$(git -C "$P" status --porcelain)" "" "no files written"

it "the first install needs --owner for CODEOWNERS"
out=$(install --version WORKTREE "$P"); rc=$?
assert_eq "$rc" 1 "exit code"
assert_contains "$out" "--owner" "says why"

it "a fresh install copies shared files and starters and records the version"
out=$(install --version WORKTREE --owner octo "$P"); rc=$?
assert_eq "$rc" 0 "exit code"
for f in scripts/check.sh scripts/factory/lib.sh .claude/settings.json .claude/hooks/guard-bash.sh \
         docs/factory/CHARTER.md docs/factory/DECISIONS.md AGENTS.md CLAUDE.md .factory/checks.conf \
         .github/CODEOWNERS .factory/manifest .factory/VERSION; do
  assert_file "$P/$f" "fresh install"
done
assert_contains "$(cat "$P/.github/CODEOWNERS")" "* @octo" "owner filled in"
assert_contains "$(head -1 "$P/AGENTS.md")" "# $(basename "$P")" "project name filled in"
[ -x "$P/scripts/check.sh" ] || fail "check.sh lost its executable bit"
assert_contains "$(cat "$P/.factory/VERSION")" "version: WORKTREE" "version recorded"
assert_contains "$(cat "$P/.factory/manifest")" "  scripts/check.sh" "manifest lists shared files"
assert_not_contains "$(cat "$P/.factory/manifest")" "AGENTS.md" "manifest leaves starters out"
git -C "$P" add -A && git -C "$P" commit -q -m install

it "installing again changes nothing"
out=$(install --version WORKTREE "$P"); rc=$?
assert_eq "$rc" 0 "exit code"
git -C "$P" diff --quiet -- . ':!.factory/VERSION' || fail "files changed on a repeat install"

it "starters belong to the project: edits survive an install"
echo "my rules" >> "$P/AGENTS.md"
git -C "$P" commit -qam "edit AGENTS.md"
out=$(install --version WORKTREE "$P"); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "keep            AGENTS.md" "kept"
assert_contains "$(cat "$P/AGENTS.md")" "my rules" "edit survived"
git -C "$P" checkout -q -- .factory/VERSION

it "a shared file edited in the project is a conflict, not overwritten"
echo "# local hack" >> "$P/scripts/check.sh"
git -C "$P" commit -qam "edit check.sh"
out=$(install --version WORKTREE "$P"); rc=$?
assert_eq "$rc" 1 "exit code"
assert_contains "$out" "conflict        scripts/check.sh" "reported"
assert_contains "$(tail -1 "$P/scripts/check.sh")" "local hack" "not overwritten"

it "--force replaces it"
out=$(install --version WORKTREE --force "$P"); rc=$?
assert_eq "$rc" 0 "exit code"
assert_not_contains "$(cat "$P/scripts/check.sh")" "local hack" "replaced"
git -C "$P" add -A && git -C "$P" commit -q -m reinstall

it "an upgrade removes shared files the template no longer has, if unedited"
echo "old" > "$P/scripts/factory/old-tool.sh"
printf '%s  %s\n' "$(shasum -a 256 "$P/scripts/factory/old-tool.sh" | awk '{print $1}')" scripts/factory/old-tool.sh >> "$P/.factory/manifest"
git -C "$P" add -A && git -C "$P" commit -q -m "old version"
out=$(install --version WORKTREE "$P"); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "delete          scripts/factory/old-tool.sh" "planned"
assert_no_file "$P/scripts/factory/old-tool.sh" "removed"
assert_not_contains "$(cat "$P/.factory/manifest")" "old-tool.sh" "manifest updated"

it "refuses a project with uncommitted changes"
echo dirt > "$P/dirt.txt"
out=$(install --version WORKTREE "$P"); rc=$?
assert_eq "$rc" 1 "exit code"
assert_contains "$out" "uncommitted" "says why"
out=$(install --version WORKTREE --allow-dirty "$P"); rc=$?
assert_eq "$rc" 0 "--allow-dirty"

it "installs a tagged version from git, not the files on disk"
T=$(new_repo)
cp -Rp "$REPO/install.sh" "$REPO/template" "$T/"
git -C "$T" add -A && git -C "$T" commit -q -m template && git -C "$T" tag v9.9.9
echo "# not in v9.9.9" >> "$T/template/shared/scripts/check.sh"
Q=$(new_repo)
out=$("$T/install.sh" --owner octo "$Q" 2>&1); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$(cat "$Q/.factory/VERSION")" "version: v9.9.9" "newest tag by default"
assert_not_contains "$(cat "$Q/scripts/check.sh")" "not in v9.9.9" "used the tagged files"
out=$("$T/install.sh" --version v0.0.0-nope "$Q" 2>&1); rc=$?
assert_eq "$rc" 1 "unknown version fails"

finish_tests
