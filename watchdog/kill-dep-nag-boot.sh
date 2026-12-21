#!/bin/bash
# Root-level DEP nag killer — runs at boot before any user logs in.
# Kills mdmclient and Setup Assistant to prevent the enrollment window
# from appearing at the login screen or desktop.

while true; do
    # Kill Setup Assistant enrollment (graceful first, then force)
    if pgrep -qf 'Setup Assistant.*ForceMDMEnroll' 2>/dev/null; then
        # Try graceful quit via kill (SIGTERM, not SIGKILL)
        pkill -f 'Setup Assistant.*ForceMDMEnroll' 2>/dev/null
        pkill -f 'mbusertrampoline' 2>/dev/null
        pkill -f 'mbuseragent' 2>/dev/null
        pkill -f 'mbsystemadministration' 2>/dev/null
        logger -t "dep-nag-boot" "Dismissed enrollment Setup Assistant at boot level"
    fi
    sleep 0.3
done
