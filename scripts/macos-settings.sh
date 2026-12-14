#!/usr/bin/env bash
#MISE description="Check or apply the always-on desktop Mac settings (power, firewall, AirPlay, updates)"
set -euo pipefail

# An always-on desktop Mac (a Mac Studio or mini that other machines reach)
# needs a few settings a laptop doesn't: it never sleeps, comes back after a
# power cut, keeps its firewall on and installs security fixes by itself while
# leaving macOS upgrades to you. Bootstrap never runs this; a Mac someone
# carries around keeps Apple's defaults.
#
#   macos-settings.sh            report each setting, change nothing (default)
#   macos-settings.sh --check    the same, named
#   macos-settings.sh --apply    set what differs; asks for your password once
#
# Hostname and Remote Login are left alone. Naming a machine is a one-line
# scutil call (docs/new-mac.md), and whether to open SSH, and to whom, belongs
# to whatever manages that host's access.

MODE="${1:---check}"
case "$MODE" in
	--check|--apply) ;;
	*) echo "usage: $0 [--check|--apply]" >&2; exit 2 ;;
esac

if [[ "$(uname)" != "Darwin" ]]; then
	echo "FAIL: macOS settings only apply on macOS" >&2
	exit 2
fi

PMSET="${DOTFILES_PMSET:-/usr/bin/pmset}"
FW="${DOTFILES_SOCKETFILTERFW:-/usr/libexec/ApplicationFirewall/socketfilterfw}"
DEFAULTS="${DOTFILES_DEFAULTS:-/usr/bin/defaults}"
SU_PLIST=/Library/Preferences/com.apple.SoftwareUpdate

# A laptop on battery should sleep. Refuse rather than guess.
if "$PMSET" -g batt | grep -q 'InternalBattery'; then
	echo "FAIL: this Mac has a battery; these settings are for an always-on desktop" >&2
	exit 2
fi

# The desired values. Each pair is <pmset key> <value>.
POWER=(sleep 0 disksleep 0 displaysleep 15 womp 1 autorestart 1 powernap 0 tcpkeepalive 1)

drift=0
report() { # <ok|DIFF|??> <name> <detail>
	printf '%-5s %-40s %s\n' "$1" "$2" "$3"
	[[ "$1" == ok ]] || drift=1
}

# The AC Power section of `pmset -g custom` is what -a and -c set on a desktop.
power_now="$("$PMSET" -g custom | awk '/^AC Power:/{on=1; next} /^[^ ]/{on=0} on{print $1, $2}')"
power_value() { awk -v k="$1" '$1 == k {print $2}' <<<"$power_now"; }

check_power() {
	local i key want have
	for ((i = 0; i < ${#POWER[@]}; i += 2)); do
		key="${POWER[i]}" want="${POWER[i + 1]}"
		have="$(power_value "$key")"
		if [[ -z "$have" ]]; then
			report '??' "power $key" "not reported by pmset; want $want"
		elif [[ "$have" == "$want" ]]; then
			report ok "power $key" "$have"
		else
			report DIFF "power $key" "$have, want $want"
		fi
	done
}

check_firewall() {
	local state stealth
	state="$("$FW" --getglobalstate 2>&1 || true)"
	if grep -qE 'State = [12]' <<<"$state"; then
		report ok "firewall" "on"
	else
		report DIFF "firewall" "off, want on"
	fi
	stealth="$("$FW" --getstealthmode 2>&1 || true)"
	if grep -qiE '\b(on|enabled)\b' <<<"$stealth"; then
		report ok "firewall stealth mode" "on"
	else
		report DIFF "firewall stealth mode" "off, want on"
	fi
}

# Reads a defaults key, or prints "unset".
read_default() { "$DEFAULTS" "$@" 2>/dev/null || echo unset; }

check_airplay() {
	local have
	have="$(read_default -currentHost read com.apple.controlcenter AirplayRecieverEnabled)"
	if [[ "$have" == 0 ]]; then
		report ok "AirPlay Receiver" "off (ports 5000 and 7000 free)"
	else
		[[ "$have" == 1 ]] && have=on
		[[ "$have" == unset ]] && have="on (macOS default)"
		report DIFF "AirPlay Receiver" "$have, want off"
	fi
}

check_updates() {
	local key want have
	for pair in AutomaticCheckEnabled:1 CriticalUpdateInstall:1 AutomaticallyInstallMacOSUpdates:0; do
		key="${pair%%:*}" want="${pair#*:}"
		have="$(read_default read "$SU_PLIST" "$key")"
		if [[ "$have" == "$want" ]]; then
			report ok "updates $key" "$have"
		else
			report DIFF "updates $key" "$have, want $want"
		fi
	done
}

check_all() {
	drift=0
	check_power
	check_firewall
	check_airplay
	check_updates
}

check_all
if [[ "$MODE" == --check ]]; then
	if ((drift)); then
		echo "Run: mise run macos:apply"
		exit 1
	fi
	exit 0
fi

if ((drift == 0)); then
	echo "OK: nothing to change"
	exit 0
fi

echo
echo "==> Applying (each change is undone by setting the old value shown above)"
sudo -v
sudo "$PMSET" -a "${POWER[@]}"
sudo "$FW" --setglobalstate on >/dev/null
# Apple-signed services (sshd, screen sharing) and signed apps still accept
# connections; everything else is blocked and probes get no answer.
sudo "$FW" --setallowsigned on >/dev/null
sudo "$FW" --setallowsignedapp on >/dev/null
sudo "$FW" --setstealthmode on >/dev/null
"$DEFAULTS" -currentHost write com.apple.controlcenter AirplayRecieverEnabled -bool false
killall ControlCenter 2>/dev/null || true
sudo "$DEFAULTS" write "$SU_PLIST" AutomaticCheckEnabled -bool true
sudo "$DEFAULTS" write "$SU_PLIST" CriticalUpdateInstall -bool true
sudo "$DEFAULTS" write "$SU_PLIST" AutomaticallyInstallMacOSUpdates -bool false

echo
echo "==> Result"
power_now="$("$PMSET" -g custom | awk '/^AC Power:/{on=1; next} /^[^ ]/{on=0} on{print $1, $2}')"
check_all
exit "$drift"
