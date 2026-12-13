#!/usr/bin/env bash
#MISE description="On codespace and cloud-vm, install Claude Code and layer dotclaude's cloud bundle onto ~/.claude"
set -euo pipefail

# A Mac keeps ~/.claude as a git clone of fairchild/dotclaude. A codespace or
# cloud VM has no clone, so it gets Claude Code from the official installer and
# dotclaude's skills, hooks and settings from the release bundle that
# dotclaude's cloud-bootstrap.sh installs. That script never touches a git
# clone, so a VM where someone cloned dotclaude keeps the clone.

CLAUDE_INSTALLER_URL="${DOTFILES_CLAUDE_INSTALLER_URL:-https://claude.ai/install.sh}"
DOTCLAUDE_BOOTSTRAP_URL="${DOTFILES_DOTCLAUDE_BOOTSTRAP_URL:-https://raw.githubusercontent.com/fairchild/dotclaude/main/scripts/cloud-bootstrap.sh}"
runtime="$HOME/.claude"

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

if [[ "$profile" == "mac-personal" ]]; then
	if [[ -d "$runtime/.git" ]]; then
		echo "OK: $runtime is a dotclaude clone"
	else
		echo "SKIP: mac-personal keeps ~/.claude as a clone: git clone https://github.com/fairchild/dotclaude.git ~/.claude"
	fi
	exit 0
fi

export PATH="$HOME/.local/bin:$PATH"
if command -v claude >/dev/null 2>&1; then
	echo "OK: Claude Code at $(command -v claude)"
else
	echo "INSTALLING: Claude Code from $CLAUDE_INSTALLER_URL"
	curl -fsSL "$CLAUDE_INSTALLER_URL" | bash
	command -v claude >/dev/null 2>&1 || { echo "FAIL: Claude Code installer left no claude on PATH" >&2; exit 1; }
fi

if [[ -e "$runtime/.git" ]]; then
	echo "OK: $runtime is a dotclaude clone; leaving it alone"
	exit 0
fi

command -v jq >/dev/null 2>&1 || echo "WARN: jq is missing; cloud-bootstrap needs it to merge settings" >&2
bootstrap="$(mktemp)"
trap 'rm -f "$bootstrap"' EXIT
curl -fsSL "$DOTCLAUDE_BOOTSTRAP_URL" -o "$bootstrap"
# cloud-bootstrap.sh always exits 0 and records the outcome in its status file.
DOTCLAUDE_RUNTIME="$runtime" bash "$bootstrap" >/dev/null
status_line="$(cat "$runtime/cloud-bootstrap.status" 2>/dev/null || true)"
case "$status_line" in
	*" ok "* | *" ok") echo "OK: dotclaude bundle in $runtime: ${status_line#* }" ;;
	*) echo "FAIL: dotclaude cloud-bootstrap: ${status_line:-no status written}" >&2; exit 1 ;;
esac
