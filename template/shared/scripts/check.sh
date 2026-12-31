#!/usr/bin/env bash
# check.sh - the project's one check command.
#
#   scripts/check.sh fast    while working: quick checks such as format, vet and lint
#   scripts/check.sh full    before every PR: fast + tests          (the default)
#   scripts/check.sh deep    risky changes: full + slow checks such as security scans
#   scripts/check.sh --list  show the configured checks
#
# The checks live in .factory/checks.conf, one per line:
#
#   <level> <name> <command...>        e.g.   full  test  go test -race ./...
#
# A level includes the levels below it (fast < full < deep). Put "no-output" before a
# command that must print nothing, such as "gofmt -l .".
#
# A missing check is a failure, never a pass: no checks for the level, a command that
# is not installed, or a line that can't be read all give MISCONFIGURED.
#
# Exit 0 = GREEN, 1 = RED (a check failed), 2 = MISCONFIGURED.
# The last line is for machines. Quote it verbatim; never restate it:
#   CHECK: level=full status=RED passed=3 failed=1 failing=test missing=none

set -uo pipefail

usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; }

LEVEL=full
LIST=0
case "${1:-full}" in
  fast|full|deep) LEVEL=${1:-full} ;;
  --list) LIST=1 ;;
  -h|--help) usage; exit 0 ;;
  *)
    echo "error: level must be fast, full or deep (got: $1)" >&2
    echo "CHECK: level=$1 status=MISCONFIGURED passed=0 failed=0 failing=none missing=bad-level"
    exit 2
    ;;
esac

ROOT=${FACTORY_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || (cd "$(dirname "$0")/.." && pwd))}
cd "$ROOT" || exit 2
CONF=${FACTORY_CHECKS:-.factory/checks.conf}

rank() { case "$1" in fast) echo 1 ;; full) echo 2 ;; deep) echo 3 ;; *) echo 0 ;; esac; }

if [ -t 1 ]; then RED=$'\033[31m' GREEN=$'\033[32m' DIM=$'\033[2m' OFF=$'\033[0m'
else RED='' GREEN='' DIM='' OFF=''; fi

PASSED=0 FAILED=0 FAILING="" MISSING=""
add_missing() { MISSING="${MISSING}${MISSING:+,}$1"; }

finish() {
  local status=GREEN code=0
  if [ -n "$MISSING" ]; then status=MISCONFIGURED code=2
  elif [ "$FAILED" -gt 0 ]; then status=RED code=1; fi
  echo
  case "$status" in
    GREEN) echo "${GREEN}checks GREEN ($PASSED passed)${OFF}" ;;
    RED) echo "${RED}checks RED ($FAILED failed: $FAILING)${OFF}" ;;
    MISCONFIGURED) echo "${RED}checks MISCONFIGURED (missing: $MISSING)${OFF}" ;;
  esac
  printf 'CHECK: level=%s status=%s passed=%d failed=%d failing=%s missing=%s\n' \
    "$LEVEL" "$status" "$PASSED" "$FAILED" "${FAILING:-none}" "${MISSING:-none}"
  exit "$code"
}

if [ ! -f "$CONF" ]; then
  echo "error: $CONF not found. List this project's checks there (see the header of $0)." >&2
  add_missing "no-$CONF"
  finish
fi

# Read the config: keep the lines at or below the requested level.
NAMES=() CMDS=()
lineno=0
while IFS= read -r line || [ -n "$line" ]; do
  lineno=$((lineno + 1))
  line=${line%$'\r'}
  case "$line" in ''|'#'*|[[:space:]]'#'*) continue ;; esac
  set -f  # split the words, but don't expand globs such as *.sh
  # shellcheck disable=SC2086
  set -- $line
  set +f
  lvl=${1:-} name=${2:-}
  if [ "$#" -lt 3 ] || [ "$(rank "$lvl")" -eq 0 ] || ! [[ $name =~ ^[A-Za-z0-9_.-]+$ ]]; then
    echo "error: $CONF line $lineno: expected '<fast|full|deep> <name> <command...>'" >&2
    add_missing "bad-line-$lineno"
    continue
  fi
  cmd=$(printf '%s\n' "$line" | sed -E 's/^[[:space:]]*[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+//')
  if [ "$LIST" -eq 1 ]; then printf '%-5s %-14s %s\n' "$lvl" "$name" "$cmd"; continue; fi
  [ "$(rank "$lvl")" -le "$(rank "$LEVEL")" ] || continue
  NAMES+=("$name") CMDS+=("$cmd")
done < "$CONF"

[ "$LIST" -eq 1 ] && exit 0

if [ "${#NAMES[@]}" -eq 0 ]; then
  echo "error: $CONF has no checks at level $LEVEL or below." >&2
  add_missing "no-$LEVEL-checks"
  finish
fi

LOGDIR=$(mktemp -d "${TMPDIR:-/tmp}/factory-check.XXXXXX")
KEEP_LOGS=0
trap '[ "$KEEP_LOGS" -eq 1 ] || rm -rf "$LOGDIR"' EXIT

echo "checks: level=$LEVEL root=$ROOT"
i=0
while [ "$i" -lt "${#NAMES[@]}" ]; do
  name=${NAMES[$i]} cmd=${CMDS[$i]}
  i=$((i + 1))
  log="$LOGDIR/$name.log"
  quiet=0
  run=$cmd
  case "$cmd" in "no-output "*) quiet=1; run=${cmd#no-output } ;; esac
  tool=$(printf '%s\n' "$run" | awk '{print $1}')
  if ! command -v "$tool" >/dev/null 2>&1 && [ ! -x "$tool" ]; then
    echo "${RED}MISSING${OFF} $name: '$tool' is not installed"
    add_missing "$name"
    continue
  fi
  start=$SECONDS
  if [ "$quiet" -eq 1 ]; then
    out=$(bash -c "$run" 2>"$log.err")
    rc=$?
    { cat "$log.err"; printf '%s' "$out"; } > "$log"
    if [ "$rc" -eq 0 ] && [ -n "$out" ]; then
      rc=1
      printf '\n(no-output check: the command printed the lines above)\n' >> "$log"
    fi
  else
    bash -c "$run" > "$log" 2>&1
    rc=$?
  fi
  took=$((SECONDS - start))
  if [ "$rc" -eq 0 ]; then
    echo "${GREEN}PASS${OFF}    $name ${DIM}(${took}s)${OFF}"
    PASSED=$((PASSED + 1))
  elif [ "$rc" -eq 127 ]; then
    echo "${RED}MISSING${OFF} $name: a command it runs is not installed"
    tail -n 5 "$log" | sed 's/^/        /'
    add_missing "$name"
    KEEP_LOGS=1
  else
    echo "${RED}FAIL${OFF}    $name (exit $rc, ${took}s). Last lines:"
    tail -n 40 "$log" | sed 's/^/        /'
    echo "        full log: $log"
    FAILED=$((FAILED + 1))
    FAILING="${FAILING}${FAILING:+,}$name"
    KEEP_LOGS=1
  fi
done

finish
