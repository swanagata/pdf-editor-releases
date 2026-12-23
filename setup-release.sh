#!/usr/bin/env bash
# Stores what .github/workflows/release.yml needs, once, from the Mac that has the signing keys:
# a read-only deploy key for the private source, the Developer ID certificate, the App Store
# Connect API key and the updater key. They go to GitHub as encrypted secrets of this repository's
# "release" environment, which only the main branch can use. Nothing is printed or left on disk.
#
#   bash setup-release.sh [path to .env.release]
#
# Needs the GitHub CLI, signed in as an admin of both repositories. Safe to run again.
set -euo pipefail

REPO=swanagata/pdf-editor-releases
SOURCE=swanagata/pdf-editor
KEY_TITLE="pdf-editor-releases builds (read-only)"

fail() { echo "✗ $*" >&2; exit 1; }
ask() { local v; read -r -p "$1: " v </dev/tty; printf '%s' "$v"; }
ask_hidden() { local v; read -r -s -p "$1 (hidden): " v </dev/tty; echo >/dev/tty; printf '%s' "$v"; }
# A path as typed, pasted or dragged into Terminal: no quotes, "\ " or ~.
clean_path() { local p=$1; p=${p%"${p##*[![:space:]]}"}; p=${p#[\'\"]}; p=${p%[\'\"]}; p=${p//\\ / }; printf '%s' "${p/#\~/$HOME}"; }
# On stdin, so the value never shows in the process list.
put() { [ -n "$2" ] || fail "$1 is empty."; printf '%s' "$2" | gh secret set "$1" --env release --repo "$REPO" >/dev/null; echo "✓ $1"; }

command -v gh >/dev/null || fail "Install the GitHub CLI first: brew install gh"
gh auth status --hostname github.com >/dev/null 2>&1 || fail "Sign in first: gh auth login"
for r in "$REPO" "$SOURCE"; do
  [ "$(gh api "repos/$r" --jq .permissions.admin)" = true ] || fail "You need admin access to $r."
done

ENV_FILE=$(clean_path "${1:-.env.release}")
if [ -f "$ENV_FILE" ]; then
  echo "Reading $ENV_FILE"
  set -a; . "$ENV_FILE"; set +a
elif [ $# -gt 0 ]; then
  fail "No $ENV_FILE."
else
  echo "No .env.release here, so this asks for everything."
fi

# Everything is collected and checked first, so a mistake changes nothing on GitHub.
P12=$(clean_path "$(ask "Developer ID Application certificate, the .p12 file")")
[ -f "$P12" ] || fail "No file at $P12. Export it from Keychain Access > My Certificates."
P12_PASSWORD=$(ask_hidden "The .p12's password")
IDENTITY=$(P12_PASSWORD="$P12_PASSWORD" /usr/bin/openssl pkcs12 -in "$P12" -passin env:P12_PASSWORD -nokeys -clcerts 2>/dev/null \
  | /usr/bin/openssl x509 -noout -subject -nameopt multiline 2>/dev/null | sed -n 's/^ *commonName *= //p') || true
case "$IDENTITY" in
  "Developer ID Application: "*) echo "  $IDENTITY" ;;
  "") fail "Couldn't open the .p12: wrong password, or not a certificate." ;;
  *) fail "That is \"$IDENTITY\", not a Developer ID Application certificate." ;;
esac

ISSUER=${APPLE_API_ISSUER:-}; [ -n "$ISSUER" ] || ISSUER=$(ask "App Store Connect issuer ID")
KEY_ID=${APPLE_API_KEY:-}; [ -n "$KEY_ID" ] || KEY_ID=$(ask "App Store Connect key ID")
P8=${APPLE_API_KEY_PATH:-}; [ -n "$P8" ] || P8=$(ask "The key's file, AuthKey_$KEY_ID.p8")
P8=$(clean_path "$P8"); [ -f "$P8" ] || fail "No file at $P8."
grep -q "BEGIN PRIVATE KEY" "$P8" || fail "$P8 isn't an App Store Connect key."

UPDATER=${TAURI_SIGNING_PRIVATE_KEY:-}
[ -n "$UPDATER" ] || UPDATER=$(ask "The updater key's file (~/.tauri/...)")
UPDATER_PATH=$(clean_path "$UPDATER")
if [ -f "$UPDATER_PATH" ]; then UPDATER=$(cat "$UPDATER_PATH"); fi
[ "${#UPDATER}" -gt 100 ] || fail "That isn't the updater key or a file that holds it."
UPDATER_PASSWORD=${TAURI_SIGNING_PRIVATE_KEY_PASSWORD:-}
[ -n "$UPDATER_PASSWORD" ] || UPDATER_PASSWORD=$(ask_hidden "The updater key's password")
[ -n "$UPDATER_PASSWORD" ] || fail "The updater key's password is empty."

echo "Setting up the release environment, for main only"
gh api -X PUT "repos/$REPO/environments/release" --input - >/dev/null \
  <<<'{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
policies="repos/$REPO/environments/release/deployment-branch-policies"
gh api "$policies" --jq '.branch_policies[].name' | grep -qx main || gh api "$policies" -f name=main >/dev/null

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
ssh-keygen -q -t ed25519 -N "" -C "$KEY_TITLE" -f "$TMP/key"
old=$(gh api "repos/$SOURCE/keys" --jq ".[] | select(.title == \"$KEY_TITLE\") | .id")
gh api "repos/$SOURCE/keys" -f title="$KEY_TITLE" -f key="$(cat "$TMP/key.pub")" -F read_only=true >/dev/null
gh secret set SOURCE_DEPLOY_KEY --env release --repo "$REPO" <"$TMP/key" >/dev/null; echo "✓ SOURCE_DEPLOY_KEY"
for id in $old; do gh api -X DELETE "repos/$SOURCE/keys/$id" >/dev/null; done

put APPLE_CERTIFICATE "$(base64 <"$P12" | tr -d '\n')"
put APPLE_CERTIFICATE_PASSWORD "$P12_PASSWORD"
put APPLE_SIGNING_IDENTITY "$IDENTITY"
put APPLE_API_ISSUER "$ISSUER"
put APPLE_API_KEY "$KEY_ID"
put APPLE_API_KEY_P8 "$(cat "$P8")"
put TAURI_SIGNING_PRIVATE_KEY "$UPDATER"
put TAURI_SIGNING_PRIVATE_KEY_PASSWORD "$UPDATER_PASSWORD"
echo "Done. $REPO can now build signed releases."
