#!/bin/bash
# Runs the real daemon against a throwaway folder: fake hosts file, fake USB key, shifted
# clock. Needs no root and touches nothing outside the temp folder, except that it opens
# and quits the Chess app to test app blocking.
set -u
cd "$(dirname "$0")/.."
swift build --product daimond >/dev/null || exit 1
BIN="$(swift build --product daimond --show-bin-path)/daimond"

DIR="$(mktemp -d -t fbtest)"   # short path: Unix socket paths are limited to 104 bytes
SUP="$DIR/support"
mkdir -p "$SUP"
touch "$SUP/.fake_usb_mode"   # use fake_usb.json instead of the real USB bus
cat > "$DIR/hosts" <<'EOF'
##
# Host Database
##
127.0.0.1	localhost
255.255.255.255	broadcasthost
::1             localhost
10.0.0.5 nas.local
EOF

PASS=0; FAIL=0
ok()   { echo "  PASS  $1"; PASS=$((PASS+1)); }
bad()  { echo "  FAIL  $1"; FAIL=$((FAIL+1)); }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }
ctl()  { "$BIN" "$@" --prefix "$DIR"; }

# A period that runs from 1 minute ago to 3 minutes from now, today.
NOW_MIN=$(( 10#$(date +%H) * 60 + 10#$(date +%M) ))
START=$(( (NOW_MIN + 1439) % 1440 ))
END=$(( (NOW_MIN + 3) % 1440 ))
WEEKDAY=$(( $(date +%u) % 7 + 1 ))   # 1 = Sunday ... 7 = Saturday
PID_UUID=$(uuidgen)

write_config() { # $1 = websites JSON array, $2 = schedule enabled, $3 = period end
cat > "$DIR/config.json" <<EOF
{"version":1,"scheduleEnabled":$2,
 "defaultLists":{"websites":$1,
   "apps":[{"bundleID":"com.apple.Chess","path":"/System/Applications/Chess.app","name":"Chess"}]},
 "periods":[{"id":"$PID_UUID","name":"Test period","weekdays":[$WEEKDAY],"start":$START,"end":$3,
             "breaks":[],"useDefaultLists":true,"lists":{"websites":[],"apps":[]}}]}
EOF
}
write_config '["youtube.com","reddit.com"]' true $END
cp "$DIR/config.json" "$SUP/config.json"

"$BIN" run --prefix "$DIR" 2>"$DIR/daemon.log" &
DAEMON=$!
trap 'kill $DAEMON 2>/dev/null; osascript -e "quit app \"Chess\"" 2>/dev/null; rm -rf "$DIR"' EXIT
sleep 2

echo "Schedule and website blocking"
check "status says blocking" 'ctl status | grep -q "Blocking until"'
check "hosts blocks youtube.com (IPv4 and IPv6)" 'grep -q "^0.0.0.0 youtube.com$" "$DIR/hosts" && grep -q "^:: youtube.com$" "$DIR/hosts"'
check "hosts blocks subdomains (www, m)" 'grep -q "^0.0.0.0 www.youtube.com$" "$DIR/hosts" && grep -q "^0.0.0.0 m.youtube.com$" "$DIR/hosts"'
check "user's own hosts lines kept" 'grep -q "nas.local" "$DIR/hosts"'
check "unlisted sites not blocked" '! grep -q "wikipedia.org" "$DIR/hosts"'
check "browsers told to drop old connections when the block started" 'grep -q "browser connections would be reset" "$DIR/daemon.log"'

echo "Lock rules"
write_config '["youtube.com"]' true $END
check "removing a site is refused" '! ctl set-config "$DIR/config.json" 2>/dev/null'
write_config '["youtube.com","reddit.com"]' false $END
check "turning schedule off is refused" '! ctl set-config "$DIR/config.json" 2>/dev/null'
write_config '["youtube.com","reddit.com"]' true $(( (NOW_MIN + 2) % 1440 ))
check "shortening the period is refused" '! ctl set-config "$DIR/config.json" 2>/dev/null'
write_config '["youtube.com","reddit.com","x.com"]' true $END
check "adding a site is allowed" 'ctl set-config "$DIR/config.json" >/dev/null 2>&1'
sleep 1.5
check "new site blocked right away" 'grep -q "^0.0.0.0 x.com$" "$DIR/hosts"'
check "uninstall refused during block" '! ctl can-uninstall >/dev/null 2>&1'

echo "Tamper resistance"
sed -i '' '/youtube.com/d' "$DIR/hosts"
sleep 6
check "hand edit of hosts reverted within 6 s" 'grep -q "^0.0.0.0 youtube.com$" "$DIR/hosts"'
echo 7200 > "$SUP/wall_offset"
sleep 2
check "moving the clock 2 h forward keeps the block" 'ctl status | grep -q "Blocking until"'
rm -f "$SUP/wall_offset"

echo "App blocking"
open -a Chess
sleep 3
check "blocked app quit within 3 s of opening" '! pgrep -x Chess >/dev/null'
check "a notice was raised for the menu bar app" 'grep -q "notice: Chess is blocked" "$DIR/daemon.log"'

echo "Extend and emergency unblock"
check "extend works" 'ctl extend 5 >/dev/null'
check "emergency unblock works" 'ctl emergency | grep -q "left this month: 4"'
sleep 1.5
check "hosts section removed after unblock" '! grep -q "DaimonHunter" "$DIR/hosts"'
check "user's hosts lines still there" 'grep -q "nas.local" "$DIR/hosts"'
open -a Chess
sleep 3
check "apps open normally after unblock" 'pgrep -x Chess >/dev/null'
osascript -e 'quit app "Chess"' 2>/dev/null

echo "USB key"
echo '[{"vendorID":1234,"productID":5678,"serial":"TESTKEY1","name":"Test stick"}]' > "$SUP/fake_usb.json"
check "pairing gives a recovery code" 'ctl pair TESTKEY1 | grep -q "Recovery code"'
rm "$SUP/fake_usb.json"
write_config '["youtube.com"]' true $END
check "loosening outside a block refused without key" '! ctl set-config "$DIR/config.json" 2>/dev/null'
check "uninstall refused without key" '! ctl can-uninstall >/dev/null 2>&1'
echo '[{"vendorID":1234,"productID":5678,"serial":"TESTKEY1","name":"Test stick"}]' > "$SUP/fake_usb.json"
check "loosening allowed with key plugged in" 'ctl set-config "$DIR/config.json" >/dev/null 2>&1'
check "uninstall allowed with key, outside block" 'ctl can-uninstall >/dev/null 2>&1'
CODE1=$(ctl new-recovery-code | sed -n 's/^New recovery code: \([A-Z0-9-]*\).*/\1/p')
check "new recovery code made with key plugged in" '[ -n "$CODE1" ]'
CODE2=$(ctl new-recovery-code | sed -n 's/^New recovery code: \([A-Z0-9-]*\).*/\1/p')
rm "$SUP/fake_usb.json"
check "new recovery code refused without key" '! ctl new-recovery-code >/dev/null 2>&1'
check "old recovery code no longer works" '! ctl can-uninstall "$CODE1" >/dev/null 2>&1'
check "newest recovery code works" 'ctl can-uninstall "$CODE2" >/dev/null 2>&1'
echo '[{"vendorID":1234,"productID":5678,"serial":"TESTKEY1","name":"Test stick"}]' > "$SUP/fake_usb.json"

echo "Several keys"
KEY1='{"vendorID":1234,"productID":5678,"serial":"TESTKEY1","name":"Test stick"}'
KEY2='{"vendorID":4321,"productID":8765,"serial":"TESTKEY2","name":"Second stick"}'
echo "[$KEY2]" > "$SUP/fake_usb.json"
check "adding a key refused without a paired key plugged in" '! ctl pair TESTKEY2 >/dev/null 2>&1'
echo "[$KEY1,$KEY2]" > "$SUP/fake_usb.json"
check "adding a second key works with the first plugged in" 'ctl pair TESTKEY2 | grep -q "as another key"'
echo "[$KEY2]" > "$SUP/fake_usb.json"
check "second key alone unlocks loosening" 'ctl can-uninstall >/dev/null 2>&1'
check "removing the first key with the second plugged in" 'ctl unpair TESTKEY1 >/dev/null 2>&1 && ! ctl status | grep -q "Test stick"'
echo "[$KEY1]" > "$SUP/fake_usb.json"
check "removed key no longer unlocks" '! ctl can-uninstall >/dev/null 2>&1'
echo "[$KEY1,$KEY2]" > "$SUP/fake_usb.json"
ctl pair TESTKEY1 >/dev/null 2>&1
echo "[$KEY1]" > "$SUP/fake_usb.json"

echo "End block with key"
check "quick block starts" 'ctl block 5 | grep -q "Blocking until"'
rm "$SUP/fake_usb.json"
check "end-block refused without key" '! ctl end-block >/dev/null 2>&1'
echo '[{"vendorID":1234,"productID":5678,"serial":"TESTKEY1","name":"Test stick"}]' > "$SUP/fake_usb.json"
check "end-block works with key" 'ctl end-block | grep -q "Not blocking"'
check "end-block didn't use an emergency unblock" 'ctl status | grep -q "left this month: 4"'

echo "One-off block"
check "block now for 2 minutes" 'ctl block 2 | grep -q "Blocking until"'
sleep 1.5
check "one-off block writes hosts" 'grep -q "^0.0.0.0 youtube.com$" "$DIR/hosts"'

echo "Daemon restart mid-block"
kill $DAEMON; sleep 0.5
"$BIN" run --prefix "$DIR" 2>>"$DIR/daemon.log" &
DAEMON=$!
sleep 2
check "block still active after restart" 'ctl status | grep -q "Blocking until"'

echo
echo "$PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
