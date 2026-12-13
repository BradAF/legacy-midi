#!/bin/zsh
# Sets the six macOS signing secrets that Legacy MIDI and MIDI Player Piano share, in each
# repository's "release" environment (see docs/RELEASING.md in either):
#
#   DEVELOPER_ID_CERTIFICATE_P12, DEVELOPER_ID_CERTIFICATE_PASSWORD, APPLE_TEAM_ID,
#   ASC_KEY_P8, ASC_KEY_ID, ASC_ISSUER_ID
#
# It asks only for what it can't work out: where the .p12 and the .p8 are, the .p12's
# password, and the API key's Issuer ID. The team ID comes from the certificate and the Key ID
# from the .p8's name. Everything is checked before anything is uploaded: the password opens
# the .p12, it holds a Developer ID Application certificate with its private key that hasn't
# expired, and Apple accepts the API key (a read-only notarization history request).
#
# It also makes sure each repository has a "release" environment limited to the branch main
# and v* tags, and offers to remove secrets left over from the old names.
#
# Needs the GitHub command (brew install gh; gh auth login). Usage:
#   set-signing-secrets.sh [owner/repo ...]     (default: both repositories)
#   set-signing-secrets.sh --check-only         (check the files and key; upload nothing)
#
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

REPOS=(BradAF/legacy-midi BradAF/midi-player-piano)
ENVIRONMENT=release
OLD_NAMES=(APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD APPLE_SIGNING_IDENTITY APPLE_ID APPLE_PASSWORD)

check_only=false
args=()
for a in "$@"; do
  case $a in
    --check-only) check_only=true ;;
    -h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown option: $a" >&2; exit 2 ;;
    *) args+=("$a") ;;
  esac
