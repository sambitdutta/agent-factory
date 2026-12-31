#!/usr/bin/env bash
# install.sh - copy one version of the agent-factory template into a project.
#
#   ./install.sh [options] <project-dir>
#
#   --version <tag>   the version to install (default: the newest tag)
#   --owner <user>    your GitHub username, for .github/CODEOWNERS (first install only)
#   --dry-run         show what would change and change nothing
#   --force           replace shared files even where the project edited them
#   --allow-dirty     install into a project that has uncommitted changes
#
# Shared files (template/shared/) belong to the template. An upgrade replaces them, and
# .factory/manifest keeps their checksums, so a file edited in the project is reported
# instead of overwritten. Starter files (template/starters/) are created once and then
# belong to the project: the charter, decisions, AGENTS.md, CLAUDE.md, checks.conf and
# CODEOWNERS. Upgrades never touch them.
#
# Install on a branch and open a PR; the result is a change like any other.

set -euo pipefail

SELF=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VERSION="" OWNER="" DRY=0 FORCE=0 DIRTY_OK=0 TARGET=""

usage() { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "error: $*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version) VERSION=${2:-}; shift 2 || die "--version needs a value" ;;
    --owner) OWNER=${2:-}; shift 2 || die "--owner needs a value" ;;
    --dry-run) DRY=1; shift ;;
    --force) FORCE=1; shift ;;
    --allow-dirty) DIRTY_OK=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option: $1 (see --help)" ;;
    *) [ -z "$TARGET" ] || die "give one project directory"; TARGET=$1; shift ;;
  esac
done
[ -n "$TARGET" ] || { usage; exit 2; }
[ -d "$TARGET" ] || die "no such directory: $TARGET"
TARGET=$(cd "$TARGET" && pwd -P)
[ "$TARGET" != "$(cd "$SELF" && pwd -P)" ] || die "the project can't be the template repo itself"
git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 || die "$TARGET is not a git repository"
if [ "$DRY" -eq 0 ] && [ "$DIRTY_OK" -eq 0 ] && [ -n "$(git -C "$TARGET" status --porcelain)" ]; then
  die "$TARGET has uncommitted changes. Commit or stash them, or pass --allow-dirty."
fi
case "$OWNER" in *[!A-Za-z0-9-]*) die "--owner must be a GitHub username" ;; esac

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'; }

# --- get the chosen version into a temporary folder ------------------------------------
SRC=$(mktemp -d "${TMPDIR:-/tmp}/agent-factory.XXXXXX")
trap 'rm -rf "$SRC"' EXIT
if [ "$VERSION" = WORKTREE ]; then
  # For testing the template itself: use the files as they are on disk.
  cp -Rp "$SELF/template" "$SRC/template"
  COMMIT="$(git -C "$SELF" rev-parse HEAD 2>/dev/null || echo none)"
  [ -z "$(git -C "$SELF" status --porcelain -- template 2>/dev/null)" ] || COMMIT="$COMMIT-dirty"
else
  if [ -z "$VERSION" ]; then
    VERSION=$(git -C "$SELF" describe --tags --abbrev=0 2>/dev/null) || die "no tagged version yet; pass --version"
  fi
  COMMIT=$(git -C "$SELF" rev-parse --verify --quiet "$VERSION^{commit}") || die "unknown version: $VERSION"
  git -C "$SELF" archive --format=tar "$COMMIT" template | tar -x -C "$SRC"
fi
[ -d "$SRC/template/shared" ] && [ -d "$SRC/template/starters" ] || die "$VERSION has no template/shared and template/starters"

list() { (cd "$1" && find . -type f | sed 's|^\./||' | LC_ALL=C sort); }
MANIFEST="$TARGET/.factory/manifest"
old_sha() { [ -f "$MANIFEST" ] && awk -v p="$1" '$2 == p { print $1; exit }' "$MANIFEST"; return 0; }

# --- plan --------------------------------------------------------------------------------
PLAN="$SRC/plan"; : > "$PLAN"
CONFLICTS=0
plan() { printf '%s %s\n' "$1" "$2" >> "$PLAN"; }

