#!/usr/bin/env bash
#MISE description="Install the active profile's Homebrew remainder (tier 2)"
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
if ! command -v brew &>/dev/null; then
	cat >&2 <<'EOF'
WARN: Homebrew is not installed, so the tier 2 packages were skipped.
      Everything from mise is installed; only the Homebrew remainder is missing.

      Install Homebrew from its signed package rather than a piped script:
        1. Download the latest Homebrew-<version>.pkg from
           https://github.com/Homebrew/brew/releases/latest
        2. pkgutil --check-signature ~/Downloads/Homebrew-*.pkg
           (expect a "Developer ID Installer" certificate, "signed by a
           developer certificate issued by Apple for distribution", and a
           notarized package; compare the team ID with the release notes)
        3. Open the package, then run `mise run install:brew` again.
EOF
	[[ "${DOTFILES_REQUIRE_BREW:-0}" == "1" ]] && exit 1
	exit 0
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
