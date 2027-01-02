# Changelog

Versions are git tags. `install.sh --version <tag>` installs one.

## v0.1.1 (2027-01-02)

- `factory-risk.yml` runs on `pull_request`, not `pull_request_target`. GitHub blocks
  `pull_request_target` in public repositories by default, so the workflow never
  started. It still checks out the base branch's `risk.sh` and charter. PRs from forks
  get the risk summary but no labels.

## v0.1.0 (2026-12-31)

The setup guide's steps 1–7 and its PR risk labels.

- `scripts/check.sh`: fast / full / deep checks from `.factory/checks.conf`; a missing
  check is a failure.
- Hooks: block merges, force-pushes, pushes to main, history rewrites and settings
  changes; keep agents out of the factory's rule files; developer can't edit tests;
  fast checks after edits; a developer can't stop while the full check is red.
- Roles: architect, tester, developer, reviewer. Five skills from
  addyosmani/agent-skills.
- `scripts/factory/task-status.sh` and `loop.sh`: task state from git; one task through
  tester, developer and reviewer with attempt, same-failure and budget limits.
- `scripts/factory/risk.sh` and `factory-risk.yml`: risk labels on every PR, from
  main's rules.
- `scripts/factory/as-app.sh`: push and open PRs as a GitHub App.
- Starters: charter, decisions, `AGENTS.md`, `CLAUDE.md`, `checks.conf`, `CODEOWNERS`.

Not yet: an orchestrator that runs several tasks at once (step 8) and evals (step 9).
