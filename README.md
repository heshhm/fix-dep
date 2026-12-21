# Fix DEP Enrollment Nag on Second-Hand Macs

Suppress the "Enroll in Device Management" popup on a second-hand Mac whose serial is still registered in a previous organization's Apple Business Manager (ABM).

**Not for bypassing active device management.** For devices that are not enrolled, have zero profiles, and are owned by the person using them.

## Quick Start

**Live OS first** (from Terminal):
```sh
git clone https://github.com/heshhm/fix-dep.git && cd fix-dep
sudo ./setup.sh
```

**Then Recovery Mode** (shut down → hold power → Options → Continue → Utilities → Terminal):
```sh
curl -sL https://raw.githubusercontent.com/heshhm/fix-dep/main/fix.sh | bash
```

Then type `reboot`.

---

## How DEP Works

### Two Network Calls

```
Call 1:  Mac  →  Apple (iprofiles.apple.com)       "Serial XXXX — who do I belong to?"
         Mac  ←  Apple                              "Organization X. MDM at [url]."
                                                    → saved to .cloudConfigRecordFound

Call 2:  Mac  →  Org MDM (org.jamfcloud.com)        "Enroll me"
         Mac  ←  Org MDM                            "Here's your management profile"
```

### Local Files (`/var/db/ConfigurationProfiles/Settings/`)

| File | Purpose |
|------|---------|
| `.cloudConfigRecordFound` | Org's enrollment URL + config (response from Call 1) |
| `.cloudConfigHasActivationRecord` | "Apple says this device has a DEP assignment" |
| `.cloudConfigProfileInstalled` | "Enrollment was already completed" |
| `.cloudConfigRecordNotFound` | "No DEP record exists" |
| `.cloudConfigProfileObtained` | "Profile was obtained" (added macOS 12.3) |
| `.cloudConfigTimerCheck` | Next DEP check-in schedule |
| `.profilesDEPTimerCheck` | Next profile timer |
| `com.apple.mdm.depnag.plist` | Nag schedule and history |

### Trigger Chain

```
ManagedClient.enroll → reads .cloudConfigRecordFound (local cache)
                     → queries mobileactivationd (hardware UCRT record)
                     → UCRT says "DEPStateEnrolled"
                     → checks depnag timer
                     → launches Setup Assistant -ForceMDMEnroll
                     → enrollment popup appears
```

---

## The Six-Layer Fix

```
Mac boots
 │
 ├─ Layer 1: Enrollment daemons disabled (launchctl disable + bootout)
 │   ManagedClient.enroll, mdmclient, remotemanagementd — can't start
 │
 ├─ Layer 2: DNS blocks (/etc/hosts)
 │   Can't reach Apple's DEP servers → no new record downloaded
 │
 ├─ Layer 3: schg lock on DEP cache files
 │   Files are 0 bytes + system-immutable → can't store enrollment data
 │   SIP's restricted flag on the directory adds kernel-level protection
 │
 ├─ Layer 4: Locked marker files
 │   .cloudConfigProfileInstalled → "already enrolled"
 │   .cloudConfigRecordNotFound → "no record exists"
 │   → depnag sets Disabled=true, reason: PreviouslyEnrolled
 │
 ├─ Layer 5: DNS block on org's MDM
 │   Even if URL was stored → can't reach org.jamfcloud.com
 │
 └─ Layer 6: Watchdog scripts
     If Setup Assistant launches → dismissed in <1 second
```

Each layer covers the others' failure modes. No single layer is the fix.

---

## How schg + SIP Actually Work

The `/var/db/ConfigurationProfiles/Settings/` directory carries SIP's `restricted` flag (listed in `rootless.conf`). This creates a layered defense:

| Who | Can clear schg? | Why |
|-----|----------------|-----|
| Regular root process | **No** | SIP's MAC hook blocks flag changes on restricted paths |
| Apple's enrollment daemons | **Yes, if code tried** | They hold `rootless.storage.ConfigurationProfilesPrivate` entitlement, and macOS runs at securelevel 0 |
| Any process in Recovery Mode | **Yes** | SIP is relaxed in Recovery |

**The honest description:** schg works today because the enrollment daemons don't have code to clear it before writing, not because the kernel prevents them. SIP's `restricted` flag is what stops regular root processes. Apple's entitled daemons could bypass both if their code tried — this is why daemon disabling (Layer 1) is the primary defense, and schg is the fallback.

At `kern.securelevel = 0` (which macOS always runs at), root can clear `schg` on unrestricted files. The `restricted` flag on this directory is what actually elevates the protection.

---

## What the Scripts Do

### `setup.sh` — Live OS Hardening

