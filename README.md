# Daimon Hunter

```text
                           .-------.
               _          /         \          _
              \ `--.__   |   ()  ()  |   __.--' /
               `--.___`--|           |--'___.--'
                          \         /
                           `-------'

  ====================================================================
                    D A I M O N   H U N T E R
           a strict, free focus blocker for your Mac
  ====================================================================
```

A menu bar app that blocks distracting websites and apps during the times you choose, and is hard to switch off once a block has started. No subscription, no account, no telemetry: nothing is sent anywhere (the only network use is a local DNS lookup of sites you block).

## What it does

```text
   [x] Schedule      any days, any times, breaks, overnight periods
   [x] Websites      blocked in every browser, subdomains included
   [x] Apps          quit within 2 seconds if opened during a block
   [x] Quick block   "block now" for 25 min ... 24 h
   [x] Strict        during a block you can add, never remove
   [x] Clock-proof   changing the clock won't end a block early
   [x] Reboot-proof  blocks come back after a restart or sleep
```

- **Schedule:** any number of block periods, each with its own days, start and end time, optional breaks, and its own lists or the shared default list. Periods can cross midnight.
- **Quick block:** "Block now" for 25 min to 4 h, or a custom length up to 24 h.
- **Websites:** blocked system-wide through `/etc/hosts`, so every browser is covered. Each domain also blocks its common subdomains (`www.`, `m.`, `mobile.`, …). Starter presets: social media, video, news.
- **Apps:** blocked apps are quit when a block starts, and within 2 seconds if opened during one, with a notification.
- **Strict:** during a block nothing can be loosened: no removing sites or apps, no shortening or deleting periods, no turning the schedule off. Adding is always allowed.

## The way out

```text
   USB key ......... plug in a paired stick -> End block (unlimited)
   Emergency ....... 5 unblocks a month, type UNBLOCK to confirm
   Always safe ..... Terminal, Finder and System Settings are
                     never blocked; your apps and files are never
                     touched, only paused
```

- **USB keys (optional):** pair one or more USB sticks; any of them works. With a key plugged in you can end a running block and remove things. Without one, removing anything needs a key, even outside a block, so you can't quietly delete tomorrow's block tonight. Adding another key needs a paired one plugged in too. Keep them somewhere inconvenient.
- **Recovery code:** shown once when you pair the first key. It unpairs a lost key or allows uninstalling without one. With a key plugged in you can make a new one; the old one stops working.
- **Emergency unblock:** the backup when no key is with you. 5 a month, refilled on the 1st. The button is in the Settings sidebar, not the menu bar, for extra friction.
- **Never blocked:** Finder, the Dock, Terminal, Ghostty, iTerm, System Settings and Activity Monitor. The Mac stays usable, and the break-glass commands below are always reachable.
- **Every block ends.** Quick blocks are capped at 24 hours; scheduled periods have end times.

## How it works

```text
     +-----------------+    asks     +-----------------------------+
     |  menu bar app   | ----------> |   daimond                   |
     |  (you)          | <---------- |   background service (root) |
     +-----------------+   yes / no  +--------------+--------------+
                                                    |
                    +-------------------------------+-------------+
                    |                     |                       |
                    v                     v                       v
          +------------------+  +------------------+  +---------------------+
          |   /etc/hosts     |  |   app guard      |  |  browser reset      |
          | sites -> nowhere |  | quits blocked    |  | drops open tabs'    |
          | checked every 5s |  | apps every 1s    |  | live connections    |
          +------------------+  +------------------+  +---------------------+
```

- **The service decides.** The menu bar app is only a remote control: quit it and blocking carries on. Every request is checked against the lock rules, whoever sends it.
- **Kept alive:** launchd restarts the service if it is killed, and starts it at boot.
- **Clock-proof:** each block becomes a "hold" timed on a monotonic clock, which counts sleep but can't be changed by the user. Moving the system clock forward doesn't end a block early, and a reboot doesn't lose it.
- **Safe hosts edits:** writes to `/etc/hosts` are atomic (temp file, then rename), your own lines are backed up, and only the marked Daimon Hunter section is ever changed.
- **Open tabs:** when a block starts, any open browser (Chrome, Arc, Dia, Helium, Brave, Edge, Safari) with a connection to a newly blocked site has its network process restarted, so those tabs hit the block. Browsers not connected to a blocked site are left alone.