while IFS= read -r rel; do
  new=$(sha "$SRC/template/shared/$rel")
  dst="$TARGET/$rel"
  old=$(old_sha "$rel")
  if [ ! -e "$dst" ]; then plan create "$rel"
  elif [ "$(sha "$dst")" = "$new" ]; then plan same "$rel"
  elif [ -n "$old" ] && [ "$(sha "$dst")" = "$old" ]; then plan update "$rel"
  elif [ "$FORCE" -eq 1 ]; then plan replace "$rel"
  else plan conflict "$rel"; CONFLICTS=$((CONFLICTS + 1))
  fi
done < <(list "$SRC/template/shared")

if [ -f "$MANIFEST" ]; then
  while read -r old rel; do
    [ -f "$SRC/template/shared/$rel" ] && continue
    dst="$TARGET/$rel"
    [ -e "$dst" ] || continue
    if [ "$(sha "$dst")" = "$old" ] || [ "$FORCE" -eq 1 ]; then plan delete "$rel"
    else plan conflict-delete "$rel"; CONFLICTS=$((CONFLICTS + 1)); fi
  done < "$MANIFEST"
fi

NEED_OWNER=0
while IFS= read -r rel; do
  if [ -e "$TARGET/$rel" ]; then plan keep "$rel"
  else
    plan start "$rel"
    grep -q '{{OWNER}}' "$SRC/template/starters/$rel" && NEED_OWNER=1
  fi
done < <(list "$SRC/template/starters")

echo "agent-factory $VERSION ($COMMIT) -> $TARGET"
[ "$DRY" -eq 1 ] && echo "(dry run: nothing changes)"
echo
while read -r action rel; do
  case "$action" in
    same|keep) printf '  %-15s %s\n' "$action" "$rel" ;;
    conflict) printf '  %-15s %s  (edited in the project; --force replaces it)\n' "$action" "$rel" ;;
    conflict-delete) printf '  %-15s %s  (removed from the template but edited in the project)\n' "$action" "$rel" ;;
    *) printf '  %-15s %s\n' "$action" "$rel" ;;
  esac
done < "$PLAN"
echo

if [ "$CONFLICTS" -gt 0 ]; then
  die "$CONFLICTS shared file(s) were edited in the project. Move the change into the template, or rerun with --force."
fi
if [ "$NEED_OWNER" -eq 1 ] && [ -z "$OWNER" ]; then
  [ "$DRY" -eq 1 ] && echo "note: a real install needs --owner <github-user> for .github/CODEOWNERS"
  [ "$DRY" -eq 1 ] || die "pass --owner <github-user>; .github/CODEOWNERS needs it"
fi
[ "$DRY" -eq 1 ] && exit 0

# --- apply -------------------------------------------------------------------------------
PROJECT=$(basename "$TARGET")
while read -r action rel; do
  dst="$TARGET/$rel"
  case "$action" in
    create|update|replace)
      mkdir -p "$(dirname "$dst")"
      cp -p "$SRC/template/shared/$rel" "$dst"
      ;;
    delete)
      rm -f "$dst"
      rmdir -p "$(dirname "$dst")" 2>/dev/null || true
      ;;
    start)
      mkdir -p "$(dirname "$dst")"
      sed -e "s/{{PROJECT}}/$PROJECT/g" -e "s/{{OWNER}}/$OWNER/g" "$SRC/template/starters/$rel" > "$dst"
      if [ -x "$SRC/template/starters/$rel" ]; then chmod +x "$dst"; fi
      ;;
  esac
done < "$PLAN"

mkdir -p "$TARGET/.factory"
: > "$MANIFEST"
while IFS= read -r rel; do
  printf '%s  %s\n' "$(sha "$TARGET/$rel")" "$rel" >> "$MANIFEST"
done < <(list "$SRC/template/shared")
{
  echo "version: $VERSION"
  echo "commit: $COMMIT"
  echo "installed: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$TARGET/.factory/VERSION"

cat <<'EOF'
Installed. Next:

  1. Fill in docs/factory/CHARTER.md, then set CHARTER_STATUS: ready.
  2. Fill in AGENTS.md (under 200 lines) and .factory/checks.conf.
  3. Run scripts/check.sh full until it is green, then break something on purpose
     and check that it goes red.
  4. Commit on a branch and open a PR. Shared files changed only by this script;
     to change one, change the template and install a new version.
EOF
