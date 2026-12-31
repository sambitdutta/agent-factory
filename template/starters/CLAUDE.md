@AGENTS.md

## Claude Code

Claude Code reads only this file when it exists, so the line above imports
`AGENTS.md`. Put rules for every agent tool in `AGENTS.md`, and only Claude-specific
notes here.

- The four roles are in `.claude/agents/`: architect, tester, developer, reviewer.
- Hooks in `.claude/settings.json` block merges, force-pushes and edits to the
  factory's rule files, and run the checks. They are a second layer; the GitHub
  ruleset is the lock.