Files it installs:

| What | Where |
| --- | --- |
| Service | `/Library/PrivilegedHelperTools/com.daimonhunter.daemon` |
| launchd job | `/Library/LaunchDaemons/com.daimonhunter.daemon.plist` |
| Config, state, hosts backup | `/Library/Application Support/DaimonHunter/` (root-owned) |
| Menu bar app | `/Applications/Daimon Hunter.app` |
| Opens app at login | `/Library/LaunchAgents/com.daimonhunter.app.plist` |
| Log | `/Library/Logs/DaimonHunter.log` |

## Install

Needs macOS 13 or later, an admin account, and Apple's Swift toolchain (Xcode or the Command Line Tools: `xcode-select --install`). No paid Apple Developer account.

```bash
./install.sh
```

It builds as you, then asks for your admin password once. Then approve the **Daimon Hunter browser settings** profile in System Settings → General → Device Management. It turns off the built-in secure DNS of Chrome, Arc, Dia, Helium, Brave, Edge and Firefox so they respect the hosts file. Check it in Chrome or Arc at `chrome://policy`: `DnsOverHttpsMode` should show `off`.

Reinstalling keeps your settings, keys and emergency-unblock count. It is refused during a block, and needs a paired key plugged in if you have one.

## Uninstall

```bash
./uninstall.sh
```

Refused while a block is running. If a key is paired, it needs the key plugged in, or the recovery code: `./uninstall.sh XXXX-XXXX-XXXX-XXXX`.

### Break glass

Anyone with the admin password can stop it at any time, even mid-block with the key lost:

```bash
sudo launchctl bootout system/com.daimonhunter.daemon
```

```bash
sudo /Library/PrivilegedHelperTools/com.daimonhunter.daemon remove-hosts-section
```

Blocking stops at once. Then delete the files listed above, or start the service again with `sudo launchctl bootstrap system /Library/LaunchDaemons/com.daimonhunter.daemon.plist`.

## Command line

The service binary doubles as a CLI:

```bash
/Library/PrivilegedHelperTools/com.daimonhunter.daemon status
```

Other commands: `block MIN`, `extend MIN`, `end-block`, `emergency`, `devices`, `pair SERIAL`, `unpair [SERIAL] [CODE]`, `new-recovery-code`, `browsers [DOMAIN…]`, `get-config`, `set-config FILE`. Run it with no arguments to see them all.

## Development

```bash
swift test                        # unit tests: schedule, DST, lock rules, holds, keys, emergency budget
scripts/integration-test.sh       # runs the real service in a temp folder: no root, fake hosts file, fake USB key
scripts/make-app.sh               # builds .build/Daimon Hunter.app
swift scripts/make-icon.swift     # rebuilds Support/AppIcon.icns from Support/daimon-blocking.svg
```

`--prefix DIR` runs the service with every file under `DIR`. In that mode a `wall_offset` file shifts the clock, and `fake_usb.json` stands in for USB devices. See [TESTING.md](TESTING.md).

## Known limits

- **Admin password:** anyone with it can remove any local blocker. To close this gap, use a standard (non-admin) account day to day.
- **No single pages:** the hosts file works per domain, so pages like `youtube.com/shorts` can't be blocked on their own. Subdomains are blocked only if listed, plus the common ones added automatically.
- **VPN, custom DNS, iCloud Private Relay:** these may bypass the hosts file. Test your setup; a Network Extension filter would be the next step.
- **Shared addresses:** a site that shares a CDN address with a blocked one can trigger a browser reset too.
- **Reboot plus clock change:** changing the clock *and* rebooting can shorten a block by the size of the clock change, because the monotonic clock resets at boot.
- **Not covered:** iPhone and iPad.

## License

MIT. See [LICENSE](LICENSE).
