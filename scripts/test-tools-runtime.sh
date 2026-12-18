#!/usr/bin/env bash
#MISE description="Exercise managed installs and native mise precedence in an isolated HOME"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
cd "$tmp"
unset MISE_CONFIG_DIR MISE_DATA_DIR MISE_STATE_DIR MISE_CACHE_DIR MISE_LOCKED MISE_GLOBAL_CONFIG_FILE MISE_CONFIG_FILE
unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME DOTFILES_MIGRATION_BACKUP_ROOT
export HOME="$tmp/new home" DOTFILES_BOOTSTRAP_PACKAGE_MODE=check MISE_OFFLINE=1
export DOTFILES_DIR="$HOME/.config/dotfiles"
src="$DOTFILES_DIR/home/.config/mise"
private="$HOME/.config/mise"
managed="$HOME/.local/share/dotfiles/mise"
shims="$HOME/.local/share/mise/shims"
mkdir -p "$DOTFILES_DIR/scripts" "$(dirname "$src")"
cp -R "$ROOT/home/.config/mise" "$src"
cp "$ROOT/scripts/managed-tool.sh" "$DOTFILES_DIR/scripts/"
install_tools() { "$ROOT/scripts/install-tools.sh"; }

# A clean bootstrap gives every supported command a launcher without
# putting the public version graph in the private config directory.
install_tools
[[ ! -e "$private/mise.lock" && ! -e "$private/locks" ]]
[[ "$(readlink "$private/conf.d/dotfiles.toml")" == "$managed/activation.toml" ]]
for cmd in node npm pdftotext markdownlint yazi; do
	[[ -x "$shims/$cmd" && "$(mise which "$cmd")" == "$managed/commands/bin/$cmd" ]]
done
printf 'npm:@steipete/summarize\nnode\nffmpeg\n' | cmp - "$managed/commands/requests/summarize"
cp "$managed/activation.toml" "$tmp/activation"
install_tools
cmp "$tmp/activation" "$managed/activation.toml"
echo "PASS: clean bootstrap and repeat activation expose registry aliases and explicit dependencies"

# Use a local Node stand-in at the version the real mise lock selects.
# The launcher must restore caller settings before exec.
version="$(MISE_CONFIG_DIR="$src" MISE_DATA_DIR="$managed/data" MISE_LOCKED=1 mise tool node --active)"
binary="$managed/data/installs/node/$version/bin/node"
mkdir -p "$(dirname "$binary")"
cat > "$binary" <<'SH'
#!/usr/bin/env bash
set -eu
[[ -z "${MISE_CONFIG_DIR+x}${MISE_DATA_DIR+x}${MISE_LOCKED+x}" ]]
[[ "$PWD" == "$1" && "$2" == "two words" ]]
echo managed
SH
chmod +x "$binary"
[[ "$("$shims/node" "$PWD" "two words")" == managed ]]
[[ "$(mise x -- node "$PWD" "two words")" == managed ]]
echo "PASS: ordinary shim and mise exec preserve arguments, cwd and private mise environment"

# An explicit private relock must also work. Some backends try to download
# a release literally named path:... in this case. Use a separate scratch
# config for this destructive test and keep the fixture itself clean.
mkdir -p relock/conf.d
cp "$managed/activation.toml" relock/conf.d/dotfiles.toml
MISE_CONFIG_DIR="$tmp/relock" mise lock --global > relock.log 2>&1 || { cat relock.log >&2; exit 1; }
MISE_CONFIG_DIR="$tmp/relock" mise lock --global --check >> relock.log 2>&1
echo "PASS: the activation can participate in private relocks offline"

# Upgrade from the former link and a locally edited global lock. The private
# sidecar deliberately occupies a path that also exists in the public graph.
unlink "$private/conf.d/dotfiles.toml"
ln -s "$src/conf.d/dotfiles.toml" "$private/conf.d/dotfiles.toml"
mkdir -p "$private/locks/git-filter-repo/2.47.0" "$HOME/local/bin" "$HOME/project/bin" project
printf 'local graph\n' > "$private/locks/git-filter-repo/2.47.0/uv.lock"
printf 'lockfile_version = 5\n# machine-local\n' > "$private/mise.lock"
printf '[tools]\nnode = "path:~/local"\n' > "$private/config.toml"
printf '[tools]\nnode = "path:~/project"\n' > project/mise.toml
for owner in local project; do
	printf '#!/bin/sh\necho %s\n' "$owner" > "$HOME/$owner/bin/node"
	chmod +x "$HOME/$owner/bin/node"
