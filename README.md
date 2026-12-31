# agent-factory

A versioned template for agent-driven software development with Claude Code.

Every project that uses it gets the same safety rails: one check command, hooks that
block merges and force-pushes, and rules that keep agents away from their own
instructions. Later versions add the four agent roles, skills, a task loop and PR risk
labels. Each project keeps three things of its own: its charter, its `AGENTS.md` and
its check commands.

It's a template you copy, not a Claude Code plugin, because plugins ignore the hook
and permission settings in agent files.

## What's in it

```
install.sh                 copies one tagged version into a project
template/shared/           replaced on every upgrade; edits in a project are caught
  scripts/check.sh           fast / full / deep checks; a missing check is a failure
  scripts/factory/lib.sh     helpers the scripts and hooks share
  .claude/settings.json      wires the hooks; asks before agents' rule files change
  .claude/hooks/
    guard-bash.sh            blocks merge, force-push, push to main, settings changes
    guard-files.sh           role rules: no rule-file edits; developer can't edit tests
    check-after-edit.sh      fast checks after each code edit
    check-before-done.sh     a developer can't stop while the full check is red
template/starters/         created once, then the project's own
  docs/factory/CHARTER.md    your judgment: risk, protected paths, limits, stop rules
  docs/factory/DECISIONS.md  why the setup is the way it is
  AGENTS.md, CLAUDE.md       what agents read every session (CLAUDE.md imports AGENTS.md)
  .factory/checks.conf       this project's check commands
  .github/CODEOWNERS         makes your approval the one that counts
tests/                     one test per promise above
```

## Install into a project

```bash
git clone https://github.com/sambitdutta/agent-factory ~/projects/agent-factory
cd your-project && git switch -c factory-install
~/projects/agent-factory/install.sh --dry-run .            # see what would change
~/projects/agent-factory/install.sh --owner <github-user> .
```

Then fill in `docs/factory/CHARTER.md`, `AGENTS.md` and `.factory/checks.conf`, make
`scripts/check.sh full` green, and open a PR.

To upgrade, run `install.sh --version <tag> .` again. It replaces the shared files,
keeps the starters, and stops if the project edited a shared file. Change the template
instead and install the new version.

## The check command

```bash
scripts/check.sh fast     # while working
scripts/check.sh full     # before every PR (the default)
scripts/check.sh deep     # risky changes
```

Checks are lines in `.factory/checks.conf`: `<level> <name> <command...>`. A check
whose tool isn't installed fails, and a level with no checks fails. The last line is
for machines: `CHECK: level=full status=GREEN passed=4 failed=0 failing=none missing=none`.

## What the hooks are, and aren't

Hooks are a second layer. They stop the common ways an agent could merge, force-push
or edit its own rules, but a determined process can get around a hook. The real lock
is the GitHub ruleset on `main`: pull requests only, no force-push, no deletion, and
(once agents have their own GitHub identity) your approval as code owner.

## Working on the template

```bash
scripts/check.sh full     # shellcheck, bash syntax, and tests/run.sh
```

Needs bash 3.2 or later, git, jq, and shellcheck. Scripts must run on macOS's
bash 3.2, so no bash 4 features.

## Credits

Parts are adapted from Addy Osmani's MIT-licensed
[factory](https://github.com/addyosmani/factory); see `NOTICE.md`.
