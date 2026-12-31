# Factory decisions

Why the factory is set up the way it is in this project. Only you edit this file.
Agents can read what the code does, but the reason behind a choice is the one thing
they can only make up, so write it down here.

Newest first. Copy the template for each change.

---

## Template

### YYYY-MM-DD: <what changed>

- **Change:** <the rule, before and after>
- **Evidence:** <the run of results. "23 docs PRs over 6 weeks, all merged unchanged"
  is evidence. "It seemed fine" is not.>
- **Risk accepted:** <what this makes more likely>
- **Revisit if:** <what would make you reverse it>

---

## Starting rules

### Agents don't merge

- **Change:** you merge every PR (charter section 7, `AGENT_MERGE: off`).
- **Evidence:** none yet. Agent merging has to be earned.
- **Risk accepted:** your review time limits how fast work lands.
- **Revisit if:** you would have merged 30 `risk:low` PRs in a row unchanged.

### The writer never judges the work

- **Change:** the reviewer is a separate agent with a fresh context. It reruns the
  checks itself and proves each new test fails without the fix.
- **Evidence:** agents grade their own work too kindly.
- **Risk accepted:** about twice the model spend per task.
- **Revisit if:** never. Tune the reviewer instead.

### The developer doesn't touch tests

- **Change:** the tester writes the tests; the developer may not edit them, and a PR
  that changes an existing test is `risk:high`.
- **Evidence:** agents rewrite assertions to match broken code, and the suite turns
  green.
- **Risk accepted:** a wrong test needs you to fix it.
- **Revisit if:** never, while the checks depend on the tests.
