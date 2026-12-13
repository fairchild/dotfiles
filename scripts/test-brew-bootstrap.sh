#!/usr/bin/env bash
#MISE description="Exercise the Homebrew .pkg bootstrap against fake macOS tools"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fakebin="$tmp/bin"
dotfiles="$tmp/dotfiles"
mkdir -p "$fakebin" "$dotfiles/home"
printf 'brew "tree"\n' > "$dotfiles/home/Brewfile"
printf 'fake Homebrew package\n' > "$tmp/Homebrew.pkg"
if command -v sha256sum >/dev/null 2>&1; then
	pkg_sha="$(sha256sum "$tmp/Homebrew.pkg" | awk '{print $1}')"
else
	pkg_sha="$(shasum -a 256 "$tmp/Homebrew.pkg" | awk '{print $1}')"
fi

write_pins() {
	cat > "$tmp/pins.toml" <<EOF
[mise]
version = "v0.0.0"

[homebrew]
version = "1.2.3"
pkg_url = "https://example.invalid/Homebrew.pkg"
sha256 = "$1"
team_id = "TEAM123456"
EOF
}

cat > "$fakebin/uname" <<'EOF'
#!/bin/sh
[ "${1:-}" = "-m" ] && { echo arm64; exit 0; }
echo Darwin
EOF
cat > "$fakebin/curl" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done
cp "$FAKE_PKG" "$out"
EOF
cat > "$fakebin/pkgutil" <<'EOF'
#!/bin/sh
printf 'Package "x.pkg":\n   Status: signed by a developer certificate issued by Apple for distribution\n'
[ "${FAKE_NOTARIZED:-1}" = 1 ] && printf '   Notarization: trusted by the Apple notary service\n'
printf '   Certificate Chain:\n    1. Developer ID Installer: Someone (%s)\n    2. Developer ID Certification Authority\n' "${FAKE_TEAM:-TEAM123456}"
EOF
cat > "$fakebin/spctl" <<'EOF'
#!/bin/sh
echo "accepted"
EOF
cat > "$fakebin/sudo" <<'EOF'
#!/bin/sh
if [ "$1" = "-n" ]; then [ "${FAKE_SUDO_CACHED:-1}" = 1 ]; exit; fi
[ "$1" = "/usr/sbin/installer" ] || exit 99
echo "$*" >> "$LOG"
mkdir -p "$DOTFILES_HOMEBREW_PREFIX/bin"
cat > "$DOTFILES_HOMEBREW_PREFIX/bin/brew" <<'BREW'
#!/bin/sh
case "$1" in
	shellenv) echo "export PATH=\"$(dirname "$0"):\$PATH\"" ;;
	--version) echo "Homebrew 1.2.3" ;;
	bundle) echo "bundle $*" >> "$LOG" ;;
esac
BREW
chmod +x "$DOTFILES_HOMEBREW_PREFIX/bin/brew"
EOF
chmod +x "$fakebin"/*

run() {
	local name="$1"; shift
	rm -rf "$tmp/prefix" "$tmp/log"; : > "$tmp/log"
	env -i HOME="$tmp" PATH="$fakebin:/usr/bin:/bin" MISE_ENV=mac-personal \
		DOTFILES_DIR="$dotfiles" DOTFILES_PINS_FILE="$tmp/pins.toml" \
		DOTFILES_HOMEBREW_PREFIX="$tmp/prefix" FAKE_PKG="$tmp/Homebrew.pkg" LOG="$tmp/log" "$@" \
		"$ROOT/scripts/install-brew.sh" > "$tmp/$name.out" 2>&1
}

expect_refusal() {
	local name="$1" message="$2"; shift 2
	if run "$name" "$@"; then
		echo "FAIL: $name: install-brew succeeded" >&2; cat "$tmp/$name.out" >&2; exit 1
	fi
	grep -q "$message" "$tmp/$name.out" || { echo "FAIL: $name: missing '$message'" >&2; cat "$tmp/$name.out" >&2; exit 1; }
	[[ ! -s "$tmp/log" ]] || { echo "FAIL: $name: installer ran" >&2; exit 1; }
	echo "OK: $name refused before running the installer"
}

write_pins "$pkg_sha"
run verified || { echo "FAIL: verified package did not install" >&2; cat "$tmp/verified.out" >&2; exit 1; }
grep -qE '^/usr/sbin/installer -pkg .+/Homebrew-1\.2\.3\.pkg -target /$' "$tmp/log" \
	|| { echo "FAIL: installer not run on the verified package" >&2; cat "$tmp/log" >&2; exit 1; }
grep -q "^bundle bundle --file=$dotfiles/home/Brewfile$" "$tmp/log" \
	|| { echo "FAIL: brew bundle did not run after the install" >&2; cat "$tmp/log" >&2; exit 1; }
echo "OK: verified package installed, then brew bundle ran"

expect_refusal unnotarized "not notarized" FAKE_NOTARIZED=0
expect_refusal wrong-team "not team TEAM123456" FAKE_TEAM=OTHER99999
write_pins "$(printf '0%.0s' {1..64})"
expect_refusal digest-mismatch "SHA-256 mismatch"
write_pins "$pkg_sha"

if ! { : </dev/tty; } 2>/dev/null; then
	run no-terminal FAKE_SUDO_CACHED=0 || { echo "FAIL: no-terminal run should skip, not fail" >&2; exit 1; }
	grep -q "needs your password" "$tmp/no-terminal.out" && [[ ! -s "$tmp/log" ]] \
		|| { echo "FAIL: no-terminal run did not skip the install" >&2; cat "$tmp/no-terminal.out" >&2; exit 1; }
	echo "OK: without a terminal or cached sudo, the install is skipped with instructions"
fi

# Only exact vetted names may reach brew.
printf 'brew "pwgen"\ncask "swiftbar"\n' > "$dotfiles/home/Brewfile.on-demand"
printf '#!/bin/sh\necho "$*" >> "$LOG"\n' > "$fakebin/brew"
printf '#!/bin/sh\nexit 1\n' > "$fakebin/gh"
chmod +x "$fakebin/brew" "$fakebin/gh"
on_demand() {
	PATH="$fakebin:$PATH" LOG="$tmp/packages" DOTFILES_DIR="$dotfiles" "$ROOT/scripts/brew-on-demand.sh" "$1"
}
if on_demand 'pwge.' >"$tmp/refused" 2>&1; then
	echo "FAIL: wildcard matched the package list" >&2
	exit 1
fi
[[ ! -e "$tmp/packages" ]]
on_demand pwgen
on_demand swiftbar
grep -qx 'install --formula pwgen' "$tmp/packages"
grep -qx 'install --cask swiftbar' "$tmp/packages"

printf 'OK: Homebrew bootstrap fixtures passed\n'
