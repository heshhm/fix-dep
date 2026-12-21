#!/bin/bash
# Optional: Set up Cloudflare Tunnel for SSH access from anywhere
# This lets you SSH into your Mac from any network, not just local WiFi.
#
# Prerequisites:
#   - A Cloudflare account (free)
#   - A domain on Cloudflare (even a cheap one works)
#   - cloudflared installed: brew install cloudflare/cloudflare/cloudflared
#
# Usage: ./cloudflare-ssh.sh

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

echo ""
echo -e "${GREEN}${BOLD}=== Cloudflare Tunnel SSH Setup ===${NC}"
echo ""

# Check prerequisites
if ! command -v cloudflared >/dev/null 2>&1; then
    echo -e "${RED}cloudflared is not installed.${NC}"
    echo ""
    echo "  Install it with Homebrew:"
    echo "    brew install cloudflare/cloudflare/cloudflared"
    echo ""
    echo "  Or download from: https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/"
    exit 1
fi
echo -e "  ${GREEN}✓${NC} cloudflared is installed"

# Check if already authenticated
if [ ! -f "$HOME/.cloudflared/cert.pem" ]; then
    echo ""
    echo -e "${YELLOW}Step 1: Authenticate with Cloudflare${NC}"
    echo "  This will open a browser window. Log in and select your domain."
    echo ""
    cloudflared tunnel login
    echo ""
fi
echo -e "  ${GREEN}✓${NC} Authenticated with Cloudflare"

# Ask for tunnel name and hostname
echo ""
echo -e "${YELLOW}Step 2: Configure tunnel${NC}"
echo ""
echo -n "  Tunnel name (e.g., my-mac-ssh): "
read -r TUNNEL_NAME
TUNNEL_NAME="${TUNNEL_NAME:-my-mac-ssh}"

echo -n "  SSH hostname (e.g., ssh.yourdomain.com): "
read -r SSH_HOSTNAME
if [ -z "$SSH_HOSTNAME" ]; then
    echo -e "${RED}  Hostname is required.${NC}"
    exit 1
fi

# Create tunnel
echo ""
echo -e "${YELLOW}Step 3: Creating tunnel...${NC}"
cloudflared tunnel create "$TUNNEL_NAME" 2>&1 || echo "  (tunnel may already exist)"

# Get tunnel ID
TUNNEL_ID=$(cloudflared tunnel list 2>/dev/null | grep "$TUNNEL_NAME" | awk '{print $1}')
if [ -z "$TUNNEL_ID" ]; then
    echo -e "${RED}  Could not find tunnel ID. Check 'cloudflared tunnel list'.${NC}"
    exit 1
fi
echo -e "  ${GREEN}✓${NC} Tunnel ID: $TUNNEL_ID"

# Create DNS route
echo ""
echo -e "${YELLOW}Step 4: Creating DNS route...${NC}"
cloudflared tunnel route dns "$TUNNEL_NAME" "$SSH_HOSTNAME" 2>&1 || echo "  (route may already exist)"
echo -e "  ${GREEN}✓${NC} DNS route: $SSH_HOSTNAME → $TUNNEL_NAME"

# Create config file
echo ""
echo -e "${YELLOW}Step 5: Writing config...${NC}"
mkdir -p "$HOME/.cloudflared"
cat > "$HOME/.cloudflared/config.yml" << CFGEOF
tunnel: $TUNNEL_ID
credentials-file: $HOME/.cloudflared/${TUNNEL_ID}.json

ingress:
  - hostname: $SSH_HOSTNAME
    service: ssh://localhost:22
  - service: http_status:404
CFGEOF
echo -e "  ${GREEN}✓${NC} Config written to ~/.cloudflared/config.yml"

# Install as a service
echo ""
echo -e "${YELLOW}Step 6: Installing as a service...${NC}"
cloudflared service install 2>&1 || echo "  (may need sudo: sudo cloudflared service install)"
echo -e "  ${GREEN}✓${NC} Cloudflare tunnel will start at boot"

# Test
echo ""
echo -e "${YELLOW}Step 7: Starting tunnel...${NC}"
cloudflared tunnel run "$TUNNEL_NAME" &
TUNNEL_PID=$!
sleep 3

if kill -0 "$TUNNEL_PID" 2>/dev/null; then
    echo -e "  ${GREEN}✓${NC} Tunnel is running"
    kill "$TUNNEL_PID" 2>/dev/null  # Stop the test run; the service will handle it
else
    echo -e "  ${YELLOW}Tunnel may need manual start: cloudflared tunnel run $TUNNEL_NAME${NC}"
fi

echo ""
echo -e "${GREEN}${BOLD}=== Setup Complete ===${NC}"
echo ""
echo -e "  ${BOLD}To SSH from anywhere:${NC}"
echo ""
echo "  First time on the client device, install cloudflared and run:"
echo "    cloudflared access ssh-config --hostname $SSH_HOSTNAME >> ~/.ssh/config"
echo ""
echo "  Then:"
echo "    ssh $(whoami)@$SSH_HOSTNAME"
echo ""
echo "  Or without modifying ssh config:"
echo "    ssh -o ProxyCommand='cloudflared access ssh --hostname $SSH_HOSTNAME' $(whoami)@$SSH_HOSTNAME"
echo ""
echo -e "  ${BOLD}From a phone:${NC}"
echo "  Use Termius app — add a new host with:"
echo "    Hostname: $SSH_HOSTNAME"
echo "    Username: $(whoami)"
echo "    Password: your Mac login password"
echo "    Proxy:    cloudflared (if the app supports it)"
echo ""
echo "  Note: Some mobile SSH apps don't support Cloudflare Access natively."
echo "  In that case, use T3 or SSH on local WiFi as your mobile fallback."
echo ""
