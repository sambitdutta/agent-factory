#!/usr/bin/env bash
# bootstrap-github.sh - create the risk labels, and print the ruleset changes to make.
#
#   scripts/factory/bootstrap-github.sh            show what it would do
#   scripts/factory/bootstrap-github.sh --apply    create or update the labels
#
# It never changes the ruleset. Ruleset changes decide who can merge, so you make them
# yourself in Settings > Rules > Rulesets; this prints which ones.

set -uo pipefail
APPLY=0
case "${1:-}" in
  --apply) APPLY=1 ;;
  '') ;;
  -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "error: unknown option $1" >&2; exit 2 ;;
esac
command -v gh >/dev/null 2>&1 || { echo "error: gh is not installed" >&2; exit 2; }
repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner) || { echo "error: not a GitHub repository" >&2; exit 2; }

labels=(
  "risk:high|b60205|Touches a protected path or tests, or is over the line limit"
  "risk:medium|fbca04|Changes what the code does"
  "risk:low|0e8a16|Docs, comments, formatting or new tests only"
  "needs-human|d93f0b|A person reads and merges this"
  "agent-merge|1d76db|An agent may merge this, once the charter allows it"
)

echo "repository: $repo"
for l in "${labels[@]}"; do
  IFS='|' read -r name color desc <<< "$l"
  if [ "$APPLY" -eq 1 ]; then
    gh label create "$name" --repo "$repo" --color "$color" --description "$desc" --force >/dev/null \
      && echo "  label   $name" || { echo "error: couldn't create label $name" >&2; exit 1; }
  else
    echo "  would create label $name ($desc)"
  fi
done

cat <<'EOF'

Ruleset changes to make yourself ("Protect main", Settings > Rules > Rulesets):

  Now:
    - Require status checks to pass: add "risk" (from factory-risk.yml) and your
      CI job that runs scripts/check.sh.

  Once the builder GitHub App exists (until then your agents' PRs open as you,
  and you can't approve your own PR):
    - Require a pull request: 1 approval, "Require review from Code Owners",
      "Dismiss stale pull request approvals when new commits are pushed".
    - Bypass list: Repository admin, "For pull requests only", for PRs you open.

  Only at the guide's step 11, if the charter turns on AGENT_MERGE:
    - Replace the approval and code owner rules with two required checks: "risk"
      from GitHub Actions only, and "agent-review" from the reviewer app only.
EOF
[ "$APPLY" -eq 1 ] || echo "(dry run: rerun with --apply to create the labels)"
