#!/bin/bash
set -euo pipefail

echo "==============================="
echo "   DEP Enrollment Fix"
echo "==============================="
echo ""

# In Recovery Mode the system volume is mounted under /Volumes/
# Find it — typically "Macintosh HD" but could differ.
SETTINGS=""
for vol in /Volumes/*; do
    candidate="$vol/var/db/ConfigurationProfiles/Settings"
    if [ -d "$candidate" ]; then
        SETTINGS="$candidate"
        break
    fi
done

if [ -z "$SETTINGS" ]; then
    echo "ERROR: Could not find ConfigurationProfiles/Settings on any mounted volume."
    echo ""
    echo "Mounted volumes:"
    ls /Volumes/
    echo ""
    echo "Try mounting your system disk first:"
    echo '  diskutil mount "Macintosh HD"'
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
for f in "${DELETE_FILES[@]}"; do
    target="$SETTINGS/$f"
    if [ -e "$target" ]; then
        rm -f "$target"
        echo "  Deleted: $f"
    else
        echo "  Not found (OK): $f"
    fi
done
echo ""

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
if [ "$PASS" = true ]; then
    echo "SUCCESS — DEP records cleared."
    echo ""
    echo "Type 'reboot' to restart."
else
    echo "FAILED — check errors above."
fi