1. **Disables 9 system daemons + 5 user agents** via `launchctl disable` + `bootout`
2. **Blocks 9-10 DEP-specific DNS domains** in `/etc/hosts` (intentionally does NOT block `albert.apple.com` or `gdmf.apple.com` — they break iMessage/FaceTime and OS updates and are not in the DEP enrollment path)
3. **Sets mdmclient preferences** (DEPNagDisabled, SkipDEPNag, DEPNagDelay)
4. **Installs watchdog scripts** — boot daemon (kills enrollment popup before login) + user agent (graceful AppleScript quit → registers as UserCancelled, ~45 min delay vs kill -9's 2-second retry)
5. **Enables SSH** at boot (emergency access if popup blocks desktop)
6. **Adds T3 Code** to login items
7. **Optional Cloudflare Tunnel** for remote SSH

### `fix.sh` — Recovery Mode Fix

1. **Unlocks** FileVault-encrypted Data volume
2. **Finds** the correct volume (skips Recovery/Base System, checks both `private/var` and `var` paths)
3. **Deletes** all DEP cache files
4. **Creates 5 empty locked files** — enrollment record, activation flag, profile obtained, both timers
5. **Creates 2 locked marker files** — profile installed, record not found
6. All 7 files get `chflags schg` (system immutable)

---

## DNS Blocks — What's Blocked and What's Not

| Domain | Role | Blocked? |
|--------|------|----------|
| `deviceenrollment.apple.com` | Core DEP enrollment | Yes |
| `mdmenrollment.apple.com` | Core DEP enrollment | Yes |
| `iprofiles.apple.com` | Activation record lookup | Yes |
| `acmdm.apple.com` | Activation MDM | Yes |
| `deviceservices-external.apple.com` | Activation Lock | Yes |
| `humb.apple.com` | Device setup | Yes |
| `setup.icloud.com` | Shared iPad/managed login | Yes |
| `devicesetup.apple.com` | Device setup | Yes |
| `tbsc.apple.com` | Device setup | Yes |
| `[org].jamfcloud.com` | Org's MDM server | Yes |
| `albert.apple.com` | iMessage/FaceTime activation | **No** — not DEP-specific, breaks iMessage |
| `gdmf.apple.com` | OS update catalog | **No** — not DEP-specific, blocks updates |

---

## Lessons Learned

1. **`kill -9` causes rapid retries** — registers as `AbortedDueToError`, system retries in seconds. Use `osascript -e 'quit'` → registers as `UserCancelled`, ~45 min delay.

2. **DNS alone is insufficient** — macOS caches the DEP response locally and triggers nags from the cache.

3. **Daemon disabling is the primary defense** — `launchctl disable` + `bootout` prevents enrollment daemons from running. schg and DNS are fallback layers.

4. **SIP's `restricted` flag protects schg from regular root** — but Apple's entitled daemons (with `rootless.storage.ConfigurationProfilesPrivate`) could bypass it if their code tried. macOS runs at `kern.securelevel = 0`.

5. **`cloudconfigurationd` doesn't exist as a standalone daemon on modern macOS** — enrollment is handled by `com.apple.ManagedClient.enroll`.

6. **DEP files use fixed, well-known paths** — the daemon does NOT write to new/arbitrary paths. Confirmed across all documented macOS versions through Sequoia.

7. **Data volume is FileVault-encrypted in Recovery** — must `diskutil apfs unlockVolume` first. Volume may be named "Data" not "Macintosh HD - Data".

8. **Volume detection must skip Recovery/Base System** — both contain ConfigurationProfiles/Settings.

9. **Remote terminal access is essential** — without it, the popup can lock you out with no way to dismiss it.

10. **Don't lock `com.apple.mdm.depnag.plist`** — let the system recreate it; the markers cause it to be created as `Disabled=true`.

11. **UCRT hardware record is permanent** — `profiles show -type enrollment` always shows the org. Only ABM release clears this.

---

## Rules While Using the Mac

- ❌ Don't reboot voluntarily (sleep instead)
- ✅ macOS updates may reset `/etc/hosts` and re-enable daemons — re-run `setup.sh` after
- ✅ Brief popup flash after power-cut reboot = normal (watchdog handles it)
- ✅ If popup persists → re-run the Recovery fix

---

## How to Undo

```bash
# Re-enable enrollment daemons
sudo launchctl enable system/com.apple.ManagedClient.enroll
sudo launchctl enable system/com.apple.ManagedClient.startup
sudo launchctl enable system/com.apple.ManagedClient
sudo launchctl enable system/com.apple.mdmclient.daemon
sudo launchctl enable system/com.apple.mdmclient.daemon.runatboot
sudo launchctl enable system/com.apple.remotemanagementd

# Remove watchdog scripts
launchctl unload ~/Library/LaunchAgents/com.n9rx.kill-dep-nag.plist
sudo launchctl unload /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist
rm ~/Library/LaunchAgents/com.n9rx.kill-dep-nag.plist
sudo rm /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist
rm ~/.local/bin/kill-dep-nag*.sh

# Remove DNS blocks — edit /etc/hosts, remove lines after the DEP marker
sudo nano /etc/hosts

# Remove preferences
sudo defaults delete /Library/Preferences/com.apple.mdmclient

# Remove schg locks (Recovery Mode only)
chflags noschg /Volumes/Data/private/var/db/ConfigurationProfiles/Settings/*
```

---

## The Only Permanent Fix

Release the serial from Apple Business Manager:
1. **Seller/reseller** requests the org release it
2. **Apple Support** with proof of purchase
3. **Organization's IT** releases it directly (takes minutes)

---

## Version History

| Version | Change | Result |
|---------|--------|--------|
| v1 | Delete + markers | System recreated files (no locks) |
| v2 | Added schg | Missing volume mount for Recovery |
| v3 | Volume mount + timer locks | Applied to Recovery partition |
| v4 | Skip Base System volumes | Data volume encrypted, couldn't mount |
| v5 | Unlock FileVault + correct volume + schg | ✅ Success |
| **v6** | **Daemon disabling, DNS audit, accurate schg docs, .cloudConfigProfileObtained** | **Current** |
