#!/usr/bin/env bash
# Tests for scripts/factory/as-app.sh (with a throwaway key and a fake curl) and
# scripts/factory/bootstrap-github.sh (with the fake gh).
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

P=$(new_project)
APPS="$TMPROOT/apps"
FAKEBIN="$TMPROOT/bin"
mkdir -p "$APPS" "$FAKEBIN"
openssl genrsa -out "$APPS/builder.pem" 2048 2>/dev/null
openssl rsa -in "$APPS/builder.pem" -pubout -out "$TMPROOT/builder.pub" 2>/dev/null
printf 'CLIENT_ID=Iv1.testclient\nINSTALL_ID=4242\n' > "$APPS/builder.env"
chmod 600 "$APPS/builder.pem" "$APPS/builder.env"

# A fake curl: checks the request and the JWT's signature, then returns a token.
cat > "$FAKEBIN/curl" <<EOF
#!/usr/bin/env bash
url="" ; for a in "\$@"; do case "\$a" in http*) url=\$a ;; esac; done
headers=\$(cat)
echo "\$url" > "$TMPROOT/curl.url"
jwt=\$(printf '%s\n' "\$headers" | sed -n 's/^Authorization: Bearer //p')
b64d() { local s=\$(printf '%s' "\$1" | tr -- '-_' '+/'); while [ \$(( \${#s} % 4 )) -ne 0 ]; do s="\$s="; done; printf '%s' "\$s" | openssl base64 -d -A; }
printf '%s' "\${jwt%.*}" > "$TMPROOT/jwt.signed"
b64d "\${jwt##*.}" > "$TMPROOT/jwt.sig"
b64d "\$(printf '%s' "\$jwt" | cut -d. -f2)" > "$TMPROOT/jwt.claims"
openssl dgst -sha256 -verify "$TMPROOT/builder.pub" -signature "$TMPROOT/jwt.sig" "$TMPROOT/jwt.signed" > "$TMPROOT/jwt.verify" 2>&1
echo '{"token":"ghs_faketoken"}'
EOF
chmod +x "$FAKEBIN/curl"
asapp() { (cd "$P" && PATH="$FAKEBIN:$REPO/tests/fakes:$PATH" AGENT_APPS_DIR="$APPS" scripts/factory/as-app.sh "$@" 2>&1); }

it "as-app signs a valid JWT and runs the command with the installation token"
out=$(asapp builder sh -c 'echo "token=$GH_TOKEN"; git config --get-all credential.helper | tail -1; git config --get url.https://github.com/.insteadOf'); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "token=ghs_faketoken" "GH_TOKEN set"
assert_contains "$out" "!gh auth git-credential" "git uses gh's credential helper"
assert_contains "$out" "git@github.com:" "SSH remotes go over HTTPS"
assert_contains "$(cat "$TMPROOT/jwt.verify")" "Verified OK" "signature verifies with the app's public key"
assert_contains "$(cat "$TMPROOT/jwt.claims")" '"iss":"Iv1.testclient"' "issuer is the client ID"
assert_contains "$(cat "$TMPROOT/curl.url")" "/app/installations/4242/access_tokens" "installation URL"

it "as-app refuses keys others can read, and missing files"
chmod 644 "$APPS/builder.pem"
out=$(asapp builder true); rc=$?
assert_eq "$rc" 2 "exit code"
assert_contains "$out" "chmod 600" "says how to fix"
chmod 600 "$APPS/builder.pem"
out=$(asapp reviewer true); rc=$?
assert_eq "$rc" 2 "unknown app"
assert_contains "$out" "reviewer.env not found" "says which file"

it "bootstrap-github: dry run by default, --apply creates five labels"
export FAKE_DIR="$TMPROOT/gh"; mkdir -p "$FAKE_DIR"
out=$(cd "$P" && PATH="$REPO/tests/fakes:$PATH" scripts/factory/bootstrap-github.sh 2>&1); rc=$?
assert_eq "$rc" 0 "exit code"
assert_contains "$out" "would create label risk:high" "dry run"
[ -f "$FAKE_DIR/gh.log" ] && fail "the dry run called gh label create"
out=$(cd "$P" && PATH="$REPO/tests/fakes:$PATH" scripts/factory/bootstrap-github.sh --apply 2>&1); rc=$?
assert_eq "$rc" 0 "exit code"
assert_eq "$(grep -c '^ARGS: label create' "$FAKE_DIR/gh.log")" 5 "five labels"
assert_contains "$out" "Require review from Code Owners" "prints the ruleset steps"

it "factory-risk.yml runs the base branch's script and never checks out the PR"
w="$REPO/template/shared/.github/workflows/factory-risk.yml"
assert_contains "$(cat "$w")" "
  pull_request:
    types:" "runs on pull_request"
assert_not_contains "$(grep -v '^#' "$w")" "pull_request_target" "not pull_request_target: GitHub blocks it in public repos"
assert_contains "$(cat "$w")" "if: github.event.pull_request.head.repo.full_name == github.repository" "labels only same-repo PRs (forks get a read-only token)"
assert_contains "$(cat "$w")" "ref: \${{ github.event.pull_request.base.sha }}" "checks out the base"
assert_not_contains "$(cat "$w")" "head.ref" "never checks out the PR's branch"
assert_contains "$(cat "$w")" "BODY: \${{ github.event.pull_request.body }}" "untrusted text goes through env, not the script"
assert_eq "$(grep -c '\${{ github.event.pull_request.body }}' "$w")" 1 "the body appears only once, in env"

finish_tests
