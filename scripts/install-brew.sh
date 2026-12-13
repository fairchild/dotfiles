#!/usr/bin/env bash
#MISE description="Install Homebrew from its pinned signed package if missing, then the profile's tier 2 packages"
set -euo pipefail

# Homebrew holds only what mise can't: a few macOS-only formulae and fonts.
# Every command-line tool with a verifiable release artifact comes from mise
# (home/.config/mise/conf.d/dotfiles.toml). No third-party taps are used.

DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
MODE="${1:-install}"

case "$MODE" in
	install|--check-profile) ;;
	*) echo "usage: $0 [--check-profile]" >&2; exit 2 ;;
esac

# --- profile selection ---
profile="${MISE_ENV:-}"
if [[ -z "$profile" ]]; then
	if [[ -n "${CODESPACES:-}" ]]; then
		profile="codespace"
	elif [[ "$(uname)" == "Darwin" ]]; then
		profile="mac-personal"
	else
		profile="cloud-vm"
	fi
fi

case "$profile" in
	mac-personal)   brewfile="$DOTFILES_DIR/home/Brewfile" ;;
	codespace)      brewfile="$DOTFILES_DIR/home/Brewfile.codespace" ;;
	cloud-vm|linux-personal) brewfile="$DOTFILES_DIR/home/Brewfile.cloud-vm" ;;
	*)
		echo "FAIL: unknown profile '$profile'" >&2
		echo "       Set MISE_ENV to one of: mac-personal, codespace, cloud-vm, linux-personal" >&2
		exit 2
		;;
esac

if [[ ! -f "$brewfile" ]]; then
	echo "FAIL: $brewfile missing for profile $profile" >&2
	exit 2
fi
echo "OK: profile=$profile brewfile=$brewfile"

entries="$(grep -cE '^(brew|cask) ' "$brewfile" || true)"
if grep -qE '^(tap|mas) ' "$brewfile"; then
	echo "FAIL: $brewfile uses a tap or mas entry; third-party taps are not allowed (docs/tools.md)" >&2
	exit 2
fi

if [[ "$MODE" == "--check-profile" ]]; then
	echo "OK: package profile contract is valid ($entries entries; installation intentionally skipped)"
	exit 0
fi

if [[ "$entries" == "0" ]]; then
	echo "OK: profile $profile has no Homebrew packages"
	exit 0
fi

# --- brew availability ---
PINS_FILE="${DOTFILES_PINS_FILE:-$DOTFILES_DIR/install/pins.toml}"
if [[ -n "${DOTFILES_HOMEBREW_PREFIX:-}" ]]; then
	brew_prefix="$DOTFILES_HOMEBREW_PREFIX"
elif [[ "$(uname)" != "Darwin" ]]; then
	brew_prefix="/home/linuxbrew/.linuxbrew"
elif [[ "$(uname -m)" == "arm64" ]]; then
	brew_prefix="/opt/homebrew"
else
	brew_prefix="/usr/local"
fi

pin() {
	awk -F'"' -v key="$1" '
		/^\[/ { inside = ($0 == "[homebrew]"); next }
		inside && $1 ~ "^" key "[ ]*=[ ]*$" { print $2; exit }
	' "$PINS_FILE"
}

sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{print $1}'
	else
		shasum -a 256 "$1" | awk '{print $1}'
	fi
}

skip_brew() {
	echo "WARN: $1" >&2
	echo "      Everything from mise is installed; only the Homebrew remainder is missing." >&2
	[[ "${DOTFILES_REQUIRE_BREW:-0}" == "1" ]] && exit 1
	exit 0
}

