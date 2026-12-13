#!/usr/bin/env bash
#MISE description="On codespace and cloud-vm, install Claude Code and layer dotclaude's cloud bundle onto ~/.claude"
set -uo pipefail

# A Mac keeps ~/.claude as a git clone of fairchild/dotclaude. A codespace or
# cloud VM has no clone, so it gets Claude Code from the official installer and
# dotclaude's skills, hooks and settings from the release bundle that
# dotclaude's cloud-bootstrap.sh installs. That script never touches a git
# clone, so a VM where someone cloned dotclaude keeps the clone.
#
# Everything here is best-effort: a failure prints WARN and exits 0 so the rest
# of bootstrap still runs, and doctor reports what is missing.

CLAUDE_INSTALLER_URL="${DOTFILES_CLAUDE_INSTALLER_URL:-https://claude.ai/install.sh}"
DOTCLAUDE_BOOTSTRAP_URL="${DOTFILES_DOTCLAUDE_BOOTSTRAP_URL:-https://raw.githubusercontent.com/fairchild/dotclaude/main/scripts/cloud-bootstrap.sh}"
DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
runtime="$HOME/.claude"

warn() { echo "WARN: $*" >&2; exit 0; }

profile="${MISE_ENV:-}"
if [[ -z "$profile" ]]; then
	[[ -n "${CODESPACES:-}" ]] && profile="codespace" || profile="cloud-vm"
fi
if [[ "$(uname)" == "Darwin" || ( "$profile" != "codespace" && "$profile" != "cloud-vm" ) ]]; then
	if [[ -e "$runtime/.git" ]]; then
		echo "OK: $runtime is a dotclaude clone"
	else
		echo "SKIP: this machine keeps ~/.claude as a clone: git clone https://github.com/fairchild/dotclaude.git ~/.claude"
	fi
	exit 0
fi

export PATH="$HOME/.local/bin:$PATH"
if command -v claude >/dev/null 2>&1; then
	echo "OK: Claude Code at $(command -v claude)"
else
	echo "INSTALLING: Claude Code from $CLAUDE_INSTALLER_URL"
	curl -fsSL "$CLAUDE_INSTALLER_URL" | bash
	command -v claude >/dev/null 2>&1 || warn "Claude Code installer left no claude on PATH"
fi

[[ -e "$runtime/.git" ]] && { echo "OK: $runtime is a dotclaude clone; leaving it alone"; exit 0; }
command -v jq >/dev/null 2>&1 || warn "jq is missing; skipping the dotclaude bundle, which needs it to merge settings"

work="$(mktemp -d)" || warn "could not create temporary directory for dotclaude"
trap 'rm -rf -- "$work"' EXIT
bootstrap="$work/cloud-bootstrap.sh"
curl -fsSL "$DOTCLAUDE_BOOTSTRAP_URL" -o "$bootstrap" || warn "could not fetch $DOTCLAUDE_BOOTSTRAP_URL"

install_bundle() {
	# cloud-bootstrap.sh reports failure in this file even when it exits 0.
	rm -f "$runtime/cloud-bootstrap.status" || warn "could not clear old dotclaude status"
	DOTCLAUDE_RUNTIME="$runtime" bash "$bootstrap" >/dev/null
	status_line="$(cat "$runtime/cloud-bootstrap.status" 2>/dev/null || true)"
	read -r _ result detail <<<"$status_line"
}

build_bundle() {
	# Match fairchild/dotclaude's .github/workflows/cloud-bundle.yml. The rolling
	# release is built from main, not necessarily the commit tagged cloud-latest.
	local source="$work/source" revision
	GIT_TERMINAL_PROMPT=0 git -c credential.helper= -c http.lowSpeedLimit=1 -c http.lowSpeedTime=40 \
		clone --quiet --no-checkout --no-tags --depth 1 --branch main \
		https://github.com/fairchild/dotclaude.git "$source" || return 1
	revision="$(git -C "$source" rev-parse HEAD)" || return 1
	git -C "$source" archive --add-virtual-file=REVISION:"$revision" --format=tar.gz \
		-o "$work/bundle.tar.gz" HEAD \
		CLAUDE.md agents commands hooks scripts skills mods .claude-plugin settings.example.json
}

install_bundle
# A release redirect can fail (HTTP 618) while Git still works. A download
# failure precedes all runtime changes. Never retry a partial install or
# substitute our repository for a caller's chosen bootstrap or bundle.
if [[ "$result" == failed: && "$detail" == download:* &&
	-z "${DOTFILES_DOTCLAUDE_BOOTSTRAP_URL:-}" && -z "${DOTCLAUDE_BUNDLE_URL:-}" ]]; then
	echo "INFO: dotclaude release download failed. Building the cloud bundle from main." >&2
	build_bundle || warn "could not build dotclaude bundle after $status_line"
	bundle_url="$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).resolve().as_uri())' "$work/bundle.tar.gz")" \
		|| warn "could not locate the local dotclaude bundle"
	DOTCLAUDE_BUNDLE_URL="$bundle_url" install_bundle
fi
[[ "$result" == "ok" ]] || warn "dotclaude cloud-bootstrap: ${status_line:-no status written}"
echo "OK: dotclaude bundle in $runtime: ok $detail"

# Bootstrap links ~/.agents before this runs, so link the new skills now.
"$DOTFILES_DIR/scripts/restore-shared-skills.sh" --first-party-only
