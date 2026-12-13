#!/usr/bin/env bash
#MISE description="Exercise the CI-safe doctor contract in an isolated HOME"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fixture_home="$tmp/home"
fixture_source="$tmp/source"
mkdir -p "$fixture_home" "$fixture_source"

# Build a clean repository from the current Git-visible working tree. This lets
# contributors reproduce CI before committing while keeping doctor's real
# source-cleanliness check intact.
while IFS= read -r -d '' path; do
	[[ -e "$ROOT/$path" || -L "$ROOT/$path" ]] || continue
	mkdir -p "$fixture_source/$(dirname "$path")"
	cp -pR "$ROOT/$path" "$fixture_source/$path"
done < <(git -C "$ROOT" ls-files --cached --others --exclude-standard -z)
git -C "$fixture_source" init -q
git -C "$fixture_source" config user.name fixture
git -C "$fixture_source" config user.email fixture@example.com
git -C "$fixture_source" add .
git -C "$fixture_source" commit -qm fixture

unset MISE_CONFIG_DIR MISE_DATA_DIR MISE_CACHE_DIR MISE_STATE_DIR XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME
export HOME="$fixture_home"
export DOTFILES_DIR="$fixture_source"
export DOTFILES_SKIP_THIRD_PARTY_SKILLS=1
export DOTFILES_EXPECTED_GIT_REF="$(git -C "$fixture_source" rev-parse HEAD)"

"$fixture_source/scripts/install-zsh.sh"
"$fixture_source/scripts/install-git.sh"
DOTFILES_BOOTSTRAP_PACKAGE_MODE=check "$fixture_source/scripts/install-tools.sh"
"$fixture_source/scripts/install-agents.sh"
# install:claude needs the network; stand in for its result on Linux.
mkdir -p "$HOME/.local/bin" "$HOME/.claude"
printf '#!/bin/sh\n' > "$HOME/.local/bin/claude"
chmod +x "$HOME/.local/bin/claude"
printf '2026-01-01T00:00:00Z ok fixture\n' > "$HOME/.claude/cloud-bootstrap.status"

placeholder="$("$fixture_source/scripts/doctor.sh" --core 2>&1 || true)"
grep -q 'git identity is the example placeholder' <<< "$placeholder" \
	|| { echo "FAIL: doctor accepted the example Git identity" >&2; exit 1; }
git config --file "$HOME/.gitconfig.local" user.name fixture
git config --file "$HOME/.gitconfig.local" user.email fixture@example.com
"$fixture_source/scripts/doctor.sh" --core

printf '# installer append\n' >> "$fixture_source/home/.zshrc"
write_through="$("$fixture_source/scripts/doctor.sh" --core 2>&1 || true)"
grep -q 'home/.zshrc changed locally' <<< "$write_through" \
	|| { echo "FAIL: doctor missed a write-through to home/.zshrc" >&2; exit 1; }

printf 'OK: isolated CI doctor contract passed\n'
