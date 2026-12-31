#!/bin/zsh
# Opt-in distribution step. Ordinary package builds need no Apple credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

fail() { print -u2 -- "$*"; exit 1; }
[[ $# == 1 && ( "$1" == --check || "$1" == --submit ) ]] ||
  fail "Usage: ./Scripts/notarize.sh --check | --submit"

# Filter by type before selecting a unique certificate. Never use the first
# identity in the login keychain or fall back to an ad hoc signature.
profile=${NEWTERM_NOTARY_PROFILE:-NewTerm}
fingerprint=${NEWTERM_SIGNING_IDENTITY:-}
identities=$(security find-identity -v -p codesigning |
  awk '/"Developer ID Application: / {print $2}' | sort -u)
[[ -n "$identities" ]] ||
  fail "No valid Developer ID Application identity with a private key. Check Xcode → Settings → Accounts → Manage Certificates."
if [[ -z "$fingerprint" ]]; then
  [[ "$identities" != *$'\n'* ]] ||
    fail "Multiple Developer ID Application identities. Set NEWTERM_SIGNING_IDENTITY to one certificate's SHA-1 fingerprint."
  fingerprint="$identities"
fi
[[ "$fingerprint" =~ '^[A-Fa-f0-9]{40}$' ]] &&
  grep -Fqix -- "$fingerprint" <<< "$identities" ||
  fail "NEWTERM_SIGNING_IDENTITY must match a valid Developer ID Application identity."

xcrun --find stapler >/dev/null
auth=(--keychain-profile "$profile")
if [[ -n "${NEWTERM_NOTARY_KEYCHAIN:-}" ]]; then
  auth+=(--keychain "$NEWTERM_NOTARY_KEYCHAIN")
fi
xcrun notarytool history "${auth[@]}" --output-format json >/dev/null ||
  fail "Check the notary profile. Run xcrun notarytool store-credentials '$profile' interactively."
print "Developer ID Application identity and notarization credentials found."
[[ "$1" == --submit ]] || exit 0

# Only sign the expected product. Work on a private copy and preserve the local build.
sourceApp="$PWD/dist/NewTerm.app"
[[ -d "$sourceApp" && ! -L "$sourceApp" ]] || fail "Build NewTerm with ./Scripts/package.sh first."
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || fail "Unexpected version string."
name="NewTerm-$version-arm64-notarized.zip"
[[ ! -e "dist/$name" && ! -e "dist/$name.sha256" ]] ||
  fail "A signed release for $version already exists. Review it before creating another."

mkdir -p .build
stage=$(mktemp -d "$PWD/.build/notarize.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/NewTerm.app"
ditto --norsrc --noextattr --noacl "$sourceApp" "$app"
cmp -s Resources/Info.plist "$app/Contents/Info.plist" ||
  fail "The built app does not match the release settings. Run ./Scripts/package.sh again."
[[ "$(lipo -archs "$app/Contents/MacOS/NewTerm")" == arm64 ]] || fail "Expected an arm64 app."
codesign --verify --deep --strict "$app"
codesign --force --options runtime --timestamp --sign "$fingerprint" "$app"
# Gatekeeper can reject a valid Developer ID app before its first ticket.
# Verify the app and signing chain here. Require Gatekeeper approval on
# the extracted, stapled download below.
requirement='identifier "local.newterm.mac" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
codesign --verify --deep --strict --verbose=2 -R="$requirement" "$app"

# Apple notarizes a ZIP, but the ticket belongs to the app inside it.
ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$stage/upload.zip"
xcrun notarytool submit "$stage/upload.zip" "${auth[@]}" \
  --wait --output-format json > "$stage/response.json" || {
    cat "$stage/response.json" >&2
    fail "Notarization failed. Check the submission in notarytool history."
  }
submission=$(plutil -extract id raw "$stage/response.json")
result=$(plutil -extract status raw "$stage/response.json")
print "Apple submission $submission returned $result."
[[ "$result" == Accepted ]] ||
  fail "Inspect the result with xcrun notarytool log $submission --keychain-profile '$profile'."

xcrun stapler staple "$app"
xcrun stapler validate "$app"
# Keep the stapled ticket. Test the exact archive intended for download.
ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$stage/$name"
ditto -x -k "$stage/$name" "$stage/verify"
released="$stage/verify/NewTerm.app"
codesign --verify --deep --strict -R="$requirement" "$released"
xcrun stapler validate "$released"
syspolicy_check distribution "$released"
spctl --assess --type execute --verbose=2 "$released"
(cd "$stage" && shasum -a 256 "$name" > "$name.sha256")
mv "$stage/$name" "$stage/$name.sha256" dist/
print "Verified dist/$name and created its SHA-256 checksum."
