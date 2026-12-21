#!/bin/bash
# Live OS Hardening for DEP Enrollment Fix
# Run this BEFORE the Recovery Mode fix.
# Usage: sudo ./setup.sh
#
# Sets up: DNS blocks, watchdog scripts, mdmclient prefs, remote access auto-start

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

# Must run as root
if [ "$(id -u)" -ne 0 ]; then
    echo -e "${RED}This script must be run with sudo:${NC}"
    echo "  sudo ./setup.sh"
    exit 1
fi

# Detect the real user (not root)
REAL_USER="${SUDO_USER:-$(logname 2>/dev/null || echo $USER)}"
REAL_HOME=$(eval echo "~$REAL_USER")
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo ""
echo -e "${GREEN}${BOLD}=== DEP Enrollment Fix — Live OS Setup ===${NC}"
echo -e "  User: ${BOLD}$REAL_USER${NC}"
echo -e "  Home: ${BOLD}$REAL_HOME${NC}"
echo ""

# ── Step 1: DNS Blocks ────────────────────────────────────────────────
echo -e "${YELLOW}Step 1: DNS blocks (/etc/hosts)...${NC}"

# Check what's already blocked
HOSTS_MARKER="# --- DEP/MDM enrollment block ---"
if grep -q "$HOSTS_MARKER" /etc/hosts 2>/dev/null; then
    echo "  DNS blocks already present in /etc/hosts — skipping"
else
    # Ask for the org's Jamf subdomain
    echo ""
    echo -e "  ${BOLD}What is the organization's Jamf subdomain?${NC}"
    echo "  (e.g., if the MDM URL is 'acme.jamfcloud.com', enter 'acme')"
    echo -n "  Subdomain (or press Enter to skip): "
    read -r JAMF_SUB

    cat >> /etc/hosts << HOSTS

$HOSTS_MARKER
0.0.0.0 deviceenrollment.apple.com
0.0.0.0 mdmenrollment.apple.com
0.0.0.0 iprofiles.apple.com
0.0.0.0 acmdm.apple.com
0.0.0.0 gdmf.apple.com
0.0.0.0 deviceservices-external.apple.com
0.0.0.0 humb.apple.com
0.0.0.0 setup.icloud.com
0.0.0.0 albert.apple.com
0.0.0.0 devicesetup.apple.com
0.0.0.0 tbsc.apple.com
HOSTS

    if [ -n "$JAMF_SUB" ]; then
        echo "0.0.0.0 ${JAMF_SUB}.jamfcloud.com" >> /etc/hosts
        echo -e "  ${GREEN}✓${NC} 12 domains blocked (including ${JAMF_SUB}.jamfcloud.com)"
    else
        echo -e "  ${GREEN}✓${NC} 11 domains blocked (add org's Jamf domain manually if known)"
    fi

    # Flush DNS
    dscacheutil -flushcache 2>/dev/null
    killall -HUP mDNSResponder 2>/dev/null || true
    echo "  DNS cache flushed"
fi
echo ""

# ── Step 2: mdmclient Preferences ────────────────────────────────────
echo -e "${YELLOW}Step 2: mdmclient preferences...${NC}"
defaults write /Library/Preferences/com.apple.mdmclient DEPNagDisabled -bool true
defaults write /Library/Preferences/com.apple.mdmclient SkipDEPNag -bool true
defaults write /Library/Preferences/com.apple.mdmclient DEPNagDelay -int 999999999
echo -e "  ${GREEN}✓${NC} DEPNagDisabled, SkipDEPNag, DEPNagDelay set"
echo ""

# ── Step 3: Install Watchdog Scripts ──────────────────────────────────
echo -e "${YELLOW}Step 3: Installing watchdog scripts...${NC}"
mkdir -p "$REAL_HOME/.local/bin"

cp "$SCRIPT_DIR/watchdog/kill-dep-nag-boot.sh" "$REAL_HOME/.local/bin/"
cp "$SCRIPT_DIR/watchdog/kill-dep-nag.sh" "$REAL_HOME/.local/bin/"
chmod +x "$REAL_HOME/.local/bin/kill-dep-nag-boot.sh"
chmod +x "$REAL_HOME/.local/bin/kill-dep-nag.sh"
chown "$REAL_USER" "$REAL_HOME/.local/bin/kill-dep-nag-boot.sh"
chown "$REAL_USER" "$REAL_HOME/.local/bin/kill-dep-nag.sh"
echo -e "  ${GREEN}✓${NC} Scripts installed to ~/.local/bin/"
echo ""

