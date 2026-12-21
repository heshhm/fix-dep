#!/bin/bash
# Gracefully dismiss the DEP enrollment Setup Assistant.
# Uses AppleScript "quit" which the system records as "UserCancelled"
# instead of kill -9 which records as "AbortedDueToError" and triggers
# rapid retries. UserCancelled gives ~45 min of peace between nags.

while true; do
    if pgrep -qf 'Setup Assistant.*ForceMDMEnroll' 2>/dev/null; then
        # Method 1: Tell the app to quit gracefully
        osascript -e 'tell application "Setup Assistant" to quit' 2>/dev/null
        
        # Method 2: If still there, try closing the window via System Events
        sleep 0.3
        if pgrep -qf 'Setup Assistant.*ForceMDMEnroll' 2>/dev/null; then
            osascript 2>/dev/null << 'AS'
            tell application "System Events"
                tell process "Setup Assistant"
                    try
                        keystroke "q" using command down
                    end try
                end tell
            end tell
AS
        fi
        
        # Method 3: Last resort — still kill, but only after graceful attempts failed
        sleep 0.5
        if pgrep -qf 'Setup Assistant.*ForceMDMEnroll' 2>/dev/null; then
            pkill -f 'Setup Assistant.*ForceMDMEnroll' 2>/dev/null
            pkill -f 'mbusertrampoline' 2>/dev/null
            pkill -f 'mbuseragent' 2>/dev/null
            pkill -f 'mbsystemadministration' 2>/dev/null
        fi
        
        logger -t "dep-nag-dismiss" "Dismissed DEP enrollment Setup Assistant"
    fi
    sleep 0.5
done
