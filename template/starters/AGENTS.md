# {{PROJECT}}

<One paragraph: what this is, and who depends on it.>

Keep this file under 200 lines. Agents read all of it every session, so it holds only
what the code can't show: odd commands, traps, and the reasons behind choices.
Procedures go in skills (`.claude/skills/`), and rules for one folder go in an
`AGENTS.md` inside that folder.

## Commands

```bash
scripts/check.sh fast      # while working
scripts/check.sh full      # before saying done, and before every PR
scripts/check.sh deep      # for changes to protected paths
<other commands an agent can't guess>
```

## Traps

<Things that look wrong but are on purpose, and things that break in non-obvious
ways. One line each, with the reason.>

## How work happens here

- The charter (`docs/factory/CHARTER.md`) decides what you may pick up and when you
  must stop. If it doesn't cover something, stop and ask.
- Work comes from the task file named in the charter. Read your task's entry and only
  the sections it points to.
- Branch `task/<ID>`. Every commit subject starts with `<ID>: `.
- Change only the files your task lists. If you need another one, stop and say so.
- Don't edit the task file to show progress; git shows it.
- Never edit the factory's rule files: `.claude/`, `.factory/`, `.github/`, any
  `AGENTS.md` or `CLAUDE.md`, `docs/factory/`, `scripts/check.sh`, `scripts/factory/`.
- Never merge, push to main, force-push or rewrite history.
- Before you say done, run `scripts/check.sh full` and quote its last line, the
  `CHECK:` line, exactly as printed.