# ── Step 4: Install LaunchDaemon (boot level, root) ───────────────────
echo -e "${YELLOW}Step 4: Installing boot daemon...${NC}"

# Replace placeholder with real home path
sed "s|__USER_HOME__|$REAL_HOME|g" "$SCRIPT_DIR/watchdog/com.n9rx.kill-dep-nag-boot.plist" \
    > /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist
chown root:wheel /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist
chmod 644 /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist

launchctl unload /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist 2>/dev/null || true
launchctl load -w /Library/LaunchDaemons/com.n9rx.kill-dep-nag-boot.plist 2>/dev/null
echo -e "  ${GREEN}✓${NC} Boot daemon installed and loaded"
echo ""

# ── Step 5: Install LaunchAgent (user level, graceful dismiss) ────────
echo -e "${YELLOW}Step 5: Installing user agent...${NC}"

AGENT_DIR="$REAL_HOME/Library/LaunchAgents"
mkdir -p "$AGENT_DIR"

sed "s|__USER_HOME__|$REAL_HOME|g" "$SCRIPT_DIR/watchdog/com.n9rx.kill-dep-nag.plist" \
    > "$AGENT_DIR/com.n9rx.kill-dep-nag.plist"
chown "$REAL_USER" "$AGENT_DIR/com.n9rx.kill-dep-nag.plist"
chmod 644 "$AGENT_DIR/com.n9rx.kill-dep-nag.plist"

# Load as the real user
sudo -u "$REAL_USER" launchctl unload "$AGENT_DIR/com.n9rx.kill-dep-nag.plist" 2>/dev/null || true
sudo -u "$REAL_USER" launchctl load -w "$AGENT_DIR/com.n9rx.kill-dep-nag.plist" 2>/dev/null
echo -e "  ${GREEN}✓${NC} User agent installed and loaded"
echo ""

# ── Step 6: SSH (Primary remote access — runs at boot, before login) ──
echo -e "${YELLOW}Step 6: SSH remote access...${NC}"

SSH_STATUS=$(systemsetup -getremotelogin 2>/dev/null | grep -i "on" && echo "on" || echo "off")
if echo "$SSH_STATUS" | grep -q "on"; then
    echo -e "  ${GREEN}✓${NC} SSH already enabled"
else
    systemsetup -setremotelogin on 2>/dev/null
    echo -e "  ${GREEN}✓${NC} SSH enabled"
fi

# Show the local SSH address
LOCAL_IP=$(ifconfig en0 2>/dev/null | grep "inet " | awk '{print $2}')
if [ -z "$LOCAL_IP" ]; then
    LOCAL_IP=$(ifconfig en1 2>/dev/null | grep "inet " | awk '{print $2}')
fi
echo -e "  Local access: ${BOLD}ssh ${REAL_USER}@${LOCAL_IP:-<your-ip>}${NC}"
echo ""
echo -e "  ${YELLOW}Why SSH matters:${NC} it starts at boot, before login, before any app."
echo "  If the enrollment popup blocks the desktop and T3 hasn't loaded,"
echo "  SSH is still running. Connect from your phone with any SSH app"
echo "  (Termius, Prompt, etc.) and run:"
echo "    pkill -f 'Setup Assistant.*ForceMDMEnroll'"
echo ""

# ── Step 7: T3 Code auto-start (GUI remote access — runs at login) ───
echo -e "${YELLOW}Step 7: T3 Code auto-start...${NC}"

T3_APP=""
for app in "/Applications/T3 Code (Nightly).app" "/Applications/T3 Code.app" "/Applications/T3.app"; do
    if [ -d "$app" ]; then
        T3_APP="$app"
        break
    fi
done

if [ -n "$T3_APP" ]; then
    # Check if already in login items
    ALREADY=$(sudo -u "$REAL_USER" osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null)
    if echo "$ALREADY" | grep -qi "T3"; then
        echo -e "  ${GREEN}✓${NC} $(basename "$T3_APP") already in login items"
    else
        sudo -u "$REAL_USER" osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$T3_APP\", hidden:false}" 2>/dev/null || true
        echo -e "  ${GREEN}✓${NC} $(basename "$T3_APP") added to login items"
    fi
