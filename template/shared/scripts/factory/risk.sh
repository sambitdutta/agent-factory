#!/usr/bin/env bash
# risk.sh - decide a change's risk label from its files and size.
#
#   scripts/factory/risk.sh <base> <head> [--reviewer-text <text>]
#
# Prints two lines and exits 0:
#   RISK: level=medium lines=42 reasons=code:src/a.go
#   LABELS: risk:medium needs-human
#
#   high    a factory rule file or a charter PROTECTED path changed, an existing test
#           changed or was deleted, or more than HIGH_RISK_LINES lines changed
#   low     only docs, comments, whitespace or new tests, at most LOW_RISK_LINES lines,
#           and the reviewer approved (a "verdict: approve" line in --reviewer-text)
#   medium  everything else, including dependency files, new code and binary files
#
# The reviewer may raise the level ("risk: high" in its verdict) but never lower it.
# factory-risk.yml runs main's copy of this script on every PR, so a PR can't change
# its own rules.
# It only reads the diff; it never runs the change.

set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh
. "$HERE/lib.sh"

BASE=${1:-} HEAD=${2:-}
[ -n "$BASE" ] && [ -n "$HEAD" ] || { echo "usage: $0 <base> <head> [--reviewer-text <text>]" >&2; exit 2; }
shift 2
REVIEW=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --reviewer-text) REVIEW=${2:-}; shift 2 ;;
    *) echo "error: unknown option $1" >&2; exit 2 ;;
  esac
done

ROOT=$(factory_root) || { echo "error: not in a git repository" >&2; exit 2; }
cd "$ROOT" || exit 2
HIGH_LINES=$(charter_number HIGH_RISK_LINES 400)
LOW_LINES=$(charter_number LOW_RISK_LINES 100)
PROTECTED=$(charter_list PROTECTED 2>/dev/null) || PROTECTED=""
DOCS=$(charter_list DOCS_FILES 2>/dev/null) || DOCS=""
[ -n "$DOCS" ] || DOCS=$(printf '%s\n' "*.md" "*.txt" "*.rst" "*.adoc" "docs/*" "LICENSE*" "NOTICE*")

matches_list() { # PATH LIST
  local g
  while IFS= read -r g; do
    [ -n "$g" ] && path_matches "$1" "$g" && return 0
  done <<< "$2"
  return 1
}

# Comment markers by file extension. A file type that isn't listed has none, so any
# change to it counts as code.
comment_re() {
  case "$1" in
    *.go|*.js|*.jsx|*.ts|*.tsx|*.mjs|*.cjs|*.java|*.kt|*.kts|*.scala|*.swift|*.c|*.h|*.cc|*.cpp|*.hpp|*.cs|*.rs|*.proto|*.dart)
      echo '^[[:space:]]*//' ;;   # not /* */: a line starting with * may be code (*p = x)
    *.py|*.sh|*.bash|*.rb|*.pl|*.r|*.R|*.yaml|*.yml|*.toml|*.tf|*.mk|Makefile|Dockerfile|*.conf|*.cfg|*.ini)
      echo '^[[:space:]]*#' ;;
    *.sql|*.lua|*.hs) echo '^[[:space:]]*--' ;;
    *) echo '' ;;
  esac
}

# True if every changed line of PATH, ignoring whitespace, is blank or a comment.
comments_only() {
  local path=$1 re lines
  re=$(comment_re "$path")
  lines=$(git diff -w -U0 --no-color "$BASE...$HEAD" -- "$path" | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)' | cut -c2-)
  [ -z "$lines" ] && return 0                 # whitespace only
  [ -n "$re" ] || return 1
  printf '%s\n' "$lines" | grep -vE '^[[:space:]]*$' | grep -vqE "$re" && return 1
  return 0
}

LEVEL=low REASONS="" LINES=0
add() { REASONS="${REASONS}${REASONS:+,}$1"; }
raise() { # LEVEL
  case "$LEVEL:$1" in
    low:medium|low:high|medium:high) LEVEL=$1 ;;
  esac
}

git rev-parse --verify --quiet "$BASE^{commit}" >/dev/null || { echo "error: unknown base $BASE" >&2; exit 2; }
git rev-parse --verify --quiet "$HEAD^{commit}" >/dev/null || { echo "error: unknown head $HEAD" >&2; exit 2; }

# Sizes. Binary files show "-" and count as code.
while IFS=$'\t' read -r added deleted path; do
  [ -n "$path" ] || continue
  if [ "$added" = "-" ]; then raise medium; add "binary:$path"; continue; fi
  LINES=$((LINES + added + deleted))
done < <(git diff --numstat --no-renames "$BASE...$HEAD")
[ "$LINES" -gt "$HIGH_LINES" ] && { raise high; add "lines:$LINES>$HIGH_LINES"; }

NFILES=0
while IFS=$'\t' read -r status path; do
  [ -n "$path" ] || continue
  NFILES=$((NFILES + 1))
  if is_rule_file "$path"; then raise high; add "rule-file:$path"; continue; fi
  if [ -n "$PROTECTED" ] && matches_list "$path" "$PROTECTED"; then raise high; add "protected:$path"; continue; fi
  if is_test_file "$path"; then
    case "$status" in
      A) continue ;;                                    # a new test is fine
      *) raise high; add "test-changed:$path"; continue ;;
    esac
  fi
  matches_list "$path" "$DOCS" && continue
  if [ "$status" = M ] && comments_only "$path"; then continue; fi
  raise medium; add "code:$path"
done < <(git diff --name-status --no-renames "$BASE...$HEAD")

[ "$NFILES" -gt 0 ] || add "empty"
if [ "$LEVEL" = low ]; then
  if [ "$LINES" -gt "$LOW_LINES" ]; then raise medium; add "lines:$LINES>$LOW_LINES"; fi
fi
if [ "$LEVEL" = low ]; then
  if printf '%s\n' "$REVIEW" | grep -qE '^[[:space:]`]*verdict:[[:space:]]*approve'; then add "docs-comments-or-new-tests"
  else raise medium; add "no-reviewer-approval"; fi
fi

# The reviewer may raise the level, never lower it.
claimed=$(printf '%s\n' "$REVIEW" | sed -nE 's/^[[:space:]`]*risk:[[:space:]]*(low|medium|high).*/\1/p' | head -n 1)
case "$LEVEL:$claimed" in
  low:medium|low:high|medium:high) raise "$claimed"; add "reviewer-says-$claimed" ;;
esac

case "$LEVEL" in
  high) LABELS="risk:high needs-human" ;;
  medium) LABELS="risk:medium needs-human" ;;
  low) LABELS="risk:low agent-merge" ;;
esac
echo "RISK: level=$LEVEL lines=$LINES reasons=${REASONS:-none}"
echo "LABELS: $LABELS"
