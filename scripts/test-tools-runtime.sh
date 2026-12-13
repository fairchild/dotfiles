#!/usr/bin/env bash
#MISE description="Exercise install-tools.sh link, lockfile, and backup rules in an isolated HOME"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

export HOME="$tmp/home"
export DOTFILES_DIR="$ROOT"
export DOTFILES_BOOTSTRAP_PACKAGE_MODE=check
unset MISE_CONFIG_DIR XDG_CONFIG_HOME XDG_STATE_HOME DOTFILES_MIGRATION_BACKUP_ROOT
mkdir -p "$HOME"

mise_home="$HOME/.config/mise"
backups="$HOME/.local/share/dotfiles/migration-backups"
src="$ROOT/home/.config/mise"

fail() { echo "FAIL: $*" >&2; exit 1; }
run() { "$ROOT/scripts/install-tools.sh" >"$tmp/out.log" 2>&1 || { cat "$tmp/out.log" >&2; fail "install-tools.sh exited non-zero"; }; }
backup_count() { find "$backups" -maxdepth 1 -name "$1-*" 2>/dev/null | wc -l | tr -d ' '; }

# Private config written by `mise use -g` must survive every run.
mkdir -p "$mise_home"
printf '[tools]\nlocal-only = "1"\n' > "$mise_home/config.toml"

# 1. Fresh install links the toolset and places the lockfile.
run
[[ "$(readlink "$mise_home/conf.d/dotfiles.toml")" == "$src/conf.d/dotfiles.toml" ]] || fail "toolset not linked"
cmp -s "$mise_home/mise.lock" "$src/mise.lock" || fail "lockfile not placed"
[[ ! -L "$mise_home/mise.lock" ]] || fail "lockfile must be a copy, not a link into public source"

# 2. Repeat run changes nothing and backs nothing up.
run
grep -q 'OK: .*mise.lock matches' "$tmp/out.log" || fail "repeat run did not recognize the placed lockfile"
[[ "$(backup_count mise-lock)" == "0" ]] || fail "repeat run backed up an unchanged lockfile"

# 3. A lockfile this installer placed, now stale, is replaced without backup.
cp "$src/mise.lock" "$tmp/stale.lock"
printf '# placed earlier\n' >> "$tmp/stale.lock"
cp "$tmp/stale.lock" "$mise_home/mise.lock"
if command -v sha256sum >/dev/null 2>&1; then
	sha256sum "$tmp/stale.lock" | awk '{print $1}' > "$HOME/.local/state/dotfiles/mise-lock.sha256"
else
	shasum -a 256 "$tmp/stale.lock" | awk '{print $1}' > "$HOME/.local/state/dotfiles/mise-lock.sha256"
fi
run
grep -q 'UPDATED:' "$tmp/out.log" || fail "stale placed lockfile was not updated"
[[ "$(backup_count mise-lock)" == "0" ]] || fail "updating a placed lockfile made a backup"

# 4. A lockfile changed by something else is backed up before replacement.
printf '# machine-local relock\n' >> "$mise_home/mise.lock"
run
[[ "$(backup_count mise-lock)" == "1" ]] || fail "locally changed lockfile was not backed up"
cmp -s "$mise_home/mise.lock" "$src/mise.lock" || fail "lockfile not restored after backup"

# 5. A real file where the toolset link belongs is backed up, then linked.
rm "$mise_home/conf.d/dotfiles.toml"
printf '# hand-written\n' > "$mise_home/conf.d/dotfiles.toml"
run
[[ -L "$mise_home/conf.d/dotfiles.toml" ]] || fail "toolset link not restored"
[[ "$(backup_count mise-conf.d-dotfiles)" == "1" ]] || fail "hand-written toolset file was not backed up"

# 6. Shared sidecar storage can contain private files and local edits.
sidecar="$(find "$src/locks" -type f -print -quit)"
relative="${sidecar#"$src/"}"
printf 'private\n' > "$mise_home/locks/local-only"
printf 'edited\n' > "$mise_home/$relative"
run
grep -qx private "$mise_home/locks/local-only" || fail "removed a private sidecar"
cmp "$sidecar" "$mise_home/$relative" || fail "edited sidecar was not restored"
grep -qx edited "$backups"/mise-locks-*/"$relative" || fail "edited sidecar was not backed up"
mv "$mise_home/locks" "$tmp/saved"
printf 'plain file\n' > "$mise_home/locks"
run
find "$backups" -name locks -type f -exec cat {} + | grep -qx 'plain file' || fail "plain file was not backed up"
mv "$mise_home/locks" "$tmp/second"
ln -s "$tmp/saved" "$mise_home/locks"
run
[[ ! -L "$mise_home/locks" && -f "$tmp/saved/local-only" ]] || fail "followed a destination symlink"

grep -q 'local-only' "$mise_home/config.toml" || fail "private global config was modified"

printf 'OK: global toolset runtime fixtures passed\n'
