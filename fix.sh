#!/bin/bash
set -euo pipefail

echo "==============================="
echo "   DEP Enrollment Fix"
echo "==============================="
echo ""

# Skip volumes that are NOT the real system disk
SKIP_VOLS="macOS Base System|Recovery|Preboot|VM|Update"

# Try to mount the data volume in case it isn't mounted yet
diskutil mount "Macintosh HD - Data" 2>/dev/null || true
diskutil mount "Macintosh HD" 2>/dev/null || true

SETTINGS=""

# First pass: look for volumes with actual DEP record files (strongest signal)
for vol in /Volumes/*; do
    volname="$(basename "$vol")"
    if echo "$volname" | grep -qE "$SKIP_VOLS"; then
        continue
    fi
    candidate="$vol/var/db/ConfigurationProfiles/Settings"
    if [ -d "$candidate" ]; then
        # Prefer a volume that actually has DEP cache files
        for f in .cloudConfigHasActivationRecord .cloudConfigRecordFound; do
            if [ -e "$candidate/$f" ]; then
                SETTINGS="$candidate"
                break 2
            fi
        done
        # Otherwise remember it as a fallback
        if [ -z "$SETTINGS" ]; then
            SETTINGS="$candidate"
        fi
    fi
done

if [ -z "$SETTINGS" ]; then
    echo "ERROR: Could not find ConfigurationProfiles/Settings on any system volume."
    echo ""
    echo "Mounted volumes:"
    ls /Volumes/
    echo ""
    echo "Try:"
    echo '  diskutil mount "Macintosh HD - Data"'
    echo "then run this script again."
    exit 1
fi

echo "Found settings at: $SETTINGS"
echo ""

# Files to remove (cached DEP records that trigger the enrollment nag)
DELETE_FILES=(
    ".cloudConfigHasActivationRecord"
    ".cloudConfigRecordFound"
    ".cloudConfigTimerCheck"
    "com.apple.mdm.depnag.plist"
    "com.apple.mdm.prelogin.plist"
    ".deviceConfigurationBits"
)

echo "--- Removing cached DEP records ---"
deleted=0
for f in "${DELETE_FILES[@]}"; do
    target="$SETTINGS/$f"
    if [ -e "$target" ]; then
        rm -f "$target"
        echo "  Deleted: $f"
        deleted=$((deleted + 1))
    else
        echo "  Not found (OK): $f"
    fi
done
echo ""

if [ "$deleted" -eq 0 ]; then
    echo "WARNING: No DEP cache files were found to delete."
    echo "This volume may not be your main system disk."
    echo ""
    echo "Current volume contents:"
    ls -la "$SETTINGS/"
    echo ""
    echo "All mounted volumes:"
    ls /Volumes/
    echo ""
    echo "If your system disk has a different name, mount it and retry."
    echo ""
fi

# Create marker files that tell macOS "no DEP record here"
echo "--- Creating marker files ---"
touch "$SETTINGS/.cloudConfigProfileInstalled"
echo "  Created: .cloudConfigProfileInstalled"
touch "$SETTINGS/.cloudConfigRecordNotFound"
echo "  Created: .cloudConfigRecordNotFound"
echo ""

# Verify
echo "--- Verification ---"
PASS=true

for f in "${DELETE_FILES[@]}"; do
    if [ -e "$SETTINGS/$f" ]; then
        echo "  FAIL: $f still exists"
        PASS=false
    fi
done

if [ -e "$SETTINGS/.cloudConfigProfileInstalled" ] && [ -e "$SETTINGS/.cloudConfigRecordNotFound" ]; then
    echo "  OK: Marker files in place"
else
    echo "  FAIL: Marker files missing"
    PASS=false
fi

echo ""
if [ "$PASS" = true ] && [ "$deleted" -gt 0 ]; then
    echo "SUCCESS — $deleted DEP record(s) cleared."
    echo ""
    echo "Type 'reboot' to restart."
elif [ "$PASS" = true ] && [ "$deleted" -eq 0 ]; then
    echo "PARTIAL — Markers created but no DEP files were found to delete."
    echo "Check the WARNING above. You may need to mount a different volume."
else
    echo "FAILED — check errors above."
fi