done
cp -R "$private" before
if install_tools > migration 2>&1; then
	echo "FAIL: retired the former setup without installing daily tools" >&2
	exit 1
fi
grep -Fq 'Existing activation unchanged' migration
[[ "$(readlink "$private/conf.d/dotfiles.toml")" == "$src/conf.d/dotfiles.toml" ]]
unlink "$private/conf.d/dotfiles.toml"
install_tools
[[ "$("$shims/node")" == local ]]
(
	cd project
	mise trust mise.toml
	[[ "$("$shims/node")" == project && "$(MISE_LOCKED=1 mise x -- node)" == project ]]
)
echo "PASS: project selection wins over private selection and the managed fallback"

# A daily executable must also respect a missing selection in an activated
# shell. Otherwise a project pin is silently replaced by the public binary.
version="$(MISE_CONFIG_DIR="$src" MISE_DATA_DIR="$managed/data" MISE_LOCKED=1 mise tool bun --active)"
daily="$managed/data/installs/bun/$version/bin/bun"
mkdir -p "$(dirname "$daily")"
printf '#!/bin/sh\necho daily\n' > "$daily"
chmod +x "$daily"
install_tools
[[ "$("$shims/bun")" == daily ]]
mkdir -p "$HOME/.local/bin"
ln -s "$(command -v mise)" "$HOME/.local/bin/mise"
[[ "$(env -i HOME="$HOME" PATH=/usr/bin:/bin "$shims/bun")" == daily ]]
(
	cd project
	printf 'bun = "1.1.1"\n' >> mise.toml
	mise trust mise.toml
	eval "$(mise env -s bash)"
	if bun --version > result 2>&1; then
		echo "FAIL: used the public binary instead of the missing project pin" >&2
		exit 1
	fi
	grep -Fq 'Missing selected bun' result
)
# Simulate a lock advance where the new version hasn't downloaded yet.
mv "$managed/data/installs/bun/$version" "$tmp/old-bun"
if install_tools > refresh 2>&1; then
	echo "FAIL: offline refresh removed an existing daily command" >&2
	exit 1
fi
grep -Fq 'Existing activation unchanged' refresh
[[ -L "$managed/commands/installed/bun" && -x "$shims/bun" ]]
mv "$tmp/old-bun" "$managed/data/installs/bun/$version"
[[ "$("$shims/bun")" == daily ]]
echo "PASS: offline upgrades retain the previous activation and missing daily pins fail"

# A config ahead of its lock must fail on first use even outside a project.
sed 's/^yazi = { version = "[^"]*"/yazi = { version = "999"/' "$src/conf.d/dotfiles.toml" > changed
mv changed "$src/conf.d/dotfiles.toml"
if "$shims/yazi" --version > failure 2>&1; then
	echo "FAIL: installed an unlocked version" >&2
	exit 1
fi
grep -q 'not in the lockfile' failure || { cat failure >&2; exit 1; }
cmp "$ROOT/home/.config/mise/mise.lock" "$src/mise.lock"
diff -r "$ROOT/home/.config/mise/locks" "$src/locks"
cmp before/config.toml "$private/config.toml"
cmp before/mise.lock "$private/mise.lock"
diff -r before/locks "$private/locks"
echo "PASS: stale public input refused and both public and private locks unchanged"

cp "$ROOT/home/.config/mise/conf.d/dotfiles.toml" "$src/conf.d/dotfiles.toml"
unlink "$private/conf.d/dotfiles.toml"
printf '# hand-written\n' > "$private/conf.d/dotfiles.toml"
install_tools
grep -qx '# hand-written' "$HOME"/.local/share/dotfiles/migration-backups/mise-conf.d-dotfiles-*/dotfiles.toml
echo "PASS: unknown config collision backed up"
