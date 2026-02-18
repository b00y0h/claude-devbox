#!/bin/bash
# bootstrap.sh - Instance bootstrap for devbox
# Runs as root on first boot via EC2 user-data
# Output logged to /var/log/cloud-init-output.log
# Pass to run-instances via: --user-data file://"${SCRIPT_DIR}/bootstrap.sh"

set -Eeuo pipefail

# Ensure HOME is set (user-data context doesn't guarantee it)
export HOME="${HOME:-/root}"

MARKER_DIR="/var/lib/devbox"
MARKER_FILE="/var/lib/devbox/bootstrap-complete"
LOG_PREFIX="[devbox-bootstrap]"

log() {
  echo "${LOG_PREFIX} $*"
}

log "=== Starting devbox bootstrap at $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="

# Update system packages
export DEBIAN_FRONTEND=noninteractive
log "Updating system packages..."
apt-get update -y
apt-get upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"

# Install baseline tools
log "Installing baseline tools..."
apt-get install -y git curl jq ripgrep tmux build-essential

# Install Claude Code (official native installer - npm is deprecated)
# Source: https://code.claude.com/docs/en/setup
log "Installing Claude Code..."
curl -fsSL https://claude.ai/install.sh | bash

# Make claude available system-wide (installer puts it in ~/.local/bin)
# Copy instead of symlink - /root/.local/bin isn't accessible to ssm-user
if [[ -f "$HOME/.local/bin/claude" ]]; then
  cp "$HOME/.local/bin/claude" /usr/local/bin/claude
  chmod +x /usr/local/bin/claude
  log "Claude Code copied to /usr/local/bin/claude"
fi

# Verify installations
log "Verifying installations..."
git --version
jq --version
rg --version
tmux -V
claude --version

# Write completion marker
log "Writing completion marker..."
mkdir -p "$MARKER_DIR"
cat > "$MARKER_FILE" <<EOF
Bootstrap completed successfully
Timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)
Instance: $(curl -sf http://169.254.169.254/latest/meta-data/instance-id 2>/dev/null || echo "unknown")
EOF

log "=== Devbox bootstrap complete at $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="