done
(( ${#args} )) && REPOS=("${args[@]}")

fail() { print -u2 "✗ $*"; exit 1; }
ok() { print "✓ $*"; }

# Asks for a file, offering the newest match in Downloads (or Desktop) as the default.
ask_file() {
  local prompt=$1 pattern=$2 guess answer
  guess=$(ls -t ~/Downloads/$~pattern(N) ~/Desktop/$~pattern(N) /dev/null 2>/dev/null | grep -v "^/dev/null$" | head -1 || true)
  if [[ -n $guess ]]; then
    read -r "answer?$prompt [$guess]: "
    answer=${answer:-$guess}
  else
    read -r "answer?$prompt: "
  fi
  answer=${answer/#\~/$HOME}
  answer=${answer//\\ / }  # paths dragged in from Finder escape spaces
  answer=${answer%% }
  [[ -f $answer ]] || fail "No file at $answer"
  print -r -- "$answer"
}

command -v gh >/dev/null || fail "The GitHub command isn't installed: brew install gh, then gh auth login"
command -v xcrun >/dev/null || fail "xcrun is missing: install Xcode or its command line tools"
if ! $check_only; then
  gh auth status >/dev/null 2>&1 || fail "Not signed in to GitHub: run gh auth login"
fi
OPENSSL=$(command -v openssl)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# --- The certificate -----------------------------------------------------------------------
print "\nThe Developer ID Application certificate, exported from Keychain Access as .p12:"
p12=$(ask_file "  .p12 file" "*.p12")
read -rs "p12_password?  Its password (not shown): "
print

# Older exports use encryption that OpenSSL 3 and later only read with -legacy.
p12_read() {
  P12_PASSWORD=$p12_password "$OPENSSL" pkcs12 -in "$p12" -passin env:P12_PASSWORD "$@" 2>/dev/null ||
    P12_PASSWORD=$p12_password "$OPENSSL" pkcs12 -legacy -in "$p12" -passin env:P12_PASSWORD "$@" 2>/dev/null
}
p12_read -nokeys -clcerts -out "$tmp/cert.pem" ||
  fail "Couldn't open the .p12: wrong password, or not a .p12 file"
p12_read -nocerts -nodes | grep -c "PRIVATE KEY" >/dev/null ||
  fail "The .p12 has no private key. In Keychain Access → My Certificates, export the certificate itself (with the key under it), not the key or a Certificates entry."

subject=$("$OPENSSL" x509 -in "$tmp/cert.pem" -noout -subject -nameopt sep_multiline,utf8)
name=$(print -r -- "$subject" | sed -n 's/^ *CN=//p' | head -1)
team_id=$(print -r -- "$subject" | sed -n 's/^ *OU=//p' | head -1)
issuer_ou=$("$OPENSSL" x509 -in "$tmp/cert.pem" -noout -issuer -nameopt sep_multiline | sed -n 's/^ *OU=//p' | head -1)
expires=$("$OPENSSL" x509 -in "$tmp/cert.pem" -noout -enddate | cut -d= -f2)

[[ $name == "Developer ID Application: "* ]] ||
  fail "This is \"$name\", not a Developer ID Application certificate"
[[ $team_id =~ '^[A-Z0-9]{10}$' ]] || fail "Couldn't read a team ID from the certificate (got \"$team_id\")"
"$OPENSSL" x509 -in "$tmp/cert.pem" -noout -checkend 0 >/dev/null || fail "The certificate expired on $expires"
ok "$name, expires $expires"
if ! "$OPENSSL" x509 -in "$tmp/cert.pem" -noout -checkend $((60 * 86400)) >/dev/null; then
  print "  ! It expires within 60 days; a newer one would save replacing it soon."
fi
[[ $issuer_ou == G2 ]] || print "  ! It's from Apple's older Developer ID authority, which ends 2027-02-01; a new certificate comes from G2."
ok "Team ID $team_id (from the certificate)"

# --- The API key ---------------------------------------------------------------------------
print "\nThe App Store Connect API key (Users and Access → Integrations → Team Keys):"
p8=$(ask_file "  .p8 file" "AuthKey_*.p8")
grep -q "BEGIN PRIVATE KEY" "$p8" || fail "$p8 isn't an API key file"
key_id=$(basename "$p8" .p8)
key_id=${key_id#AuthKey_}
if [[ ! $key_id =~ '^[A-Z0-9]{10}$' ]]; then
  read -r "key_id?  Its Key ID (10 characters, in the key's row): "
  [[ $key_id =~ '^[A-Z0-9]{10}$' ]] || fail "\"$key_id\" isn't a Key ID"
else
  ok "Key ID $key_id (from the file name)"
fi
print "  The Issuer ID is on appstoreconnect.apple.com → Users and Access → Integrations →"
print "  Team Keys, shown above the list of keys (a long ID with dashes)."
read -r "issuer_id?  Issuer ID: "
issuer_id=${issuer_id// /}
[[ $issuer_id =~ '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$' ]] ||
  fail "\"$issuer_id\" isn't an Issuer ID (it looks like 69a6de70-03db-47e3-e053-5b8c7c11a4d1)"

print "  Checking the key with Apple…"
if ! xcrun notarytool history --key "$p8" --key-id "$key_id" --issuer "$issuer_id" >"$tmp/history" 2>&1; then
  sed 's/^/    /' "$tmp/history" >&2
  fail "Apple didn't accept the API key: check the Issuer ID, and that the key isn't revoked"
fi
ok "Apple accepts the API key"

if $check_only; then
  print "\nEverything checks out (--check-only: nothing uploaded)."
  exit 0
fi

# --- GitHub --------------------------------------------------------------------------------
cert_b64=$(base64 -i "$p12" | tr -d '\n')
key_b64=$(base64 -i "$p8" | tr -d '\n')

for repo in "${REPOS[@]}"; do
  print "\n$repo"
  gh api "repos/$repo" --jq .full_name >/dev/null 2>&1 || fail "Can't reach $repo"

  # The environment, limited to main and v* tags: pull requests and other branches can't use it.
  if gh api "repos/$repo/environments/$ENVIRONMENT" >"$tmp/env.json" 2>/dev/null; then
    policy=$(gh api "repos/$repo/environments/$ENVIRONMENT" --jq '.deployment_branch_policy.custom_branch_policies // "none"')
  else
    policy=missing
  fi
  if [[ $policy != true ]]; then
    [[ $policy == missing ]] && what="Create the \"$ENVIRONMENT\" environment" ||
      what="Limit the \"$ENVIRONMENT\" environment (now open to every branch)"
    read -r "answer?  $what to the branch main and v* tags? [Y/n] "
    if [[ ${answer:-y} == [Yy]* ]]; then
      gh api -X PUT "repos/$repo/environments/$ENVIRONMENT" --input - >/dev/null <<<'{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
      existing=$(gh api "repos/$repo/environments/$ENVIRONMENT/deployment-branch-policies" --jq '[.branch_policies[] | "\(.type):\(.name)"] | join(" ")')
      for rule in branch:main tag:v\*; do
        [[ " $existing " == *" $rule "* ]] && continue
        gh api -X POST "repos/$repo/environments/$ENVIRONMENT/deployment-branch-policies" \
          -f type="${rule%%:*}" -f name="${rule#*:}" >/dev/null
      done
      ok "\"$ENVIRONMENT\": the branch main and v* tags only"
    elif [[ $policy == missing ]]; then
      fail "The secrets need the \"$ENVIRONMENT\" environment"
    fi
  else
    ok "\"$ENVIRONMENT\" is limited to chosen branches and tags"
  fi

  set_secret() { print -rn -- "$2" | gh secret set "$1" --env "$ENVIRONMENT" --repo "$repo" >/dev/null; }
  set_secret DEVELOPER_ID_CERTIFICATE_P12 "$cert_b64"
  set_secret DEVELOPER_ID_CERTIFICATE_PASSWORD "$p12_password"
  set_secret APPLE_TEAM_ID "$team_id"
  set_secret ASC_KEY_P8 "$key_b64"
  set_secret ASC_KEY_ID "$key_id"
  set_secret ASC_ISSUER_ID "$issuer_id"
  ok "Set the six secrets"

  # Secrets under names the workflows no longer read.
  have=$(gh secret list --env "$ENVIRONMENT" --repo "$repo" --json name --jq '.[].name')
  stale=()
  for n in "${OLD_NAMES[@]}"; do
    print -r -- "$have" | grep -qx "$n" && stale+=("$n")
  done
  if (( ${#stale} )); then
    read -r "answer?  Remove old secrets no longer used (${(j:, :)stale})? [Y/n] "
    if [[ ${answer:-y} == [Yy]* ]]; then
      for n in "${stale[@]}"; do gh secret delete "$n" --env "$ENVIRONMENT" --repo "$repo"; done
      ok "Removed ${(j:, :)stale}"
    fi
  fi
done

print "\nDone. You can now delete $p12 and $p8, or keep them only in a password manager."
print "Renewing the certificate each year: run this again with the new .p12 (the API key stays)."
