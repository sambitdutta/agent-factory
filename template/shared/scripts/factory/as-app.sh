#!/usr/bin/env bash
# as-app.sh - run one command as a GitHub App, such as the builder.
#
#   scripts/factory/as-app.sh <app> <command...>
#   scripts/factory/as-app.sh builder git push origin task/T1.5
#   scripts/factory/as-app.sh builder gh pr create --fill --head task/T1.5
#
# Reads $AGENT_APPS_DIR/<app>.env (default ~/.config/agent-apps) with two lines,
# CLIENT_ID=... and INSTALL_ID=..., and the app's private key <app>.pem next to it.
# Both must be chmod 600 and never in a repo. It signs a short JWT with the key, swaps
# it for an installation token (valid one hour), and runs the command with that token:
# gh uses GH_TOKEN, and git pushes over HTTPS through gh's credential helper.
#
# Optional lines in <app>.env: GIT_NAME and GIT_EMAIL, which loop.sh uses as the author
# of agent commits (for example yourname-builder[bot] and
# <id>+yourname-builder[bot]@users.noreply.github.com).
#
# From the setup guide's "Use the apps from the orchestrator"; checks added.

set -euo pipefail
dir=${AGENT_APPS_DIR:-$HOME/.config/agent-apps}
app=${1:-}
[ "$#" -ge 2 ] || { echo "usage: $0 <app> <command...>" >&2; exit 2; }
shift
[[ $app =~ ^[a-z0-9-]+$ ]] || { echo "error: app name must be lowercase letters, digits and -" >&2; exit 2; }
for f in "$dir/$app.env" "$dir/$app.pem"; do
  [ -f "$f" ] || { echo "error: $f not found" >&2; exit 2; }
  case "$(ls -l "$f" | cut -c5-10)" in
    ------) ;;
    *) echo "error: $f must be readable by you only (chmod 600 $f)" >&2; exit 2 ;;
  esac
done
for tool in openssl curl jq gh; do
  command -v "$tool" >/dev/null 2>&1 || { echo "error: $tool is not installed" >&2; exit 2; }
done

CLIENT_ID="" INSTALL_ID=""
# shellcheck disable=SC1090
. "$dir/$app.env"
[ -n "$CLIENT_ID" ] && [[ $INSTALL_ID =~ ^[0-9]+$ ]] || { echo "error: $dir/$app.env needs CLIENT_ID and a numeric INSTALL_ID" >&2; exit 2; }

b64() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
now=$(date +%s)
claims=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$CLIENT_ID")
jwt=$(printf '{"alg":"RS256","typ":"JWT"}' | b64).$(printf %s "$claims" | b64)
jwt=$jwt.$(printf %s "$jwt" | openssl dgst -sha256 -sign "$dir/$app.pem" | b64)

GH_TOKEN=$(curl -fsS -X POST -H @- \
  "${GITHUB_API_URL:-https://api.github.com}/app/installations/$INSTALL_ID/access_tokens" \
  <<< "Authorization: Bearer $jwt
Accept: application/vnd.github+json" | jq -er .token) \
  || { echo "error: GitHub refused the $app app's token request" >&2; exit 1; }

# The token, for gh; and for git: forget other credential helpers, use gh's, and send
# SSH remotes over HTTPS so the token is used.
unset GITHUB_TOKEN
export GH_TOKEN GIT_CONFIG_COUNT=3
export GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=
export GIT_CONFIG_KEY_1=credential.helper GIT_CONFIG_VALUE_1='!gh auth git-credential'
export GIT_CONFIG_KEY_2=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_2=git@github.com:
exec "$@"
