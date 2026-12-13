#!/usr/bin/env bash
#MISE description="Pin the newest Homebrew .pkg at least 7 days old after checking its digest, signer and notarization (macOS)"
set -euo pipefail

# Moves the [homebrew] table in install/pins.toml to the newest Homebrew release
# that is at least MIN_AGE_DAYS old. The package must match GitHub's asset
# digest, be notarized, and be signed by the Developer ID team already pinned.
# A different team is a hard stop: confirm the new signer out of band, then
# edit team_id by hand in a reviewed change.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINS_FILE="${DOTFILES_PINS_FILE:-$ROOT/install/pins.toml}"
MIN_AGE_DAYS="${MIN_AGE_DAYS:-7}"

[[ "$(uname)" == "Darwin" ]] || { echo "FAIL: checking the package signature needs macOS (pkgutil)" >&2; exit 1; }
command -v gh >/dev/null 2>&1 || { echo "FAIL: gh is required (mise install gh)" >&2; exit 1; }

pin() {
	awk -F'"' -v key="$1" '
		/^\[/ { inside = ($0 == "[homebrew]"); next }
		inside && $1 ~ "^" key "[ ]*=[ ]*$" { print $2; exit }
	' "$PINS_FILE"
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# A neutral directory keeps an untrusted project mise config from blocking the gh shim.
cd "$tmp"

release="$(gh api 'repos/Homebrew/brew/releases?per_page=30' --jq "
	[.[] | select(.draft | not) | select(.prerelease | not)
		| select((.published_at | fromdateiso8601) <= (now - $MIN_AGE_DAYS * 86400))
		| {tag: .tag_name, published: .published_at,
			asset: (.assets[] | select(.name == \"Homebrew.pkg\"))}]
	| first | [.tag, .published, .asset.browser_download_url, .asset.digest] | @tsv")"
[[ -n "$release" && "$release" != "null" ]] || { echo "FAIL: no Homebrew release with a Homebrew.pkg is $MIN_AGE_DAYS days old" >&2; exit 1; }
IFS=$'\t' read -r version published url digest <<<"$release"
expected_sha="${digest#sha256:}"
[[ "$expected_sha" =~ ^[0-9a-f]{64}$ ]] || { echo "FAIL: GitHub gave no SHA-256 digest for $url" >&2; exit 1; }

current="$(pin version)"
if [[ "$version" == "$current" ]]; then
	echo "OK: Homebrew pin is current ($current, newest release at least $MIN_AGE_DAYS days old)"
	exit 0
fi

team_id="$(pin team_id)"
pkg="$tmp/Homebrew-$version.pkg"
echo "Downloading Homebrew $version ($published)"
curl -fsSL --proto '=https' -o "$pkg" "$url"
actual_sha="$(shasum -a 256 "$pkg" | awk '{print $1}')"
[[ "$actual_sha" == "$expected_sha" ]] || { echo "FAIL: download does not match GitHub's digest ($actual_sha != $expected_sha)" >&2; exit 1; }

signature="$(pkgutil --check-signature "$pkg")"
grep -q 'Notarization: trusted by the Apple notary service' <<<"$signature" \
	|| { echo "FAIL: Homebrew $version is not notarized" >&2; exit 1; }
signer="$(sed -nE 's/^ *1\. (Developer ID Installer: .+)$/\1/p' <<<"$signature")"
[[ "$signer" == *"($team_id)" ]] \
	|| { echo "FAIL: Homebrew $version is signed by '$signer', not team $team_id. Hard stop: confirm the signer out of band." >&2; exit 1; }
spctl --assess --type install "$pkg" 2>/dev/null \
	|| { echo "FAIL: Gatekeeper rejected Homebrew $version" >&2; exit 1; }

today="$(date -u +%Y-%m-%d)"
awk -v version="$version" -v published="$published" -v url="$url" -v sha="$expected_sha" \
	-v signer="$signer" -v today="$today" '
	/^\[/ { inside = ($0 == "[homebrew]") }
	inside && /^# Vetted on / { print "# Vetted on " today ": digest matched GitHub'\''s asset digest; signed by"; next }
	inside && /^# [A-Z].*notarized\.$/ { print "# " signer "; notarized."; next }
	inside && /^version = / { print "version = \"" version "\""; next }
	inside && /^released_at = / { print "released_at = \"" published "\""; next }
	inside && /^pkg_url = / { print "pkg_url = \"" url "\""; next }
	inside && /^sha256 = / { print "sha256 = \"" sha "\""; next }
	{ print }
' "$PINS_FILE" > "$tmp/pins.toml"
mv "$tmp/pins.toml" "$PINS_FILE"
echo "OK: pinned Homebrew $version (was $current), signed by $signer"
