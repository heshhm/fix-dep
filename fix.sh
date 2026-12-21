#!/bin/bash

echo "==============================="
echo "   DEP Enrollment Fix"
echo "==============================="
echo ""

# Step 1: Mount the data volume (where /var/db/ actually lives)
echo "--- Mounting volumes ---"
diskutil mount "Macintosh HD - Data" 2>/dev/null && echo "  Mounted: Macintosh HD - Data" || true
diskutil mount "Data" 2>/dev/null && echo "  Mounted: Data" || true
diskutil mount "Macintosh HD" 2>/dev/null && echo "  Mounted: Macintosh HD" || true
echo ""

echo "Mounted volumes:"
ls /Volumes/
echo ""

# Step 2: Find the settings directory
# On macOS, /var is a symlink to /private/var. On the raw APFS data
# volume in Recovery Mode, the symlink may not exist, so we check both.
SETTINGS=""
SEARCH_VOLS=("Macintosh HD - Data" "Data" "Macintosh HD")

# Also add any other volumes (excluding known non-system ones)
for vol in /Volumes/*; do
    volname="$(basename "$vol")"
    case "$volname" in
        "macOS Base System"|"Recovery"|"Preboot"|"VM"|"Update"|"Macintosh HD"|"Macintosh HD - Data"|"Data"|".fseventsd") continue ;;
    esac
    SEARCH_VOLS+=("$volname")
done

for volname in "${SEARCH_VOLS[@]}"; do
    for varpath in "private/var" "var"; do
        candidate="/Volumes/$volname/$varpath/db/ConfigurationProfiles/Settings"
        if [ -d "$candidate" ]; then
            # Prefer a volume that has actual DEP cache files
            for probe in .cloudConfigHasActivationRecord .cloudConfigRecordFound com.apple.mdm.depnag.plist; do
                if [ -e "$candidate/$probe" ]; then
                    SETTINGS="$candidate"
                    echo "Found DEP records at: $SETTINGS"
                    break 3
                fi
            done
            # Remember as fallback if it has the directory but no DEP files
            if [ -z "$SETTINGS" ]; then
                SETTINGS="$candidate"
            fi
        fi
    done
done

if [ -z "$SETTINGS" ]; then
    echo "ERROR: Could not find ConfigurationProfiles/Settings on any volume."
    echo ""
    echo "This can happen if:"
    echo "  - FileVault is on and the disk is locked (run: diskutil apfs list)"
    echo "  - The volume has a non-standard name"
    echo ""
    echo "Try unlocking the Data volume first:"
    echo "  diskutil apfs unlockVolume disk3s5"
    echo "  (enter your Mac login password when prompted)"
    echo ""
    echo "Then run this script again."
    exit 1
fi

echo ""
echo "Using: $SETTINGS"
echo ""
echo "Contents before:"
ls -la "$SETTINGS/" 2>/dev/null || echo "  (could not list)"
echo ""

# Step 3: Delete cached DEP records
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
failed=0
for f in "${DELETE_FILES[@]}"; do
    target="$SETTINGS/$f"
    if [ -e "$target" ]; then
        if rm -f "$target" 2>/dev/null; then
            echo "  Deleted: $f"
            deleted=$((deleted + 1))
        else
            echo "  FAILED to delete: $f (permission denied)"
            failed=$((failed + 1))
        fi
    else
        echo "  Not present: $f"
    fi
done
echo ""

if [ "$failed" -gt 0 ]; then
    echo "ERROR: $failed file(s) could not be deleted."
    echo "Make sure you are running this from Recovery Mode terminal."
    exit 1
fi

if [ "$deleted" -eq 0 ]; then
    echo "WARNING: No DEP cache files were found on this volume."
    echo "This is probably the wrong volume."
    echo ""
    echo "All mounted volumes:"
    ls /Volumes/
    echo ""
    echo "Try mounting a different volume and run again."
    exit 1
fi

# Step 4: Create marker files
echo "--- Creating marker files ---"
touch "$SETTINGS/.cloudConfigProfileInstalled" && echo "  Created: .cloudConfigProfileInstalled" || echo "  FAILED: .cloudConfigProfileInstalled"
touch "$SETTINGS/.cloudConfigRecordNotFound" && echo "  Created: .cloudConfigRecordNotFound" || echo "  FAILED: .cloudConfigRecordNotFound"
echo ""

# Step 5: Verify
echo "--- Verification ---"
PASS=true

for f in "${DELETE_FILES[@]}"; do
    if [ -e "$SETTINGS/$f" ]; then
        echo "  FAIL: $f still exists!"
        PASS=false
    fi
done

if [ -e "$SETTINGS/.cloudConfigProfileInstalled" ] && [ -e "$SETTINGS/.cloudConfigRecordNotFound" ]; then
    echo "  OK: Marker files in place"
else
    echo "  FAIL: Marker files not created"
    PASS=false
fi

echo ""
echo "Contents after:"
ls -la "$SETTINGS/" 2>/dev/null || echo "  (could not list)"
echo ""

if [ "$PASS" = true ]; then
    echo "==============================="
    echo "  SUCCESS — $deleted DEP record(s) cleared"
    echo "==============================="
    echo ""
    echo "Type 'reboot' to restart."
else
    echo "==============================="
    echo "  FAILED — see errors above"
    echo "==============================="
fi