# Install Homebrew from its signed, notarized .pkg, pinned in install/pins.toml.
# Each check below must pass before anything runs as root.
install_homebrew_pkg() {
	local version url expected_sha team_id tmp pkg actual_sha signature assessment
	version="$(pin version)"
	url="$(pin pkg_url)"
	expected_sha="$(pin sha256)"
	team_id="$(pin team_id)"
	[[ -n "$version" && -n "$url" && -n "$expected_sha" && -n "$team_id" ]] \
		|| { echo "FAIL: incomplete [homebrew] pin in $PINS_FILE" >&2; exit 1; }

	tmp="$(mktemp -d)"
	trap 'rm -rf "$tmp"' EXIT
	pkg="$tmp/Homebrew-$version.pkg"
	echo "Downloading Homebrew $version from $url"
	curl -fsSL --proto '=https' -o "$pkg" "$url"

	actual_sha="$(sha256_of "$pkg")"
	if [[ "$actual_sha" != "$expected_sha" ]]; then
		echo "FAIL: Homebrew package SHA-256 mismatch" >&2
		echo "      expected $expected_sha" >&2
		echo "      got      $actual_sha" >&2
		exit 1
	fi
	echo "OK: Homebrew package matches the pinned SHA-256"

	signature="$(pkgutil --check-signature "$pkg" 2>&1)" \
		|| { echo "FAIL: pkgutil rejected the Homebrew package signature" >&2; echo "$signature" >&2; exit 1; }
	grep -q 'Status: signed by a developer certificate issued by Apple for distribution' <<<"$signature" \
		|| { echo "FAIL: Homebrew package is not signed with a Developer ID certificate" >&2; exit 1; }
	grep -q 'Notarization: trusted by the Apple notary service' <<<"$signature" \
		|| { echo "FAIL: Homebrew package is not notarized" >&2; exit 1; }
	grep -qE "^ *1\. Developer ID Installer: .+ \($team_id\)$" <<<"$signature" \
		|| { echo "FAIL: Homebrew package signer is not team $team_id; confirm a new signer out of band before changing the pin" >&2; exit 1; }
	assessment="$(spctl --assess --type install -vv "$pkg" 2>&1)" \
		|| { echo "FAIL: Gatekeeper rejected the Homebrew package" >&2; echo "$assessment" >&2; exit 1; }
	echo "OK: signed by Developer ID team $team_id, notarized, accepted by Gatekeeper"

	if ! sudo -n true 2>/dev/null && ! { : </dev/tty; } 2>/dev/null; then
		skip_brew "installing Homebrew needs your password, and this run has no terminal.
      Run \`mise run install:brew\` in a terminal to install the verified package."
	fi
	echo "Installing Homebrew $version (sudo installer; macOS may ask for your password)"
	sudo /usr/sbin/installer -pkg "$pkg" -target /
	rm -rf "$tmp"
	trap - EXIT
}

if ! command -v brew &>/dev/null; then
	if [[ -x "$brew_prefix/bin/brew" ]]; then
		:
	elif [[ "$(uname)" == "Darwin" ]]; then
		install_homebrew_pkg
	else
		skip_brew "Homebrew is not installed, so the tier 2 packages were skipped.
      On Linux, install Homebrew with the system's own instructions, then run
      \`mise run install:brew\` again."
	fi
	[[ -x "$brew_prefix/bin/brew" ]] \
		|| { echo "FAIL: Homebrew is not at $brew_prefix/bin/brew after installing" >&2; exit 1; }
	eval "$("$brew_prefix/bin/brew" shellenv bash)"
fi

# Homebrew verifies the build attestation of each core bottle when asked to,
# and that check runs through gh.
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
	export HOMEBREW_VERIFY_ATTESTATIONS=1
	echo "OK: verifying Homebrew bottle attestations"
else
	echo "WARN: gh is not signed in; Homebrew bottle attestations are not verified" >&2
fi
export HOMEBREW_NO_AUTO_UPDATE="${HOMEBREW_NO_AUTO_UPDATE:-1}"

echo "OK: brew $(brew --version | head -1)"
echo "Running: brew bundle --file=$brewfile"
brew bundle --file="$brewfile"
