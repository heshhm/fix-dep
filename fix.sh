#!/bin/bash
# Fix DEP Enrollment Nag — Recovery Mode
# Unlocks FileVault, finds the correct Data volume, clears DEP records,
# and locks replacement files with chflags schg (system immutable).
#
# SIP's restricted flag on /var/db/ConfigurationProfiles/ prevents regular
# root processes from changing file flags. schg is set here in Recovery Mode
# where SIP is relaxed. On the live OS, only Apple's entitled daemons or
# Recovery Mode can clear it — and those daemons don't try.
#
# curl -sL https://raw.githubusercontent.com/heshhm/fix-dep/main/fix.sh | bash

echo ""
echo "==============================="
echo "   DEP Enrollment Fix"
echo "==============================="
echo ""

# ── Step 0: Unlock and mount the Data volume ─────────────────────────
echo "--- Unlocking and mounting volumes ---"
echo ""

# Try to unlock FileVault-encrypted volumes
for disk in disk3s5 disk2s5 disk3s1 disk2s1; do
    if diskutil info "$disk" 2>/dev/null | grep -q "FileVault.*Locked"; then
        echo "  Volume $disk is FileVault-locked. Enter your Mac login password:"
        echo ""
        if diskutil apfs unlockVolume "$disk" 2>/dev/null; then
            echo ""
            echo "  Unlocked $disk"
        fi
    fi
done

# Mount known volume names and disk identifiers
for name in "Data" "Macintosh HD - Data" "Macintosh HD"; do
    diskutil mount "$name" 2>/dev/null && echo "  Mounted: $name" || true
done
for disk in disk3s5 disk3s1 disk2s5 disk2s1; do
    diskutil mount "$disk" 2>/dev/null || true
done
echo ""

echo "Mounted volumes:"
ls /Volumes/
echo ""

# ── Step 1: Find the Settings directory on the DATA volume ────────────
SETTINGS=""
SKIP_PATTERN="Base System|Recovery|Preboot|VM$|Update$|xarts|iSCPreboot|Hardware|\.fseventsd"

# Check known Data volume paths first (both private/var and var)
for vol in "/Volumes/Data" "/Volumes/Macintosh HD - Data"; do
    [ -d "$vol" ] || continue
    for sub in "private/var/db/ConfigurationProfiles/Settings" "var/db/ConfigurationProfiles/Settings"; do
        candidate="$vol/$sub"
        if [ -d "$candidate" ]; then
            SETTINGS="$candidate"
            break 2
        fi
    done
done

