#!/bin/bash
set -euo pipefail

echo "==============================="
echo "   DEP Enrollment Fix"
echo "==============================="
echo ""

# Mount the data volume — this is where /var/db/ actually lives
# On a booted system it's firmlinked transparently, but in Recovery
# it's a separate APFS volume called "Macintosh HD - Data".
echo "Mounting data volume..."
diskutil mount "Macintosh HD - Data" 2>/dev/null && echo "  Mounted: Macintosh HD - Data" || true
diskutil mount "Macintosh HD" 2>/dev/null && echo "  Mounted: Macintosh HD" || true
echo ""

# Look for the settings directory on the Data volume first
SETTINGS=""
for volname in "Macintosh HD - Data" "Macintosh HD"; do
    candidate="/Volumes/$volname/var/db/ConfigurationProfiles/Settings"
    if [ -d "$candidate" ]; then
        SETTINGS="$candidate"
        break
    fi
done

# Fallback: scan all volumes except Recovery/Base System
if [ -z "$SETTINGS" ]; then
    for vol in /Volumes/*; do
        volname="$(basename "$vol")"
        case "$volname" in
            "macOS Base System"|"Recovery"|"Preboot"|"VM"|"Update") continue ;;
        esac
        candidate="$vol/var/db/ConfigurationProfiles/Settings"
        if [ -d "$candidate" ]; then
            SETTINGS="$candidate"
            break
        fi
    done
fi

if [ -z "$SETTINGS" ]; then
    echo "ERROR: Could not find ConfigurationProfiles/Settings."
    echo ""
    echo "Mounted volumes:"
    ls /Volumes/
    echo ""
    echo "Try manually:"
    echo '  diskutil list'
    echo '  diskutil mount "Macintosh HD - Data"'
    echo "then run this script again."
    exit 1
fi

echo "Found settings at: $SETTINGS"
echo ""
echo "Current contents:"
ls -la "$SETTINGS/"
echo ""

# Files to remove (cached DEP records that trigger the enrollment nag)
DELETE_FILES=(
    ".cloudConfigHasActivationRecord"
    ".cloudConfigRecordFound"
    ".cloudConfigTimerCheck"
    ".deviceConfigurationBits"
    ".profilesDEPTimerCheck"
    "com.apple.mdm.depnag.plist"
    "com.apple.mdm.prelogin.plist"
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
    echo "This may not be the right volume."
    echo ""
    echo "All mounted volumes:"
    ls /Volumes/
    echo ""
    exit 1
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
echo "Remaining contents:"
ls -la "$SETTINGS/"
echo ""

if [ "$PASS" = true ]; then
    echo "SUCCESS — $deleted DEP record(s) cleared."
    echo ""
    echo "Type 'reboot' to restart."
else
    echo "FAILED — check errors above."
fi
