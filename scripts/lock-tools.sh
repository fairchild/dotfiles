#!/usr/bin/env bash
#MISE description="Refresh or check the public global toolset's lockfile"
set -euo pipefail

# Runs mise against the checkout's home/.config/mise as if it were the global
# config directory, so `mise lock --global` writes the tracked lockfile and
# never reads this machine's private ~/.config/mise/config.toml.
#
#   lock-tools.sh            resolve and rewrite home/.config/mise/mise.lock
#   lock-tools.sh --check    fail when the lockfile is behind the config (offline)
#   lock-tools.sh --bump X   move tool X to the newest version its request allows
#   lock-tools.sh --add X    lock only tool X, leaving every other entry as it is
#
# A full relock also re-resolves the conda dependencies of tools like ffmpeg to
# their newest builds, so it can rewrite hundreds of lines. Use --add after
# adding one tool to keep the diff to that tool.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export MISE_CONFIG_DIR="$ROOT/home/.config/mise"

case "${1:-}" in
	"") args=(lock --global) ;;
	--check) args=(lock --global --check) ;;
	--bump) [[ -n "${2:-}" ]] || { echo "usage: $0 --bump <tool>" >&2; exit 2; }; args=(lock --global --bump "$2") ;;
	--add) [[ -n "${2:-}" ]] || { echo "usage: $0 --add <tool>" >&2; exit 2; }; args=(lock --global "$2") ;;
	*) echo "usage: $0 [--check | --bump <tool> | --add <tool>]" >&2; exit 2 ;;
esac

if [[ "${1:-}" != "--check" && -z "${GITHUB_TOKEN:-}" ]] && command -v gh >/dev/null 2>&1; then
	GITHUB_TOKEN="$(gh auth token 2>/dev/null || true)"
	export GITHUB_TOKEN
fi

# Run from an empty directory so no project config (including this repo's own
# .mise.toml) joins the resolution.
neutral="$(mktemp -d)"
trap 'rm -rf "$neutral"' EXIT
cd "$neutral"
mise "${args[@]}"
