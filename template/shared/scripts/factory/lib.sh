# lib.sh - helpers shared by the agent-factory scripts and hooks. Source it; don't run it.
# Works with bash 3.2 (macOS) and later.
# shellcheck shell=bash

# The factory's own rules. Agents never edit these, whatever the charter says: an agent
# that can rewrite its own rules has no rules. A '*' matches across folders.
FACTORY_RULE_FILES=(
  ".claude/*"
  ".factory/*"
  ".github/*"
  "AGENTS.md" "*/AGENTS.md"
  "CLAUDE.md" "*/CLAUDE.md"
  "docs/factory/CHARTER.md"
  "docs/factory/DECISIONS.md"
  "scripts/check.sh"
  "scripts/factory/*"
)

# Used when the charter has no TEST_FILES list.
FACTORY_DEFAULT_TEST_FILES=(
  "*_test.go" "*.test.*" "*.spec.*" "*_test.py" "*/test_*.py" "test_*.py"
  "test/*" "tests/*" "*/test/*" "*/tests/*" "*/__tests__/*" "testdata/*" "*/testdata/*"
)

FACTORY_CHARTER=docs/factory/CHARTER.md

# factory_root [dir] - the project root: the git top level of dir (default: current dir).
factory_root() {
  git -C "${1:-.}" rev-parse --show-toplevel 2>/dev/null
}

# charter_value KEY [file] - print the value of "KEY: value" inside the charter's code blocks.
charter_value() {
  local key=$1 file=${2:-$FACTORY_CHARTER}
  [ -f "$file" ] || return 1
  awk -v k="$key" '
    /^```/ { inblock = !inblock; next }
    inblock && index($0, k ":") == 1 {
      v = substr($0, length(k) + 2)
      sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+#.*$/, "", v); sub(/[[:space:]]+$/, "", v)
      gsub(/^"|"$/, "", v)
      print v; found = 1; exit
    }
    END { exit found ? 0 : 1 }' "$file"
}

# charter_list KEY [file] - print one item per line from a list inside the charter's code blocks:
#   KEY:
#     - "item"
charter_list() {
  local key=$1 file=${2:-$FACTORY_CHARTER}
  [ -f "$file" ] || return 1
  awk -v k="$key" '
    /^```/ { inblock = !inblock; inlist = 0; next }
    !inblock { next }
    $0 == k ":" { inlist = 1; found = 1; next }
    inlist && /^[[:space:]]*-[[:space:]]/ {
      s = $0
      sub(/^[[:space:]]*-[[:space:]]*/, "", s); sub(/[[:space:]]+#.*$/, "", s); sub(/[[:space:]]+$/, "", s)
      gsub(/^"|"$/, "", s)
      print s; next
    }
    inlist && /^[[:space:]]*(#.*)?$/ { next }
    inlist { inlist = 0 }
    END { exit found ? 0 : 1 }' "$file"
}

# charter_number KEY DEFAULT [file] - a whole number from the charter, or DEFAULT.
charter_number() {
  local v
  v=$(charter_value "$1" "${3:-$FACTORY_CHARTER}" 2>/dev/null) || v=""
  case "$v" in ''|*[!0-9]*) echo "$2" ;; *) echo "$v" ;; esac
}

# path_matches PATH GLOB... - true if PATH (relative to the root) matches any GLOB.
# '*' and '**' both match across folders; a leading '**/' also matches at the top level.
path_matches() {
  local path=$1 g; shift
  # shellcheck disable=SC2053  # the right side of == is a pattern on purpose
  for g in "$@"; do
    [ -n "$g" ] || continue
    [[ $path == $g ]] && return 0
    case "$g" in
      '**/'*) [[ $path == ${g#\*\*/} ]] && return 0 ;;
    esac
  done
  return 1
}

# is_rule_file PATH - one of the factory's own rule files.
is_rule_file() {
  path_matches "$1" "${FACTORY_RULE_FILES[@]}"
}

# test_globs [charter] - the charter's TEST_FILES, or the defaults.
test_globs() {
  local out
  out=$(charter_list TEST_FILES "${1:-$FACTORY_CHARTER}" 2>/dev/null) || out=""
  if [ -n "$out" ]; then printf '%s\n' "$out"; else printf '%s\n' "${FACTORY_DEFAULT_TEST_FILES[@]}"; fi
}

# is_test_file PATH [charter]
is_test_file() {
  local g
  while IFS= read -r g; do
    path_matches "$1" "$g" && return 0
  done < <(test_globs "${2:-$FACTORY_CHARTER}")
  return 1
}

# sha256_of FILE - print the file's SHA-256.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

# json_field JSON PATH - read one string field (jq syntax, e.g. .tool_input.command).
# Prints nothing if the field is missing. Fails if neither jq nor python3 is available.
json_field() {
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$1" | jq -r "$2 // empty" 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    printf '%s' "$1" | python3 -I -c '
import json, sys
v = json.load(sys.stdin)
for k in sys.argv[1].lstrip(".").split("."):
    v = v.get(k) if isinstance(v, dict) else None
print("" if v is None else (str(v).lower() if isinstance(v, bool) else v), end="")' "$2"
  else
    return 1
  fi
}
