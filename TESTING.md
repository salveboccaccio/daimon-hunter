# Testing

## Automated

Run both before every release.

**Unit tests** (`swift test`): 33 tests.

- **Schedule:** start and end times; different times on different days; periods crossing midnight; breaks; overlapping periods joined; per-period lists; schedule off; next block.
- **Daylight saving:** spring-forward shortens a period, a start inside the skipped hour, fall-back lengthens a period.
- **Validation:** domains are normalised; Terminal, Ghostty, iTerm, System Settings, Activity Monitor and Finder are refused in any block list.
- **Lock rules:** adding allowed; refused: removing sites or apps, shortening, moving, deleting, adding breaks, removing days, turning the schedule off, switching to a smaller list.
- **Hosts file:** IPv4 and IPv6 lines, subdomains, idempotent rewrites, your own lines kept, damage detection.
- **Holds:** a clock moved forward doesn't end a block; sleeping past the end unblocks; sleeping through the start blocks on wake; a block survives a reboot.
- **Extend; quick block; end block with key** (uses no emergency unblock).
- **Emergency unblocks:** they count down, run out, aren't refilled by setting the clock to next month, and refill once real time reaches the next month.
- **Keys:** recovery code checks; a new code keeps every paired key; any paired key matches; the old one-key file format still loads.

**Integration test** (`scripts/integration-test.sh`): 42 checks. It runs the real service against a temp folder with a fake hosts file and a fake USB key, so it needs no root and touches nothing else, except that it opens and quits the Chess app to test app blocking. Run it when Chess isn't on a block that's running for real.

- A period blocks the right domains, and unlisted sites aren't touched; browsers are told to drop old connections.
- Removing a site, turning the schedule off and shortening a period are refused during a block. Adding a site is applied within about 1 s.
- Uninstall is refused during a block.
- A hand edit of the hosts file is reverted within 6 s.
- Moving the clock 2 h forward keeps the block.
- A blocked app is quit within 3 s of opening, a notice is raised, and the app opens normally after the block.
- Extend works. Emergency unblock ends the block, removes the hosts section and leaves 4.
- A USB key pairs and gives a recovery code. Without a key, loosening and uninstall are refused outside a block; with one, both are allowed.
- A new recovery code needs a key plugged in; the old code stops working.
- End block is refused without a key, works with one, and doesn't use an emergency unblock.
- A second key can only be added while a paired key is plugged in; either key then unlocks; a removed key stops working.
- A quick block works, and restarting the service mid-block keeps the block.

## Manual checks on a real install

These need `sudo`, real browsers or real hardware. Use short test periods of a few minutes.

- [ ] The service starts at boot and the menu bar icon appears.
- [ ] A period created in the app starts and ends on time with the app closed.
- [ ] A break inside a period unblocks and re-blocks on time.
- [ ] A blocked site fails to load in each browser you use, including private windows, and in a tab that was already open when the block started.
- [ ] Sites that aren't blocked (for example a search engine) keep working when a block starts.
- [ ] After approving the profile, `chrome://policy` shows `DnsOverHttpsMode: off` in each Chromium browser.
- [ ] Restarting mid-block: the block is active again after boot.
- [ ] Sleeping through the start time: the block is active within 30 s of waking.
- [ ] When a block ends, sites and apps work normally again.
- [ ] A blocked app is quit and a Daimon Hunter notification appears.
- [ ] A real USB stick pairs, and End block works with it plugged in.
- [ ] Your VPN, custom DNS or iCloud Private Relay: check whether each gets past the block.
- [ ] `uninstall.sh` refuses during a block and removes everything cleanly outside one.
