#!/usr/bin/env bash
# Invoked through a generated mise path tool. Only a selected public tool
# reaches this point. Private and project requests use normal mise selection.
set -euo pipefail

# launchd can call the bun shim with only /usr/bin and /bin on PATH.
mise_bin="$HOME/.local/bin/mise"
[[ -x "$mise_bin" ]] || mise_bin="$(command -v mise)"

directory="${0%/bin/*}"
command="${0##*/}"
launcher="$(readlink "$0")"
src="${launcher%/scripts/*}/home/.config/mise"
runtime="${directory%/commands}"
[[ -s "$directory/requests/$command" && -f "$src/mise.lock" ]] || { echo "Run mise run install:tools in dotfiles" >&2; exit 1; }

# In an activated shell a configured but missing version can leave the
# fallback on PATH. Don't silently substitute a different version.
requests=()
while IFS= read -r tool; do requests+=("$tool"); done < "$directory/requests/$command"
# Avoid network or recursion when gh itself answers credential_command.
selection="$(MISE_OFFLINE=1 "$mise_bin" tool "${requests[0]}" --requested)"
if [[ "$selection" != "[none]" ]]; then
	echo "Missing selected ${requests[0]} ($selection). Run mise install ${requests[0]} in this directory." >&2
	exit 1
fi

# Daily tools are already installed. Going through the same selection
# check prevents a missing project pin from running a different binary.
if [[ -L "$directory/installed/$command" ]]; then
	exec "$directory/installed/$command" "$@"
fi

# Resolve the binary in a subshell. The program gets the caller's working
# directory, arguments and environment, including its own mise settings.
binary="$(
	set -e
	neutral="$(mktemp -d)"
	trap 'rm -rf "$neutral"' EXIT
	cd "$neutral"
	unset MISE_GLOBAL_CONFIG_FILE MISE_CONFIG_FILE MISE_ENV
	export MISE_CONFIG_DIR="$src" MISE_DATA_DIR="$runtime/data" MISE_LOCKED=1
	export PATH="${mise_bin%/*}:$PATH"
	"$mise_bin" install --locked --quiet "${requests[@]}" >&2
	"$mise_bin" which "$command"
)"
exec "$binary" "$@"
