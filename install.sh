#!/bin/sh
# install.sh — bootstrap entry point. Idempotent.
#
# Usage:
#     curl -fsSL https://raw.githubusercontent.com/fairchild/dotfiles/master/install.sh | sh
#
# Steps:
#   1. Detect OS + arch + profile (mac-personal, codespace, cloud-vm).
#   2. Check that git works (on a fresh Mac it needs the Command Line Tools
#      and an accepted Xcode license).
#   3. Clone the repo to ~/.config/dotfiles if absent (never updates an
#      existing checkout), and check out DOTFILES_GIT_REF when given.
#   4. Read the pinned mise version and SHA-256 from that checkout's
#      install/pins.toml, so the pins and the code they protect come from the
#      same commit. Nothing is fetched from a branch tip at install time.
#   5. Download mise, verify it, and install it to ~/.local/bin/mise.
#   6. Hand off to `mise run bootstrap` inside the clone.
#
# Anything beyond mise + git is the bootstrap task's problem, not this script's.
# This file stays POSIX sh — no bash-isms — so it runs on stripped-down VMs.

set -eu

REPO_URL="${DOTFILES_REPO_URL:-https://github.com/fairchild/dotfiles.git}"
DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
GIT_REF="${DOTFILES_GIT_REF:-}"
LOCAL_BIN="$HOME/.local/bin"

log()  { printf '\033[36m==>\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[31mFAIL:\033[0m %s\n' "$*" >&2; exit 1; }

# --- 1. detect platform ---
case "$(uname -s)" in
    Darwin) os="macos" ;;
    Linux)  os="linux" ;;
    *)      fail "unsupported OS: $(uname -s)" ;;
esac

case "$(uname -m)" in
    x86_64|amd64)   arch="x64" ;;
    arm64|aarch64)  arch="arm64" ;;
    *) fail "unsupported arch: $(uname -m)" ;;
esac

platform="$os-$arch"

# Pick a profile so subsequent `mise run bootstrap` knows what we're on.
if [ -n "${DOTFILES_PROFILE:-}" ]; then
    profile="$DOTFILES_PROFILE"
elif [ -n "${CODESPACES:-}" ]; then
    profile="codespace"
elif [ "$os" = "macos" ]; then
    profile="mac-personal"
else
    profile="cloud-vm"
fi

case "$os:$profile" in
    macos:mac-personal|linux:codespace|linux:cloud-vm) ;;
    *) fail "unsupported platform/profile pair: $os/$profile" ;;
esac
export MISE_ENV="$profile"
log "platform=$platform profile=$profile"

# --- 2. git preflight ---
if ! git --version >/dev/null 2>&1; then
    if [ "$os" = "macos" ]; then
        fail "git does not run yet. On a fresh Mac:
       xcode-select --install          # Command Line Tools, if missing
       sudo xcodebuild -license        # only if full Xcode is installed
       Then run this installer again."
    fi
    fail "git is not installed; install it with the system package manager first"
fi

# --- 3. clone repo ---
if [ -d "$DOTFILES_DIR/.git" ]; then
    log "$DOTFILES_DIR already present — leaving as-is (run \`mise run sync\` to update)"
else
    if [ -e "$DOTFILES_DIR" ]; then
        fail "$DOTFILES_DIR exists but is not a git checkout — refusing to overwrite"
    fi
    log "cloning $REPO_URL → $DOTFILES_DIR"
    mkdir -p "$(dirname "$DOTFILES_DIR")"
    git clone "$REPO_URL" "$DOTFILES_DIR"
fi

if [ -n "$GIT_REF" ]; then
    log "checking out exact source ref $GIT_REF"
    git -C "$DOTFILES_DIR" fetch --depth=1 origin "$GIT_REF"
    git -C "$DOTFILES_DIR" checkout --detach FETCH_HEAD
    export DOTFILES_EXPECTED_GIT_REF="$GIT_REF"
fi

# --- 4. pin lookup, from the checkout ---
# DOTFILES_PINS_FILE exists for the isolated installer fixture; a normal
# install reads the pins committed beside this script's source.
PINS_FILE="${DOTFILES_PINS_FILE:-$DOTFILES_DIR/install/pins.toml}"
[ -f "$PINS_FILE" ] || fail "pin file missing: $PINS_FILE"

# Don't depend on a TOML parser — pins.toml is small, awk is enough.
mise_version="$(awk -F'"' '/^version/ {print $2; exit}' "$PINS_FILE")"
[ -n "$mise_version" ] || fail "could not parse mise version from $PINS_FILE"

expected_sha="$(awk -v key="\"$platform\"" '$1 == key { gsub(/"/, "", $3); print $3; exit }' "$PINS_FILE")"
[ -n "$expected_sha" ] || fail "no SHA256 pinned for platform $platform in $PINS_FILE"

log "pinning mise $mise_version ($platform) from $(git -C "$DOTFILES_DIR" rev-parse --short HEAD 2>/dev/null || echo "$PINS_FILE")"

# --- 5. download + verify mise ---
binary_name="mise-$mise_version-$platform"
download_url="${DOTFILES_MISE_DOWNLOAD_URL:-https://github.com/jdx/mise/releases/download/$mise_version/$binary_name}"

mkdir -p "$LOCAL_BIN"
mise_target="$LOCAL_BIN/mise"

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        fail "no sha256sum or shasum available — cannot verify download"
    fi
}

# An existing binary is reused only when its bytes match the pin, not merely
# its reported version.
if [ -x "$mise_target" ] && [ "$(sha256_of "$mise_target")" = "$expected_sha" ]; then
    log "mise $mise_version already installed at $mise_target (verified)"
else
    download_tmp="$(mktemp)"
    trap 'rm -f "$download_tmp"' EXIT INT TERM
    log "downloading $download_url"
    curl -fsSL "$download_url" -o "$download_tmp" || fail "download failed"

    actual_sha="$(sha256_of "$download_tmp")"
    if [ "$actual_sha" != "$expected_sha" ]; then
        rm -f "$download_tmp"
        fail "SHA256 mismatch
       expected: $expected_sha
       got:      $actual_sha
       Refusing to install. Verify install/pins.toml is current; the bumper
       workflow re-verifies the release signature before changing it."
    fi

    chmod +x "$download_tmp"
    mv "$download_tmp" "$mise_target"
    trap - EXIT INT TERM
    log "installed mise $mise_version → $mise_target (verified)"
fi

# Make sure subsequent commands see it.
case ":$PATH:" in
    *":$LOCAL_BIN:"*) ;;
    *) PATH="$LOCAL_BIN:$PATH"; export PATH ;;
esac

# --- 6. hand off to mise run bootstrap ---
cd "$DOTFILES_DIR"
log "trusting cloned mise configuration"
"$mise_target" trust "$DOTFILES_DIR/.mise.toml"
log "handing off to: mise run bootstrap (profile=$profile)"
exec "$mise_target" run bootstrap