# Fallback: scan all volumes, skip system/recovery ones
if [ -z "$SETTINGS" ]; then
    for vol in /Volumes/*; do
        [ -d "$vol" ] || continue
        volname="$(basename "$vol")"
        if echo "$volname" | grep -qE "$SKIP_PATTERN"; then
            continue
        fi
        for sub in "private/var/db/ConfigurationProfiles/Settings" "var/db/ConfigurationProfiles/Settings"; do
            candidate="$vol/$sub"
            if [ -d "$candidate" ]; then
                SETTINGS="$candidate"
                break 2
            fi
        done
    done
fi

if [ -z "$SETTINGS" ]; then
    echo "ERROR: Could not find ConfigurationProfiles/Settings on any volume."
    echo ""
    echo "This can happen if:"
    echo "  - FileVault is on and the disk is still locked"
    echo "  - The volume has a non-standard name"
    echo ""
    echo "Try:"
    echo "  diskutil apfs list"
    echo "  diskutil apfs unlockVolume diskXsY"
    echo "Then run this script again."
    exit 1
fi

# Safety check: refuse to run on Recovery/Base System
if echo "$SETTINGS" | grep -qiE "Base System|Recovery"; then
    echo "ERROR: Path looks like the Recovery partition, not your data volume."
    echo "  $SETTINGS"
    echo ""
    echo "Mount your Data volume and try again."
    exit 1
fi

echo "Found: $SETTINGS"
echo ""
echo "Contents before:"
ls -lO "$SETTINGS/" 2>/dev/null || ls -la "$SETTINGS/" 2>/dev/null
echo ""

# ── File categories ───────────────────────────────────────────────────
# Category A: empty + locked (prevents system writing real data into them)
LOCK_EMPTY=(
    .cloudConfigRecordFound
    .cloudConfigHasActivationRecord
    .cloudConfigTimerCheck
    .cloudConfigProfileObtained
    .profilesDEPTimerCheck
)

# Category B: marker + locked (tells system "already handled")
LOCK_MARKER=(
    .cloudConfigProfileInstalled
    .cloudConfigRecordNotFound
)

# Category C: delete only (system recreates them harmlessly as Disabled=true)
DELETE_ONLY=(
    com.apple.mdm.depnag.plist
    com.apple.mdm.prelogin.plist
    .deviceConfigurationBits
)

ALL_FILES=("${LOCK_EMPTY[@]}" "${LOCK_MARKER[@]}" "${DELETE_ONLY[@]}")

# ── Step 2: Clear old immutable flags ─────────────────────────────────
echo "--- Clearing old schg flags ---"
for f in "${ALL_FILES[@]}"; do
    chflags noschg "$SETTINGS/$f" 2>/dev/null || true
done
echo "  done"

# ── Step 3: Delete all DEP records ────────────────────────────────────
echo ""
echo "--- Removing all DEP records ---"
deleted=0
for f in "${ALL_FILES[@]}"; do
    if [ -e "$SETTINGS/$f" ]; then
        rm -f "$SETTINGS/$f" 2>/dev/null && echo "  Deleted: $f" && deleted=$((deleted + 1)) || echo "  FAILED: $f"
    fi
done

if [ "$deleted" -eq 0 ]; then
    echo "  No DEP files found — may already be clean"
fi

# ── Step 4: Create locked empty placeholders ──────────────────────────
echo ""
echo "--- Creating locked empty placeholders ---"
fail=0
for f in "${LOCK_EMPTY[@]}"; do
    touch "$SETTINGS/$f"
    if chflags schg "$SETTINGS/$f" 2>/dev/null; then
        echo "  $f -> empty + LOCKED"
    else
        echo "  $f -> LOCK FAILED (are you in Recovery Mode?)"
        fail=1
    fi
done

# ── Step 5: Create locked marker files ────────────────────────────────
echo ""
echo "--- Creating locked marker files ---"
for f in "${LOCK_MARKER[@]}"; do
    touch "$SETTINGS/$f"
    if chflags schg "$SETTINGS/$f" 2>/dev/null; then
        echo "  $f -> LOCKED"
    else
        echo "  $f -> LOCK FAILED"
        fail=1
    fi
done

# ── Step 6: Ensure .AppleSetupDone exists ─────────────────────────────
echo ""
echo "--- Checking .AppleSetupDone ---"
for vol in "/Volumes/Data" "/Volumes/Macintosh HD - Data" "/Volumes/Macintosh HD"; do
    for sub in "private/var/db" "var/db"; do
        asd="$vol/$sub/.AppleSetupDone"
        if [ -d "$(dirname "$asd")" ]; then
            if [ -f "$asd" ]; then
                echo "  Already exists at $asd"
            else
                touch "$asd" 2>/dev/null && echo "  Created $asd" || true
            fi
            break 2
        fi
    done
done

# ── Step 7: Verify ───────────────────────────────────────────────────
echo ""
echo "--- Verification ---"
echo ""
ls -lO "$SETTINGS/" 2>/dev/null || ls -la "$SETTINGS/" 2>/dev/null
echo ""

locked=$(ls -lO "$SETTINGS/" 2>/dev/null | grep -c "schg" || echo 0)
record_size=$(stat -f%z "$SETTINGS/.cloudConfigRecordFound" 2>/dev/null || echo "?")
has_pi=$([ -f "$SETTINGS/.cloudConfigProfileInstalled" ] && echo "yes" || echo "no")
has_rnf=$([ -f "$SETTINGS/.cloudConfigRecordNotFound" ] && echo "yes" || echo "no")
expected=$(( ${#LOCK_EMPTY[@]} + ${#LOCK_MARKER[@]} ))

if [ "$locked" -ge "$expected" ] && [ "$record_size" = "0" ] && [ "$has_pi" = "yes" ] && [ "$has_rnf" = "yes" ] && [ "$fail" -eq 0 ]; then
    echo "==============================="
    echo "  SUCCESS"
    echo "==============================="
    echo ""
    echo "  $locked files locked with system immutable flag (schg)"
    echo "  SIP's restricted flag on this directory prevents regular root"
    echo "  processes from changing file flags on the live OS."
    echo "  Only Recovery Mode or entitled Apple daemons could clear them."
    echo ""
    echo "  Type 'reboot' to restart."
elif [ "$fail" -eq 0 ]; then
    echo "==============================="
    echo "  PARTIAL SUCCESS"
    echo "==============================="
    echo ""
    echo "  Locked files: $locked (expected $expected)"
    echo "  Record size: $record_size bytes (expected 0)"
    echo "  ProfileInstalled: $has_pi"
    echo "  RecordNotFound: $has_rnf"
    echo ""
    echo "  Type 'reboot' to restart and test."
else
    echo "==============================="
    echo "  FAILED — locks did not apply"
    echo "==============================="
    echo ""
    echo "  Make sure you are running from Recovery Mode terminal."
fi
echo ""
