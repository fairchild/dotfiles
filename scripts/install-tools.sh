#!/usr/bin/env bash
#MISE description="Install locked daily tools and publish on-demand commands as mise path tools"
set -euo pipefail

DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
SRC="$DOTFILES_DIR/home/.config/mise"
CONFIG="${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}"
RUNTIME="${XDG_DATA_HOME:-$HOME/.local/share}/dotfiles/mise"
BACKUPS="${DOTFILES_MIGRATION_BACKUP_ROOT:-$HOME/.local/share/dotfiles/migration-backups}"
MODE="${DOTFILES_BOOTSTRAP_PACKAGE_MODE:-install}"

if (( $# > 1 )) || [[ $# == 1 && "$1" != --include-lazy ]]; then
	echo "usage: $0 [--include-lazy]" >&2
	exit 2
fi

command -v mise >/dev/null || { echo "FAIL: run ./install.sh to install mise" >&2; exit 1; }
[[ -f "$SRC/conf.d/dotfiles.toml" && -f "$SRC/mise.lock" ]] || { echo "FAIL: missing public toolset" >&2; exit 1; }

# Resolve public requests outside the project, without importing private
# globals. A separate data directory keeps public bootstrap shims out of
# the normal shell. Never place, replace or relock a machine's global lock.
neutral="$(mktemp -d)"
trap 'rm -rf "$neutral"' EXIT
(
	cd "$neutral"
	unset MISE_GLOBAL_CONFIG_FILE MISE_CONFIG_FILE MISE_ENV
	export MISE_CONFIG_DIR="$SRC" MISE_DATA_DIR="$RUNTIME/data" MISE_LOCKED=1
	mise lock --global --check > "$neutral/lock-check" || { cat "$neutral/lock-check" >&2; exit 1; }
	if [[ "$MODE" != "check" ]]; then
		# gh authenticates the remaining GitHub API calls on a fresh machine.
		if [[ -z "${GITHUB_TOKEN:-}" ]]; then
			mise install --locked gh
			if gh_path="$(mise which gh)" && token="$("$gh_path" auth token 2>/dev/null)" && [[ -n "$token" ]]; then
				export GITHUB_TOKEN="$token"
			else
				echo "No gh sign-in yet. Run gh auth login if GitHub rate-limits the install." >&2
			fi
		fi
		mise install --locked "$@"
	fi

	# Keep bootstrap usable on the stock macOS Python. mise reads TOML
	# and applies OS filters. The registry owns command aliases (e.g. npm,
	# npx, pdftotext), with explicit lazy_bins for non-registry packages.
	python3 - "$SRC" "$RUNTIME" "$DOTFILES_DIR/scripts/managed-tool.sh" "$MODE" "$CONFIG/conf.d/dotfiles.toml" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

src, runtime, launcher = map(Path, sys.argv[1:4])
config = src / "conf.d/dotfiles.toml"
commands = runtime / "commands"
binaries = commands / "bin"
requests = commands / "requests"
installed = commands / "installed"
for directory in (binaries, requests, installed):
    directory.mkdir(parents=True, exist_ok=True)


def mise(*args):
    return subprocess.check_output(["mise", *args], text=True).strip()


registry = {entry["short"]: entry.get("bins") for entry in json.loads(mise("registry", "--json"))}
active = json.loads(mise("ls", "--current", "--json"))
launch = {}
daily = {}
missing = []
for tool, records in active.items():
    source = (records[0].get("source") or {}).get("path")
    if not source or Path(source).resolve() != config.resolve():
        continue
    # Read the boolean and string lists from mise's normalized tool entry.
    key = "tools." + json.dumps(tool)
    lines = mise("config", "get", "-f", str(config), key).splitlines()
    fields = dict(line.split(" = ", 1) for line in lines if " = " in line)
    if fields.get("lazy") == "true":
        names = json.loads(fields["lazy_bins"]) if "lazy_bins" in fields else registry[tool]
        if not names:
            raise SystemExit(f"No launch commands for {tool}")
        dependencies = json.loads(fields.get("depends", "[]"))
        for name in names:
            if not name or "/" in name or name in (".", ".."):
                raise SystemExit(f"Invalid command for {tool}")
            launch[name] = [tool, *dependencies]
    elif records[0]["installed"]:
        for item in json.loads(mise("bin-paths", "--json", tool)):
            launch[item["name"]] = [tool]
            daily[item["name"]] = Path(item["path"])
    else:
        missing.append(tool)

# Do not retire a working daily command in an offline sync. On migration
# we can't infer which old versions are active from the new public lock.
old = Path(sys.argv[5])
legacy = old.is_symlink() and old.resolve() == config.resolve()
lost = {link.name for link in installed.iterdir()} - daily.keys()
if missing and (sys.argv[4] != "check" or legacy or lost):
    raise SystemExit("Daily tools need downloads. Run mise run install:tools online. "
                     "Existing activation unchanged.")

for name, tools in launch.items():
    (requests / name).write_text("\n".join(tools) + "\n")
for folder, links in ((installed, daily), (binaries, dict.fromkeys(launch, launcher))):
    for name, target in links.items():
        link = folder / name
        if link.is_symlink() and os.readlink(link) != str(target):
            link.unlink()
        if not link.is_symlink():
            link.symlink_to(target)
    for link in folder.iterdir():
        if link.is_symlink() and link.name not in links:
            link.unlink()

# One local path tool keeps backend-specific archive layout out of the
# generated config. The go backend locks local paths as versions, without
# looking for a GitHub release named "path:..." during mise use -g. This
# never installs or invokes Go. Project and private requests come first.
target = runtime / "activation.toml"
location = str(commands)
if Path.home() in commands.parents:
    location = "~/" + str(commands.relative_to(Path.home()))
with tempfile.NamedTemporaryFile(mode="w", dir=runtime, delete=False) as staged:
    staged.write("# Generated by dotfiles. Put private choices in config.toml.\n")
    # Preserve the existing global supply-chain defaults. Only the tool
    # requests move out of the private lock's scope.
    settings = config.read_text().split("\n[settings]\n", 1)[1].split("\n[tools]\n", 1)[0]
    staged.write("[settings]\n" + settings + "\n")
    staged.write('[tools]\n"go:github.com/fairchild/dotfiles" = ' + json.dumps("path:" + location) + "\n")
os.replace(staged.name, target)
PY
)

# Only this link belongs to dotfiles. Upgrade the previous link in place.
# Old global mise.lock and locks/ may contain private requests. Leave them.
mkdir -p "$CONFIG/conf.d"
link="$CONFIG/conf.d/dotfiles.toml"
target="$RUNTIME/activation.toml"
if [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then
	echo "OK: $link -> $target"
else
	if [[ -L "$link" && "$(readlink "$link")" == "$SRC/conf.d/dotfiles.toml" ]]; then
		unlink "$link"
	elif [[ -e "$link" || -L "$link" ]]; then
		mkdir -p "$BACKUPS"
		backup="$(mktemp -d "$BACKUPS/mise-conf.d-dotfiles-XXXXXXXX")"
		mv "$link" "$backup/"
		echo "BACKED UP: $link -> $backup"
	fi
	ln -s "$target" "$link"
fi
(cd "$neutral" && mise reshim)
echo "OK: public toolset activated (mode $MODE). On-demand installs use the public lock."
