#!/usr/bin/env bash
#MISE description="Install one vetted tier 3 Homebrew package on demand"
set -euo pipefail

# Tier 3 tools that mise can't install (no verifiable release artifact) and GUI
# apps. Each is listed, with why and where it comes from, in
# home/Brewfile.on-demand; this refuses anything that isn't. All of them are in
# Homebrew's core formula and cask repositories, so no tap is trusted.
#
#   brew-on-demand.sh            list what's vetted
#   brew-on-demand.sh <name>     install it

DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
LIST="$DOTFILES_DIR/home/Brewfile.on-demand"

[[ -f "$LIST" ]] || { echo "FAIL: $LIST missing" >&2; exit 1; }

if [[ -z "${1:-}" ]]; then
	echo "Vetted on-demand Homebrew packages ($LIST):"
	grep -E '^(brew|cask) ' "$LIST" | sed -E 's/^(brew|cask) "([^"]+)"[^#]*(# (.*))?/  \2  [\1]  \4/'
	exit 0
fi

name="$1"
kind="$(PACKAGE="$name" awk -F'"' '/^(brew|cask) "/ && $2 == ENVIRON["PACKAGE"] { print $1; exit }' "$LIST")"
kind="${kind% }"
if [[ -z "$kind" ]]; then
	echo "FAIL: $name is not in $LIST. Vet it there first (source, why, and" >&2
	echo "      whether mise can install it instead), then run this again." >&2
	exit 1
fi

command -v brew >/dev/null 2>&1 || { echo "FAIL: Homebrew is not installed (see \`mise run install:brew\`)" >&2; exit 1; }
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
	export HOMEBREW_VERIFY_ATTESTATIONS=1
fi
export HOMEBREW_NO_AUTO_UPDATE="${HOMEBREW_NO_AUTO_UPDATE:-1}"

if [[ "$kind" == "cask" ]]; then
	brew install --cask "$name"
else
	brew install --formula "$name"
fi
