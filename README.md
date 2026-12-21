# Fix DEP Enrollment Nag on Second-Hand Macs

A comprehensive guide and script for suppressing the "Enroll in Device Management" popup on a second-hand Mac whose serial number is still registered in a previous organization's Apple Business Manager (ABM).

**Not for bypassing active device management.** For devices that are not enrolled, have zero profiles, and are owned by the person using them.

## Quick Start

Boot into **Recovery Mode** (shut down → hold power → Options → Continue → Utilities → Terminal):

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
| `.cloudConfigTimerCheck` | Next DEP check-in schedule |
| `.profilesDEPTimerCheck` | Next profile timer |
| `com.apple.mdm.depnag.plist` | Nag schedule and history |

### Trigger Chain

```
mdmclient → reads .cloudConfigRecordFound (local cache)
           → queries mobileactivationd (hardware UCRT record)
           → UCRT says "DEPStateEnrolled"
           → checks depnag timer
           → launches Setup Assistant -ForceMDMEnroll
           → enrollment popup appears
```

---

## The Five-Layer Fix

```
Mac boots
 │
 ├─ Layer 1: DNS blocks (/etc/hosts)
 │   Can't reach Apple's DEP servers → no new record downloaded
 │
 ├─ Layer 2: schg lock on .cloudConfigRecordFound
 │   File is 0 bytes + system-immutable → can't store enrollment URL
 │
 ├─ Layer 3: Locked marker files
 │   .cloudConfigProfileInstalled → "already enrolled"
 │   .cloudConfigRecordNotFound → "no record exists"
 │   → depnag sets Disabled=true, reason: PreviouslyEnrolled
 │
 ├─ Layer 4: DNS block on org's MDM
 │   Even if URL was stored → can't reach org.jamfcloud.com
 │
 └─ Layer 5: Watchdog scripts
     If Setup Assistant launches → dismissed in <1 second
```

---

## What the Script Does

1. **Unlocks** FileVault-encrypted Data volume (prompts for password)
2. **Mounts** volumes, skips Recovery/Base System partitions
3. **Deletes** all DEP cache files
4. **Creates 4 empty locked files** — enrollment record, activation flag, both timers
5. **Creates 2 locked marker files** — profile installed, record not found
6. All 6 files get `chflags schg` (system immutable — can't be modified even by root)

### Why schg Matters

| Flag | Who can bypass it? |
|------|--------------------|
| `restricted` (SIP) | Apple's own daemons CAN write through it |
| **`schg` (system immutable)** | **Nothing on the live OS can touch it. Only Recovery Mode.** |

---

## Live OS Hardening

Apply these from the running OS for defense in depth:

### DNS Blocks (`/etc/hosts`)

```
0.0.0.0 deviceenrollment.apple.com
0.0.0.0 mdmenrollment.apple.com
0.0.0.0 iprofiles.apple.com
0.0.0.0 acmdm.apple.com
0.0.0.0 gdmf.apple.com
0.0.0.0 deviceservices-external.apple.com
0.0.0.0 humb.apple.com
0.0.0.0 [org].jamfcloud.com
0.0.0.0 setup.icloud.com
0.0.0.0 albert.apple.com
0.0.0.0 devicesetup.apple.com
0.0.0.0 tbsc.apple.com
```

### mdmclient Preferences

```bash
sudo defaults write /Library/Preferences/com.apple.mdmclient DEPNagDisabled -bool true
sudo defaults write /Library/Preferences/com.apple.mdmclient SkipDEPNag -bool true
sudo defaults write /Library/Preferences/com.apple.mdmclient DEPNagDelay -int 999999999
```

### Watchdog Scripts

**Boot daemon** (root, runs before login) — kills Setup Assistant enrollment popup.
**User agent** (login, graceful quit) — dismisses via AppleScript, falls back to kill.

Both use `RunAtLoad` + `KeepAlive` LaunchDaemon/LaunchAgent plists.

### Remote Access (3 Layers)

The enrollment popup can block the desktop entirely. Without remote terminal access, you're locked out. The setup script installs three layers:

| Layer | When it starts | What it gives you | Needs internet? |
|-------|---------------|-------------------|-----------------|
| **SSH** | Boot (before login) | Full root terminal | Local network only |
| **T3 Code** | Login (after desktop) | Claude AI + terminal | Yes (their relay) |
| **Cloudflare Tunnel** | Login (optional) | SSH from anywhere | Yes |

**SSH is the critical one.** It starts at boot as a system daemon — before login, before any app, before the enrollment popup can block anything. Even if the popup covers the entire screen, SSH is accepting connections. Connect from your phone with any SSH app (Termius, Prompt) and kill the popup:

```bash
ssh youruser@192.168.1.x
pkill -f 'Setup Assistant.*ForceMDMEnroll'
```

T3 Code gives you Claude (which can diagnose and fix problems, not just kill processes).

The setup script enables SSH and adds T3 to login items. Cloudflare Tunnel is an optional add-on (see below).

> **Important:** If T3 Code uses `cloudflared` internally (you'll see it in `ps aux`), that's T3's own tunnel — not yours. You don't control it, and it goes down when T3 goes down. For independent Cloudflare SSH access, you need to set up your own tunnel with `cloudflare-ssh.sh`.

### Optional: Cloudflare Tunnel (SSH from anywhere)

If you need SSH access from outside your local network (phone on mobile data, another location), set up your own Cloudflare Tunnel:

```bash
./cloudflare-ssh.sh
```

**Requirements:** a free Cloudflare account + a domain on Cloudflare. The script walks you through authentication, tunnel creation, DNS routing, and installing it as a boot service. Once set up, you can SSH from anywhere:

```bash
ssh -o ProxyCommand='cloudflared access ssh --hostname ssh.yourdomain.com' youruser@ssh.yourdomain.com
```

This is completely optional. SSH on local WiFi + T3 is sufficient for most situations.

---

## Lessons Learned

1. **`kill -9` causes rapid retries** — registers as `AbortedDueToError`, system retries in seconds. Use `osascript -e 'quit'` → registers as `UserCancelled`, ~45 min delay.

2. **DNS alone is insufficient** — macOS caches the DEP response locally and triggers nags from the cache.

3. **SIP's `restricted` flag doesn't block Apple's own daemons** — only `schg` does.

4. **Data volume is FileVault-encrypted in Recovery** — must `diskutil apfs unlockVolume` first.

5. **Volume detection must skip Recovery/Base System** — both contain ConfigurationProfiles/Settings.

6. **Remote terminal access is essential** — without it, the popup can lock you out with no way to dismiss it.

7. **Don't lock `com.apple.mdm.depnag.plist`** — let the system recreate it; the markers cause it to be created as `Disabled=true`.

8. **UCRT hardware record is permanent** — `profiles show -type enrollment` always shows the org. Only ABM release clears this.

---

## Rules While Using the Mac

- ❌ Don't update macOS (could reset hosts, clear schg)
- ❌ Don't reboot voluntarily (sleep instead)
- ✅ Brief popup flash after power-cut reboot = normal (watchdog handles it)
- ✅ If popup persists → re-run the Recovery fix

---

## How to Undo

```bash
# Remove watchdog scripts
launchctl unload ~/Library/LaunchAgents/com.n9rx.kill-dep-nag.plist
sudo launchctl unload /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist
rm ~/Library/LaunchAgents/com.n9rx.kill-dep-nag.plist
sudo rm /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist
rm ~/.local/bin/kill-dep-nag*.sh

# Remove DNS blocks — edit /etc/hosts, remove 0.0.0.0 lines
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
| **v5** | **Unlock FileVault + correct volume + schg** | **✅ Success** |
