# agent-factory

A versioned template for agent-driven software development with Claude Code.

Every project that uses it gets the same setup: one check command, hooks that block
merges and force-pushes, four agent roles (architect, tester, developer, reviewer),
five skills, a task loop with hard limits, and PR risk labels. Each project keeps
three things of its own: its charter, its `AGENTS.md` and its check commands.

It's a template you copy, not a Claude Code plugin, because plugins ignore the hook
and permission settings in agent files.

## What's in it

```
install.sh                 copies one tagged version into a project
template/shared/           replaced on every upgrade; edits in a project are caught
  scripts/check.sh           fast / full / deep checks; a missing check is a failure
  scripts/factory/lib.sh     helpers the scripts and hooks share
  scripts/factory/loop.sh    one task: tester -> developer (up to 8 tries) -> reviewer -> PR
  scripts/factory/task-status.sh   where each task stands, read from git
  scripts/factory/prove-test.sh    proves a test fails without the fix
  scripts/factory/risk.sh    labels a change risk:high / medium / low
  scripts/factory/as-app.sh  runs a command as a GitHub App (the builder)
  scripts/factory/bootstrap-github.sh   creates the labels, prints ruleset steps
  .github/workflows/factory-risk.yml    reruns risk.sh from main on every PR
  .claude/agents/            architect, tester, developer, reviewer
  .claude/skills/            spec, task breakdown, test-first, review, debugging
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

## The roles

| Role | Does | Must not |
|---|---|---|
| architect | turns a goal into small tasks, each with its files and checkable acceptance criteria | write code (it may edit only `docs/`) |
| tester | writes failing tests from the task, before any code exists | write the code that passes them |
| developer | makes those tests pass, in its own worktree | edit tests, or files the task doesn't list |
| reviewer | reruns the checks, proves each test fails without the fix, returns a verdict | edit anything, or trust the developer's summary; it runs on a different model |

Every role file also carries five rules: say what you're assuming, stop and ask when
requirements conflict, push back on bad ideas, prefer the boring solution, and touch
only what the task names.

## Running a task

Tasks live in the task file the charter names (`docs/tasks.md` by default). Git shows
where each one stands, so agents never edit the file to mark progress: a branch
`task/<ID>` means taken, a commit on main whose subject starts with `<ID>:` means done.

```bash
scripts/factory/task-status.sh             # every task and its state
scripts/factory/loop.sh --dry-run next     # which task, which limits, which paths
scripts/factory/loop.sh --local T1.5       # run it in a local worktree only
scripts/factory/loop.sh T1.5               # claim it, run it, open the PR
```

Each step is a fresh Claude session. The tester writes failing tests, then the developer
gets up to `MAX_ATTEMPTS` sessions to make `scripts/check.sh full` green, then the
reviewer judges it; a rejection goes back to the developer. The loop stops and marks
the task blocked (a note on the branch, and a draft PR) after the same failure
`MAX_SAME_FAILURE` times, after `MAX_ATTEMPTS`, or when `BUDGET_USD_PER_TASK` is spent.
It won't start while more than `MAX_PRS_WAITING` task PRs wait for you. All four
limits are in the charter.

Before the first run:

- Set `CHARTER_STATUS: ready` in the charter. The loop refuses until you do.
- Run `claude` once, interactively, in the project and in its tasks folder
  (`../<repo>-tasks`). Headless sessions in a folder you haven't trusted ignore the
  `allow` rules in `.claude/settings.json`. Hooks and deny rules still apply.
- Agents only commit. The loop pushes and opens PRs, as you until the builder GitHub
  App exists.
- Override a role's model with `FACTORY_MODEL_<ROLE>`, for example
  `FACTORY_MODEL_DEVELOPER=sonnet`.

## PR risk labels

Every PR gets two labels: how risky it is, and who merges it. `risk.sh` decides from
the files and the size, and `factory-risk.yml` reruns it on every PR using the script
and charter on `main`, never the PR's own copy.

The workflow file itself runs from the PR (GitHub blocks `pull_request_target` in
public repositories by default), so a PR that edits it could skip the labels. That's
safe only because agents' GitHub Apps never get the Workflows permission; keep it that
way. PRs from forks get the risk summary but no labels.

| Labels | When | Who merges |
|---|---|---|
| `risk:high` `needs-human` | a factory rule file or a charter `PROTECTED` path changed, an existing test changed or was deleted, or more than `HIGH_RISK_LINES` (400) lines | you, after a careful read |
| `risk:medium` `needs-human` | anything else: code, dependencies, binaries | you |
| `risk:low` `agent-merge` | only docs, comments, whitespace or new tests, at most `LOW_RISK_LINES` (100), and a `verdict: approve` from the reviewer | an agent, but only once the charter sets `AGENT_MERGE: on` |

The reviewer may raise the level in its verdict, never lower it. While you merge
everything (`AGENT_MERGE: off`), the labels are a record: note whether you agree with
each one. The reviewer's approval is read from the PR body, which the PR's author can
edit, so it is good enough for labels but not for merging. Agent merging (the guide's
step 11) needs the reviewer app's `agent-review` check instead.

Set up once per project:

```bash
scripts/factory/bootstrap-github.sh            # what it would do
scripts/factory/bootstrap-github.sh --apply    # create the five labels
```

It prints the ruleset changes to make yourself, such as requiring the `risk` check.

## Agent GitHub identities

Agents never use your login. The loop pushes and opens PRs through
`scripts/factory/as-app.sh builder`, a GitHub App you create once:

1. GitHub > Settings > Developer settings > GitHub Apps > New GitHub App. Homepage: the
   repo's URL. Untick "Active" under webhooks. "Only on this account".
2. Permissions: Contents read and write, Pull requests read and write, everything
   else "No access". **Never Workflows or Administration**: without Workflows the app
   can't edit the CI that judges its work.
3. Create it, copy the client ID, add a private key (it downloads a `.pem`), then
   "Install App" on the repos it works on. The number at the end of the install page's
   address is the installation ID.
4. Save `~/.config/agent-apps/builder.pem` and `~/.config/agent-apps/builder.env` with
   `CLIENT_ID=...` and `INSTALL_ID=...`, and `chmod 600` both. Optionally add
   `GIT_NAME=<app>[bot]` and `GIT_EMAIL=<id>+<app>[bot]@users.noreply.github.com` (the
   ID comes from `gh api "/users/<app>[bot]" --jq .id`) so agent commits show the app.

Until it exists, the loop pushes and opens PRs as you, and you can't approve your own
PRs, so keep the ruleset at 0 required approvals. Once it exists, require 1 approval
from code owners; `.github/CODEOWNERS` makes that you.

Keep your own `gh` login and SSH key away from unattended agents: run them in a
container that has neither, and keep the app keys out of it too.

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
[factory](https://github.com/addyosmani/factory), and the five skills come unchanged
from his [agent-skills](https://github.com/addyosmani/agent-skills); see `NOTICE.md`.
