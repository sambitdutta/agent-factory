# Charter

This file holds your judgment, written down before the work starts. Agents read it
before every task, and the scripts read the code blocks below. **Only you edit it.**
Agents can't: the hooks block them, and a PR that touches it is `risk:high`.

**Anything this charter doesn't cover means stop.** Silence is not permission.

To set the limits, answer three questions for this project:

1. How quickly would we notice a mistake?
2. How cleanly could we undo it?
3. What would prove the work is right?

Set the status to `ready` only after you have read every section. The loop script
won't start a task while it says `incomplete`.

```
CHARTER_STATUS: incomplete
```

## 1. How risky the project is

Keep one. It tells agents how careful to be, and the defaults below follow it.

| Risk | Means |
|---|---|
| `low` | A prototype or personal tool. Nobody depends on it yet. |
| `medium` | People use it, but a mistake is noticed fast and undone cleanly. |
| `high` | Others depend on it, or a mistake can leak data, lose data or cost money. |

```
PROJECT_RISK: <low | medium | high>
```

## 2. Protected paths

Code where a mistake is expensive: sign-in, payments, secrets, stored data formats,
public APIs, and the documents that define the work. Agents may change these paths
when a task names them, but every such PR is `risk:high` and you read it closely.

A `*` matches across folders: `src/auth/*` covers everything under `src/auth/`.

```
PROTECTED:
  - "docs/spec.md"
  - "docs/plan.md"
  - "docs/tasks.md"
  - "src/auth/*"
  - "**/migrations/*"
```

The factory's own rules are always protected, and agents can never edit them:
`.claude/`, `.factory/`, `.github/`, every `AGENTS.md` and `CLAUDE.md`, this charter,
`docs/factory/DECISIONS.md`, `scripts/check.sh` and `scripts/factory/`. An agent that
can rewrite its own rules has no rules.

## 3. Test files

These globs say which files are tests. The developer may not edit them, and a PR that
changes or deletes an existing test is `risk:high`. Adding a new test is fine.

Agents tend to rewrite a failing test to match broken code, and the result looks green.
That's why tests are written by the tester and only read by the developer.

```
TEST_FILES:
  - "*_test.go"
  - "*.test.*"
  - "*.spec.*"
  - "tests/*"
  - "testdata/*"
```

## 4. Where the work comes from

```
TASK_FILE: docs/tasks.md
TASK_ID: T[0-9]+(\.[0-9]+)*
```

Each task has a heading `### <ID> <title>` and lines that name the files it may
touch (`**Files:**`), the tasks that come first (`**Needs:**`), and how to tell it's
done (`**Acceptance:**`). Two open tasks never share a file.

Agents don't edit the task file to show progress. Git shows it: a branch
`task/<ID>` means the task is taken, a commit on main whose subject starts with
`<ID>:` means it's done, and `docs/factory/blocked/<ID>.md` on the task's branch means
it's stuck and waiting for you.

## 5. What agents may pick up

```
AGENTS_MAY:
  - Tasks from the task file whose acceptance criteria can be checked by a command
  - Tests for code that has none
  - Docs, comments and formatting fixes

NEEDS_YOU_FIRST:
  - A task whose acceptance criteria can't be checked by a command
  - New dependencies
  - Anything that changes a shared contract: API, stored data format, config, messages

NEVER:
  - Merging, on any risk level, until section 7 says otherwise
  - Editing this charter or any other factory rule file
  - Product decisions: whether a feature should exist at all
  - Anything this charter doesn't cover
```

## 6. Limits

```
MAX_ATTEMPTS: 8            # developer attempts per task
MAX_SAME_FAILURE: 3        # the same failure this many times in a row stops the task
BUDGET_USD_PER_TASK: 10    # model spend per task, all roles together
MAX_PRS_WAITING: 3         # start no task while more PRs than this wait for you
HIGH_RISK_LINES: 400       # a PR over this is risk:high; split it
LOW_RISK_LINES: 100        # a risk:low PR is at most this long
AGENT_PERMISSION_MODE: auto  # Claude Code permission mode for the loop's headless sessions
```

`auto` lets a classifier approve each action an agent takes. `dontAsk` is stricter:
agents may run only what `.claude/settings.json` allows. Hooks and deny rules apply in
every mode.

## 7. Who merges

```
AGENT_MERGE: off
```

`off`: you merge every PR. PRs still get risk labels, so you can note whether you
agree with each one. Turn this on only after you would have merged 30 `risk:low`
PRs in a row unchanged, and record that in `docs/factory/DECISIONS.md`. Even then,
agents only ever merge `risk:low`: docs, comments, formatting and new tests.

## 8. Stop and ask

An agent stops and hands the task back to you when any of these is true:

```
STOP_IF:
  - The checks failed the same way MAX_SAME_FAILURE times in a row
  - MAX_ATTEMPTS or BUDGET_USD_PER_TASK is used up
  - The task needs a file it doesn't list
  - The spec, the plan and the task disagree
  - The task is still unclear after one question
  - More than MAX_PRS_WAITING PRs wait for you
```

The last one matters most. The limit is how many decisions you can make, not how
many agents can run. When your queue is full, more output isn't progress.

## 9. Review this charter

Loosen a rule only with evidence, such as a run of PRs you merged unchanged, and
write it down in `docs/factory/DECISIONS.md`. Tighten a rule as soon as a mistake gets
through a check you trusted.

```
LAST_REVIEWED: <YYYY-MM-DD>
NEXT_REVIEW: <YYYY-MM-DD>
```