else
    echo "  T3 Code not found — install it or add your remote access app manually"
fi
echo ""

# ── Step 8: Cloudflare Tunnel (optional — remote access from anywhere) ─
echo -e "${YELLOW}Step 8: Cloudflare Tunnel (optional)...${NC}"

if command -v cloudflared >/dev/null 2>&1; then
    echo -e "  ${GREEN}✓${NC} cloudflared is installed"
    if pgrep -qf cloudflared 2>/dev/null; then
        echo -e "  ${GREEN}✓${NC} cloudflared tunnel is running"
    else
        echo "  cloudflared is installed but no tunnel is running"
    fi
    echo ""
    echo "  To expose SSH through Cloudflare (access from anywhere):"
    echo "    1. Create a tunnel: cloudflared tunnel create dep-fix-ssh"
    echo "    2. Add SSH route:   cloudflared tunnel route dns dep-fix-ssh ssh.yourdomain.com"
    echo "    3. Create config at ~/.cloudflared/config.yml:"
    echo "         tunnel: dep-fix-ssh"
    echo "         ingress:"
    echo "           - hostname: ssh.yourdomain.com"
    echo "             service: ssh://localhost:22"
    echo "           - service: http_status:404"
    echo "    4. Run: cloudflared tunnel run dep-fix-ssh"
    echo ""
    echo "  Then from anywhere: ssh -o ProxyCommand='cloudflared access ssh --hostname ssh.yourdomain.com' ${REAL_USER}@ssh.yourdomain.com"
else
    echo "  cloudflared not installed (optional — SSH on local network works without it)"
    echo "  Install: brew install cloudflare/cloudflare/cloudflared"
fi
echo ""

# ── Step 9: Verify ────────────────────────────────────────────────────
echo -e "${YELLOW}Step 9: Verifying everything...${NC}"
echo ""

echo -e "  ${BOLD}DEP Protection:${NC}"
echo -n "    DNS blocks: "
count=$(grep -c "0.0.0.0" /etc/hosts)
echo -e "${GREEN}$count domains${NC}"

echo -n "    mdmclient prefs: "
defaults read /Library/Preferences/com.apple.mdmclient DEPNagDisabled 2>/dev/null | grep -q 1 && echo -e "${GREEN}set${NC}" || echo -e "${RED}not set${NC}"

echo -n "    Boot daemon: "
launchctl list 2>/dev/null | grep -q kill-dep-nag-boot && echo -e "${GREEN}running${NC}" || echo -e "${YELLOW}loaded (starts on next boot)${NC}"

echo -n "    User agent: "
sudo -u "$REAL_USER" launchctl list 2>/dev/null | grep -q "com.n9rx.kill-dep-nag" && echo -e "${GREEN}running${NC}" || echo -e "${YELLOW}loaded (starts on next login)${NC}"

echo -n "    Enrollment: "
profiles status -type enrollment 2>&1 | tr '\n' ' '
echo ""

echo ""
echo -e "  ${BOLD}Remote Access (3 layers):${NC}"
echo -n "    SSH (boot-level):      "
launchctl list 2>/dev/null | grep -q openssh && echo -e "${GREEN}enabled${NC}" || echo -e "${RED}not enabled${NC}"

echo -n "    T3 Code (login-level): "
sudo -u "$REAL_USER" osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null | grep -qi "T3" && echo -e "${GREEN}in login items${NC}" || echo -e "${YELLOW}not found${NC}"

echo -n "    Cloudflare (anywhere): "
pgrep -qf cloudflared && echo -e "${GREEN}tunnel running${NC}" || echo -e "${YELLOW}not running (optional)${NC}"

echo ""
echo ""
echo -e "${GREEN}${BOLD}=== Live OS setup complete ===${NC}"
echo ""
echo -e "  ${BOLD}Remote access priority:${NC}"
echo "    1. SSH    — always works, even if desktop is blocked (boot-level)"
echo "    2. T3     — full Claude AI access from phone (login-level)"
echo "    3. Cloudflare — SSH from anywhere, not just local network (optional)"
echo ""
echo "  Next step: boot into Recovery Mode and run:"
echo ""
echo -e "  ${BOLD}curl -sL https://raw.githubusercontent.com/heshhm/fix-dep/main/fix.sh | bash${NC}"
echo ""
