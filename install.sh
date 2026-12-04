#!/bin/bash
# Installs Daimon Hunter. Run it as yourself: ./install.sh
# It builds as you, then asks for your admin password to install the parts that run as root.
set -euo pipefail
cd "$(dirname "$0")"

LABEL=com.daimonhunter.daemon
AGENT=com.daimonhunter.app
BIN_DST=/Library/PrivilegedHelperTools/$LABEL
PLIST_DST=/Library/LaunchDaemons/$LABEL.plist
AGENT_DST=/Library/LaunchAgents/$AGENT.plist
APP_DST="/Applications/Daimon Hunter.app"
SUPPORT="/Library/Application Support/DaimonHunter"

if [ "$(id -u)" -ne 0 ]; then
    if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 13 ]; then
        echo "Daimon Hunter needs macOS 13 or later."; exit 1
    fi
    ./scripts/make-app.sh
    echo
    echo "Installing needs your admin password."
    exec sudo "$0" --as-root "$(swift build -c release --show-bin-path)"
fi

[ "${1:-}" = "--as-root" ] && [ -n "${2:-}" ] || { echo "Run ./install.sh without sudo."; exit 1; }
BUILD_BIN="$2"
USER_NAME="${SUDO_USER:?run ./install.sh without sudo}"
USER_ID="$(id -u "$USER_NAME")"

# Reinstalling could swap the daemon mid-block, so it waits like uninstall does.
if launchctl print "system/$LABEL" >/dev/null 2>&1; then
    if ! "$BIN_DST" can-uninstall >/dev/null 2>&1; then
        echo "Can't reinstall right now:"
        "$BIN_DST" can-uninstall || true
        exit 1
    fi
fi

echo "Installing the blocker service…"
launchctl bootout "system/$LABEL" 2>/dev/null || true
install -d -m 755 -o root -g wheel /Library/PrivilegedHelperTools "$SUPPORT"
install -m 755 -o root -g wheel "$BUILD_BIN/daimond" "$BIN_DST"
install -m 644 -o root -g wheel "Support/$LABEL.plist" "$PLIST_DST"
# Ask for the profile again if it is new or has changed (e.g. a browser was added).
PROFILE_CHANGED=1
cmp -s Support/browser-settings.mobileconfig "$SUPPORT/browser-settings.mobileconfig" && PROFILE_CHANGED=0
install -m 644 -o root -g wheel Support/browser-settings.mobileconfig "$SUPPORT/browser-settings.mobileconfig"
launchctl bootstrap system "$PLIST_DST"

echo "Installing the menu bar app…"
launchctl bootout "gui/$USER_ID/$AGENT" 2>/dev/null || true
pkill -x DaimonHunterApp 2>/dev/null || true
rm -rf "$APP_DST"
cp -R ".build/Daimon Hunter.app" "$APP_DST"
chown -R root:wheel "$APP_DST"
install -m 644 -o root -g wheel "Support/$AGENT.plist" "$AGENT_DST"
launchctl bootstrap "gui/$USER_ID" "$AGENT_DST" 2>/dev/null || sudo -u "$USER_NAME" open "$APP_DST"

# Wait for the daemon to answer.
for _ in 1 2 3 4 5; do
    "$BIN_DST" status >/dev/null 2>&1 && break
    sleep 1
done
"$BIN_DST" status || echo "The service didn't answer yet; check /Library/Logs/DaimonHunter.log"

if [ "$PROFILE_CHANGED" = 1 ] || ! profiles list -all 2>/dev/null | grep -q com.daimonhunter.browserpolicy; then
    sudo -u "$USER_NAME" open "$SUPPORT/browser-settings.mobileconfig" || true
    cat <<'EOF'

One manual step: approve the browser settings profile.
  System Settings > General > Device Management (or search "Profiles"),
  open "Daimon Hunter browser settings" and click Install.
It turns off Chrome/Arc/Dia/Helium/Brave/Edge/Firefox's own secure DNS so blocking works in them.
EOF
fi

echo
echo "Done. Look for the daimon icon in the menu bar."
