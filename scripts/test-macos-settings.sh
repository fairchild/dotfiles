#!/usr/bin/env bash
#MISE description="Exercise the always-on Mac settings check and apply against fake macOS tools"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/macos-settings.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fakebin="$tmp/bin"
state="$tmp/state"
mkdir -p "$fakebin" "$state/defaults"
export FAKE_STATE="$state" LOG="$tmp/log"

cat > "$fakebin/uname" <<'EOF'
#!/bin/sh
echo "${FAKE_UNAME:-Darwin}"
EOF
cat > "$fakebin/sudo" <<'EOF'
#!/bin/sh
[ "$1" = "-v" ] && exit 0
echo "sudo $*" >> "$LOG"
exec "$@"
EOF
cat > "$fakebin/killall" <<'EOF'
#!/bin/sh
echo "killall $*" >> "$LOG"
EOF
# pmset keeps one "key value" per line in $FAKE_STATE/power.
cat > "$fakebin/pmset" <<'EOF'
#!/bin/sh
if [ "$1" = "-g" ] && [ "$2" = "batt" ]; then
	if [ "${FAKE_BATTERY:-0}" = 1 ]; then echo " -InternalBattery-0 (id=1) 80%; charging"; else echo "Now drawing from 'AC Power'"; fi
	exit 0
fi
if [ "$1" = "-g" ] && [ "$2" = "custom" ]; then
	echo "AC Power:"
	sed 's/^/ /' "$FAKE_STATE/power"
	exit 0
fi
if [ "$1" = "-a" ]; then
	shift
	while [ $# -gt 1 ]; do
		grep -v "^$1 " "$FAKE_STATE/power" > "$FAKE_STATE/power.new" || true
		echo "$1 $2" >> "$FAKE_STATE/power.new"
		mv "$FAKE_STATE/power.new" "$FAKE_STATE/power"
		shift 2
	done
	exit 0
fi
exit 99
EOF
cat > "$fakebin/socketfilterfw" <<'EOF'
#!/bin/sh
case "$1" in
	--getglobalstate) if [ -f "$FAKE_STATE/fw" ]; then echo "Firewall is enabled. (State = 1)"; else echo "Firewall is disabled. (State = 0)"; fi ;;
	--getstealthmode) if [ -f "$FAKE_STATE/stealth" ]; then echo "Firewall stealth mode is on"; else echo "Firewall stealth mode is off"; fi ;;
	--setglobalstate) touch "$FAKE_STATE/fw" ;;
	--setstealthmode) touch "$FAKE_STATE/stealth" ;;
	--setallowsigned|--setallowsignedapp) ;;
	*) exit 99 ;;
esac
EOF
# defaults stores each key as a file under $FAKE_STATE/defaults.
cat > "$fakebin/defaults" <<'EOF'
#!/bin/sh
[ "$1" = "-currentHost" ] && shift
op="$1" domain="$(echo "$2" | tr '/' '_')" key="$3"
f="$FAKE_STATE/defaults/$domain.$key"
case "$op" in
	read) [ -f "$f" ] && cat "$f" || exit 1 ;;
	write) if [ "$5" = true ]; then echo 1 > "$f"; else echo 0 > "$f"; fi ;;
	*) exit 99 ;;
esac
EOF
chmod +x "$fakebin"/*

export PATH="$fakebin:$PATH"
export DOTFILES_PMSET="$fakebin/pmset"
export DOTFILES_SOCKETFILTERFW="$fakebin/socketfilterfw"
export DOTFILES_DEFAULTS="$fakebin/defaults"

fail() { echo "FAIL: $*" >&2; exit 1; }

# A Mac on Apple's desktop defaults.
printf '%s\n' "sleep 1" "disksleep 10" "displaysleep 30" "womp 1" "autorestart 0" "powernap 1" "tcpkeepalive 1" > "$state/power"
echo 1 > "$state/defaults/_Library_Preferences_com.apple.SoftwareUpdate.AutomaticallyInstallMacOSUpdates"

out="$("$SCRIPT" 2>&1)" && fail "check passed on a default Mac"
grep -q '^DIFF  power sleep .* 1, want 0' <<<"$out" || fail "check missed sleep: $out"
grep -q '^DIFF  firewall ' <<<"$out" || fail "check missed the firewall: $out"
grep -q '^DIFF  AirPlay Receiver .*macOS default' <<<"$out" || fail "check missed AirPlay: $out"
[[ ! -s "$LOG" ]] || fail "check changed something: $(cat "$LOG")"
echo "OK: check reports drift and changes nothing"

"$SCRIPT" --apply >/dev/null || fail "apply did not converge"
grep -q '^sudo .*pmset -a sleep 0' "$LOG" || fail "apply did not set power"
grep -q 'killall ControlCenter' "$LOG" || fail "apply did not restart Control Center"
"$SCRIPT" --check >/dev/null || fail "check after apply still reports drift"
echo "OK: apply converges and check then passes"

: > "$LOG"
out="$("$SCRIPT" --apply)"
grep -q 'nothing to change' <<<"$out" || fail "second apply was not a no-op: $out"
[[ ! -s "$LOG" ]] || fail "second apply changed something: $(cat "$LOG")"
echo "OK: apply on a converged Mac changes nothing"

FAKE_BATTERY=1 "$SCRIPT" --apply >/dev/null 2>&1 && fail "apply ran on a laptop"
[[ ! -s "$LOG" ]] || fail "laptop refusal changed something"
echo "OK: refuses a Mac with a battery"

FAKE_UNAME=Linux "$SCRIPT" >/dev/null 2>&1 && fail "ran on Linux"
"$SCRIPT" --bogus >/dev/null 2>&1 && fail "accepted an unknown flag"
echo "OK: refuses Linux and unknown flags"

echo "OK: macOS settings fixtures passed"
