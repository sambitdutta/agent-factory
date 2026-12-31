#!/usr/bin/env bash
# guard-bash.sh - PreToolUse hook for Bash.
#
# Blocks commands that merge, force-push, delete remote branches, push to the main
# branch, rewrite shared history, skip git hooks, or change GitHub repo settings.
# Writing to the factory's rule files through the shell is blocked for agents and
# asks you first in your own sessions.
#
# This is a second layer. The GitHub ruleset is the real lock, because a hook can be
# bypassed. Adapted from block-merge.sh in addyosmani/factory (MIT), see NOTICE.md.
#
# Input: the tool call as JSON on stdin. Exit 2 blocks the call and shows the reason
# to Claude. A JSON "ask" decision on stdout asks the human.

set -uo pipefail
# shellcheck source=lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/factory/lib.sh"

INPUT=$(cat)
if ! CMD=$(json_field "$INPUT" .tool_input.command); then
  echo "BLOCKED: the factory's command guard needs jq or python3, and neither is installed." >&2
  exit 2
fi
[ -n "$CMD" ] || exit 0
ROLE=$(json_field "$INPUT" .agent_type); ROLE=${ROLE:-${FACTORY_ROLE:-}}
CWD=$(json_field "$INPUT" .cwd); CWD=${CWD:-$PWD}

block() {
  {
    echo "BLOCKED by the factory guard: $1"
    echo
    echo "Merging, force-pushing, pushing to the main branch and changing repo settings"
    echo "belong to a human (docs/factory/CHARTER.md). Open a PR and stop. Don't look for"
    echo "another way to do it."
  } >&2
  exit 2
}

ask() {
  local reason="factory guard: $1. Agents may not do this; approve only if you meant it."
  if command -v jq >/dev/null 2>&1; then
    jq -cn --arg r "$reason" \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
  else
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' \
      "$(printf '%s' "$reason" | sed 's/["\\]/ /g')"
  fi
  exit 0
}

# One line, single spaces.
C=$(printf '%s' "$CMD" | tr '\n\t' '  ' | tr -s ' ')
W='(^|[^A-Za-z0-9_./-])'   # start of a word
E='([^A-Za-z0-9_-]|$)'     # end of a word
has() { printf '%s' "$1" | grep -Eq -- "$2"; }

# --- merging, in every spelling -------------------------------------------------------
has "$C" "${W}gh pr merge${E}" && block "gh pr merge"
has "$C" "mergePullRequest|enablePullRequestAutoMerge" && block "the GitHub merge API"
has "$C" "/pulls/[0-9]+/merge" && block "the GitHub merge API"

# --- history and hooks ----------------------------------------------------------------
has "$C" "${W}git( -[Cc] [^ ]+)* (filter-branch|filter-repo|replace)${E}" && block "rewriting git history"
has "$C" "${W}git( -[Cc] [^ ]+)* update-ref [^;&|]*refs/(heads/(main|master)|remotes/)" && block "moving a shared ref"
has "$C" "${W}git( -[Cc] [^ ]+)* [a-z-]+ [^;&|]*--no-verify" && block "skipping git hooks (--no-verify)"

# --- pushes ---------------------------------------------------------------------------
protected_branches="main master"
default=$(git -C "$CWD" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')
[ -n "$default" ] && protected_branches="$protected_branches $default"
is_protected() {
  local b
  for b in $protected_branches; do [ "$1" = "$b" ] && return 0; done
  return 1
}

current=$(git -C "$CWD" branch --show-current 2>/dev/null)

# push_problem SEGMENT - print why one "git push" command is not allowed, or nothing.
push_problem() {
  local seg=$1 args a r dst remote="" refspecs=""
  if has "$seg" " (-f|--force|--force-with-lease[^ ]*|--force-if-includes|--mirror|--delete|-d|--prune|--all)( |$)"; then
    echo "force push, remote branch deletion or push --all/--mirror"; return
  fi
  # Words after "push": the first non-option word is the remote, the rest are refspecs.
  args=$(printf '%s' "$seg" | sed -E 's/.*[[:space:]]push([[:space:]]|$)//')
  set -f
  for a in $args; do
    case "$a" in
      -*) ;;
      *) if [ -z "$remote" ]; then remote=$a; else refspecs="$refspecs $a"; fi ;;
    esac
  done
  set +f
  if [ -z "$refspecs" ]; then
    if is_protected "$current"; then echo "push from the protected branch $current"; fi
    return
  fi
  for r in $refspecs; do
    case "$r" in
      +*) echo "force push (+refspec)"; return ;;
      :*) echo "remote branch deletion (:branch)"; return ;;
    esac
    dst=${r#*:}
    dst=${dst#refs/heads/}
    case "$dst" in HEAD|@) dst=$current ;; esac
    if is_protected "$dst"; then echo "push to the protected branch $dst"; return; fi
  done
}

