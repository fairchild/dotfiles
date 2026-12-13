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

bootstrap="$(mktemp)"
trap 'rm -f "$bootstrap"' EXIT
curl -fsSL "$DOTCLAUDE_BOOTSTRAP_URL" -o "$bootstrap" || warn "could not fetch $DOTCLAUDE_BOOTSTRAP_URL"
# cloud-bootstrap.sh always exits 0 and records the outcome in its status file.
rm -f "$runtime/cloud-bootstrap.status"
DOTCLAUDE_RUNTIME="$runtime" bash "$bootstrap" >/dev/null
status_line="$(cat "$runtime/cloud-bootstrap.status" 2>/dev/null || true)"
read -r _ result detail <<<"$status_line"
[[ "$result" == "ok" ]] || warn "dotclaude cloud-bootstrap: ${status_line:-no status written}"
echo "OK: dotclaude bundle in $runtime: ok $detail"

# Bootstrap links ~/.agents before this runs, so link the new skills now.
"$DOTFILES_DIR/scripts/restore-shared-skills.sh" --first-party-only
