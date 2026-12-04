#!/bin/bash
# Removes Daimon Hunter completely. Refuses while a block is running, and needs the
# paired USB key plugged in (or its recovery code): ./uninstall.sh [RECOVERY-CODE]
set -euo pipefail

LABEL=com.daimonhunter.daemon
AGENT=com.daimonhunter.app
BIN_DST=/Library/PrivilegedHelperTools/$LABEL
PLIST_DST=/Library/LaunchDaemons/$LABEL.plist
AGENT_DST=/Library/LaunchAgents/$AGENT.plist
APP_DST="/Applications/Daimon Hunter.app"
SUPPORT="/Library/Application Support/DaimonHunter"

if [ "$(id -u)" -ne 0 ]; then
    exec sudo "$0" "$@"
fi
CODE="${1:-}"

if launchctl print "system/$LABEL" >/dev/null 2>&1; then
    if ! "$BIN_DST" can-uninstall $CODE; then
        echo "Uninstall refused."
        exit 1
    fi
fi

USER_NAME="${SUDO_USER:-}"
if [ -n "$USER_NAME" ]; then
    launchctl bootout "gui/$(id -u "$USER_NAME")/$AGENT" 2>/dev/null || true
fi
pkill -x DaimonHunterApp 2>/dev/null || true
launchctl bootout "system/$LABEL" 2>/dev/null || true

# Strip our hosts lines (a no-op if there are none) and flush the DNS cache.
[ -x "$BIN_DST" ] && "$BIN_DST" remove-hosts-section || true
dscacheutil -flushcache; killall -HUP mDNSResponder 2>/dev/null || true

rm -f "$BIN_DST" "$PLIST_DST" "$AGENT_DST" /var/run/com.daimonhunter.sock
rm -rf "$APP_DST" "$SUPPORT"
rm -f /Library/Logs/DaimonHunter.log

if profiles list -all 2>/dev/null | grep -q com.daimonhunter.browserpolicy; then
    profiles remove -identifier com.daimonhunter.browserpolicy 2>/dev/null \
        || echo "Remove \"Daimon Hunter browser settings\" in System Settings > General > Device Management."
fi
echo "Daimon Hunter removed."
