#!/usr/bin/env bash
#MISE description="Verify public entrypoints, required paths, and fixture bootstrap"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBLIC_INSTALL_URL="https://raw.githubusercontent.com/fairchild/dotfiles/master/install.sh"
network=0

case "${1:-}" in
    "") ;;
    --network) network=1 ;;
    *) echo "usage: $0 [--network]" >&2; exit 2 ;;
esac

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

"$ROOT/scripts/check-repository-completeness.sh"

if grep -R -n -E 'raw\.githubusercontent\.com/fairchild/dotfiles/main' \
    "$ROOT/README.md" "$ROOT/install.sh" "$ROOT/docs" >/dev/null; then
    fail "public documentation still references the nonexistent main branch"
fi

grep -F "$PUBLIC_INSTALL_URL" "$ROOT/README.md" >/dev/null \
    || fail "README does not contain the canonical public install URL"
grep -F 'raw.githubusercontent.com/fairchild/dotfiles/master' "$ROOT/install.sh" >/dev/null \
    || fail "install.sh usage does not show the canonical master install URL"

sh -n "$ROOT/install.sh"
"$ROOT/scripts/test-install.sh"

if (( network )); then
    curl -fsSL --max-time 30 "$PUBLIC_INSTALL_URL" >/dev/null \
		|| fail "published installer URL did not resolve: $PUBLIC_INSTALL_URL"
    printf 'OK: published installer URL resolves\n'
fi

printf 'OK: public repository contract verified\n'
