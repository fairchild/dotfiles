#!/usr/bin/env bash
#MISE description="Link the public global mise toolset, place its lockfile, and install tier 1"
set -euo pipefail

# Public source:   home/.config/mise/conf.d/dotfiles.toml, mise.lock, locks/
# Runtime:         ~/.config/mise/conf.d/dotfiles.toml  (read-only link)
#                  ~/.config/mise/mise.lock, locks/     (generated copies)
#                  ~/.config/mise/config.toml           (private; never touched)
#
# mise never writes conf.d fragments, so the public toolset can be a link. It
# does write the lockfile, which every global config file shares, so the
# runtime lockfile is a copy: replaced while it still matches what this
# installer last placed, and backed up first when something else changed it.

DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
SRC="$DOTFILES_DIR/home/.config/mise"
MISE_HOME="${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
MIGRATION_ROOT="${DOTFILES_MIGRATION_BACKUP_ROOT:-$HOME/.local/share/dotfiles/migration-backups}"
LOCK_RECORD="$STATE_DIR/mise-lock.sha256"
MODE="${DOTFILES_BOOTSTRAP_PACKAGE_MODE:-install}"

for required in "$SRC/conf.d/dotfiles.toml" "$SRC/mise.lock"; do
	[[ -f "$required" ]] || { echo "FAIL: $required missing — repo is incomplete" >&2; exit 1; }
done

sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{print $1}'
	else
		shasum -a 256 "$1" | awk '{print $1}'
	fi
}

backup_path() {
	local path="$1" label="$2" backup
	mkdir -p "$MIGRATION_ROOT"
	backup="$MIGRATION_ROOT/${label}-$(date -u +%Y%m%dT%H%M%SZ)-$$"
	mv "$path" "$backup"
	echo "BACKED UP: $path -> $backup" >&2
}

mkdir -p "$MISE_HOME/conf.d" "$STATE_DIR"

# --- public toolset: read-only link ---
link="$MISE_HOME/conf.d/dotfiles.toml"
target="$SRC/conf.d/dotfiles.toml"
if [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then
	echo "OK: $link -> $target"
else
	if [[ -e "$link" || -L "$link" ]]; then
		backup_path "$link" "mise-conf.d-dotfiles"
	fi
	ln -s "$target" "$link"
	echo "LINKED: $link -> $target"
fi

# --- lockfile: generated copy ---
lock="$MISE_HOME/mise.lock"
want="$(sha256_of "$SRC/mise.lock")"
placed="$(cat "$LOCK_RECORD" 2>/dev/null || true)"
if [[ -f "$lock" && ! -L "$lock" ]]; then
	have="$(sha256_of "$lock")"
	if [[ "$have" == "$want" ]]; then
		echo "OK: $lock matches the public lockfile"
	elif [[ -n "$placed" && "$have" == "$placed" ]]; then
		cp "$SRC/mise.lock" "$lock"
		echo "UPDATED: $lock from the public lockfile"
	else
		backup_path "$lock" "mise-lock"
		cp "$SRC/mise.lock" "$lock"
		echo "WARN: $lock had changes this installer did not make (machine-local global" >&2
		echo "      tools?). Backed up and replaced; mise relocks local tools on their next install." >&2
	fi
else
	if [[ -e "$lock" || -L "$lock" ]]; then
		backup_path "$lock" "mise-lock-path"
	fi
	cp "$SRC/mise.lock" "$lock"
	echo "PLACED: $lock from the public lockfile"
fi
printf '%s\n' "$want" > "$LOCK_RECORD"

# mise also puts private package graphs here. Walk the public paths in
# parent-first order, backing up conflicts before descending or copying.
if [[ -d "$SRC/locks" ]]; then
	backup=""
	while IFS= read -r -d '' source; do
		relative="${source#"$SRC/"}"
		target="$MISE_HOME/$relative"
		if [[ ! -L "$target" ]]; then
			[[ -d "$source" && -d "$target" ]] && continue
			if [[ -f "$source" && -f "$target" ]] && cmp -s "$source" "$target"; then
				continue
			fi
		fi
		if [[ -e "$target" || -L "$target" ]]; then
			mkdir -p "$MIGRATION_ROOT"
			[[ -n "$backup" ]] || backup="$(mktemp -d "$MIGRATION_ROOT/mise-locks-XXXXXXXX")"
			mkdir -p "$backup/$(dirname "$relative")"
			mv "$target" "$backup/$relative"
			echo "BACKED UP: $target -> $backup/$relative"
		fi
		if [[ -d "$source" ]]; then
			mkdir "$target"
		else
			cp "$source" "$target"
		fi
	done < <(find "$SRC/locks" -print0)
	echo "OK: placed public dependency graphs in $MISE_HOME/locks"
fi

if [[ "$MODE" == "check" ]]; then
	echo "OK: toolset linked and lockfile placed (installation intentionally skipped)"
	exit 0
fi

command -v mise >/dev/null 2>&1 || { echo "FAIL: mise not on PATH (run ./install.sh first)" >&2; exit 1; }

# The runtime merges the public toolset with private requests that are
# intentionally absent from the public lock. Resolve only the shipped
# toolset, outside any project. Keep the ordinary data directory and shims.
(
	neutral="$(mktemp -d)"
	trap 'rm -rf "$neutral"' EXIT
	cd "$neutral"
	unset MISE_GLOBAL_CONFIG_FILE MISE_CONFIG_FILE
	export MISE_CONFIG_DIR="$SRC"
	export MISE_LOCKED=1

	# The toolset's github.credential_command asks gh for a token, but on the first
	# run gh isn't installed yet. Install it first and hand its token over, because
	# without one, mise's attestation and provenance checks hit GitHub's anonymous
	# limit of 60 API requests an hour, which one full install can exceed.
	#
	# --locked matters: `mise install <tool>` without it rewrites the whole global
	# lockfile and moves other tools' conda dependencies (ffmpeg's) to newer builds.
	if [[ -z "${GITHUB_TOKEN:-}" ]]; then
		mise install --locked gh
		if gh_path="$(mise which gh)" && token="$("$gh_path" auth token 2>/dev/null)" && [[ -n "$token" ]]; then
			export GITHUB_TOKEN="$token"
			echo "OK: using the gh sign-in for GitHub API requests"
		else
			echo "WARN: gh is not signed in; installs use GitHub's anonymous rate limit." >&2
			echo "      Run \`gh auth login\`, then \`mise run install:tools\` again if this fails." >&2
		fi
	fi

	# Installs every non-lazy tool from the lockfile. Lazy (tier 3) tools get
	# bootstrap shims and install on first use.
	mise install --locked
)
mise reshim
echo "OK: tier 1 installed; tier 3 tools install on first use (\`mise install --include-lazy\` installs them now)"
