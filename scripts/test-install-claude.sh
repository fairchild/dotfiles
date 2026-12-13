#!/usr/bin/env bash
#MISE description="Exercise cloud bundle downloads and Git fallback without a network"
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf -- "$fixture"' EXIT
export HOME="$fixture/home" TMPDIR="$fixture/tmp files" DOTFILES_DIR="$fixture/files"
export MISE_ENV=cloud-vm GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_ALLOW_PROTOCOL=file
unset DOTFILES_DOTCLAUDE_BOOTSTRAP_URL DOTCLAUDE_BUNDLE_URL
mkdir -p "$HOME/.claude" "$TMPDIR" "$DOTFILES_DIR/scripts" "$fixture/bin"

# Only the fixture repository may be fetched. Exercise real Git archive and
# curl's file transport, including URL escaping and the exact release layout.
source_dir="$fixture/upstream"
git init -q -b main "$source_dir"
for entry in agents commands hooks scripts skills mods .claude-plugin; do
	mkdir "$source_dir/$entry"
	echo fixture > "$source_dir/$entry/example"
done
touch "$source_dir/CLAUDE.md" "$source_dir/settings.example.json" "$source_dir/excluded"
git -C "$source_dir" add .
git -C "$source_dir" -c user.name=fixture -c user.email=fixture@example.com commit -qm fixture
export REVISION
REVISION="$(git -C "$source_dir" rev-parse HEAD)"
git config --global "url.file://$source_dir.insteadOf" https://github.com/fairchild/dotclaude.git

# Force the Linux profile even on a Mac. Stand in for the downloaded bootstrap
# and record the calls. Failure is conveyed by status, even on exit zero.
printf '#!/bin/sh\necho Linux\n' > "$fixture/bin/uname"
printf '#!/bin/sh\nexit 1\n' > "$fixture/bin/claude"
printf '#!/bin/sh\necho linked >> "$HOME/events"\n' > "$DOTFILES_DIR/scripts/restore-shared-skills.sh"
cat > "$fixture/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ "$3" == -o ]]
cat > "$4" <<'BOOT'
set -euo pipefail
mkdir -p "$DOTCLAUDE_RUNTIME"
status="$DOTCLAUDE_RUNTIME/cloud-bootstrap.status"
if [[ "${DOTCLAUDE_BUNDLE_URL:-}" != file://* ]]; then
	echo primary >> "$HOME/events"
	echo "date $RESPONSE" > "$status"
	exit 0
fi
echo fallback >> "$HOME/events"
archive="$TMPDIR/check.tar.gz"
"$REAL_CURL" -fsS --proto '=file' "$DOTCLAUDE_BUNDLE_URL" -o "$archive"
[[ "$(tar -xOzf "$archive" REVISION)" == "$REVISION" ]]
for entry in CLAUDE.md agents commands hooks scripts skills mods .claude-plugin settings.example.json; do
	tar -tzf "$archive" "$entry" >/dev/null
done
if tar -tzf "$archive" excluded >/dev/null 2>&1; then exit 1; fi
rm "$archive"
echo "date ok $REVISION" > "$status"
BOOT
STUB
chmod +x "$fixture/bin/"* "$DOTFILES_DIR/scripts/restore-shared-skills.sh"
export REAL_CURL
REAL_CURL="$(command -v curl)"
export PATH="$fixture/bin:$PATH"

check() {
	local expected="$1" result="$2" actual
	: > "$HOME/events"
	"$root/scripts/install-claude.sh" > "$HOME/log" 2>&1
	actual="$(paste -sd, "$HOME/events")"
	if [[ "$expected" != "$actual" ]] || ! grep -Fq "$result" "$HOME/log"; then
		cat "$HOME/log" >&2
		echo "FAIL: expected $expected, observed $actual" >&2
		exit 1
	fi
	[[ -z "$(ls -A "$TMPDIR")" ]]
}

export RESPONSE="ok release"
check primary,linked "ok release"
RESPONSE="failed: download: HTTP 618"
check primary,fallback,linked "ok $REVISION"
DOTCLAUDE_BUNDLE_URL=https://example.invalid/custom check primary 'WARN:'
DOTFILES_DOTCLAUDE_BOOTSTRAP_URL=https://example.invalid/script check primary 'WARN:'
RESPONSE="failed: settings: invalid JSON" check primary 'WARN:'
mv "$source_dir" "$fixture/offline"
check primary 'could not build dotclaude bundle'
mkdir "$HOME/.claude/.git"
check "" 'leaving it alone'
echo "OK: cloud download, recovery, overrides and failure paths passed"