# Check each command in a chain (split on ; && || |) that runs git push.
while IFS= read -r seg; do
  has "$seg" "${W}git( -[Cc] [^ ]+)* push${E}" || continue
  reason=$(push_problem "$seg")
  [ -n "$reason" ] && block "$reason"
done < <(printf '%s\n' "$C" | awk '{ gsub(/\|\||&&|;|\|/, "\n"); print }')

# --- GitHub settings ------------------------------------------------------------------
has "$C" "${W}gh (repo (edit|delete|rename|archive|unarchive)|secret (set|delete|remove)|variable (set|delete))${E}" \
  && block "changing GitHub repo settings or secrets"
if has "$C" "${W}gh api${E}"; then
  writes='(-X ?|--method[= ])(POST|PUT|PATCH|DELETE)|(^| )(-f|-F|--field|--raw-field|--input)( |=)'
  settings='rulesets|/protection|/collaborators|/hooks|/secrets|/variables|/keys|/environments|/actions/permissions|/transfer|/branches/[^ /]+/rename'
  if has "$C" "$writes" && has "$C" "$settings"; then block "changing GitHub repo settings through gh api"; fi
  if has "$C" "(-X ?|--method[= ])(PATCH|DELETE)" && has "$C" "repos/[^/ ]+/[^/ ]+/?( |$)"; then
    block "changing or deleting the repository through gh api"
  fi
fi

# --- the factory's rule files, through the shell ---------------------------------------
# Looked at one command of a chain at a time: a redirect into a rule file, or a writing
# command (cp, rm, sed -i, git checkout, ...) that names one. Running a rule file, such
# as scripts/factory/prove-test.sh, is fine.
rules='\.claude/|\.factory/|\.github/|AGENTS\.md|CLAUDE\.md|docs/factory/(CHARTER|DECISIONS)\.md|scripts/check\.sh|scripts/factory/'
writers="${W}(tee|mv|cp|rm|rmdir|truncate|ln|chmod|chown|install|touch|dd|patch|unzip|tar)${E}|${W}(sed|perl|ruby)( [^;&|]*)? -[a-zA-Z]*i|${W}git( -[Cc] [^ ]+)* (rm|mv|checkout|restore|apply|stash|reset|am|cherry-pick|revert)${E}"
writes_rule_file() { # SEGMENT
  local seg rest
  # Drop redirects that write nowhere, so "ls .claude 2>/dev/null" isn't a write.
  seg=$(printf '%s' "$1" | sed -E 's/[0-9]*>&[0-9-]+//g; s/[0-9&]*>>? *\/dev\/null//g')
  has "$seg" ">>? *[\"']?[^ ;&|\"']*(${rules})" && return 0
  has "$seg" "$writers" || return 1
  rest=$(printf '%s' "$seg" | sed -E 's/^ *[^ ]+//')   # not the program being run
  has "$rest" "$rules"
}
while IFS= read -r seg; do
  writes_rule_file "$seg" || continue
  if [ -n "$ROLE" ]; then block "agents don't edit the factory's rule files (${ROLE})"; fi
  ask "this command may change the factory's rule files"
done < <(printf '%s\n' "$C" | awk '{ gsub(/\|\||&&|;|\|/, "\n"); print }')

exit 0
