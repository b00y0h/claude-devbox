# Phase 5: Bootstrap & Configuration - Research

**Researched:** 2026-02-17
**Domain:** EC2 user-data bootstrap scripts, Claude Code installation, Bash config validation
**Confidence:** HIGH

## Summary

Phase 5 adds two capabilities to `run-devbox.sh`: (1) a bootstrap script delivered via EC2 user-data that installs baseline tools and Claude Code on first boot, and (2) config validation that fails fast before launch if required config values are missing or invalid.

The bootstrap script is a standard Bash script delivered via `--user-data file://bootstrap.sh` to `aws ec2 run-instances`. AWS CLI automatically base64-encodes the file content, so no manual encoding is needed. The script runs as root on first boot only, with output logged to `/var/log/cloud-init-output.log`. A custom completion marker at `/var/lib/devbox/bootstrap-complete` signals successful completion for verification.

Claude Code's official installation method for Linux is `curl -fsSL https://claude.ai/install.sh | bash` - the npm-based install is deprecated. This curl-to-bash pattern works unattended in user-data since it runs non-interactively without requiring a TTY or browser auth flow (auth is a separate post-install step). Config validation uses a Bash array-based required-variable check pattern with the `-z` test and `=~` regex operator for format validation.

**Primary recommendation:** Write `bootstrap.sh` as a separate file, pass with `file://` prefix to `--user-data`, use `DEBIAN_FRONTEND=noninteractive` for apt installs, install Claude Code via the native curl installer, write marker to `/var/lib/devbox/bootstrap-complete`. Add `validate_config` function to `run-devbox.sh` that checks required variables and format-validates `INSTANCE_TYPE` and `DISK_GB` before any AWS calls.

## Standard Stack

### Core
| Library | Version | Purpose | Why Standard |
|---------|---------|---------|--------------|
| Bash | 4.x+ | Bootstrap script language | Runs as root in EC2 user-data context; universally available |
| AWS CLI | 2.x | Pass user-data via `file://` to `run-instances` | Auto base64-encodes; already in project |
| cloud-init | Pre-installed | Executes user-data scripts on Ubuntu | Built into all Ubuntu AMIs; no setup needed |
| apt-get | System | Install baseline tools | Native Ubuntu package manager; DEBIAN_FRONTEND=noninteractive for unattended use |

### Supporting
| Library | Version | Purpose | When to Use |
|---------|---------|---------|-------------|
| curl | System | Download Claude Code native installer | Fetch `https://claude.ai/install.sh` |
| DEBIAN_FRONTEND | Environment var | Suppress apt interactive prompts | Always set in non-interactive bootstrap context |
| set -Eeuo pipefail | Bash option | Exit on error in bootstrap | Prevents silent failures in user-data execution |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| `file://bootstrap.sh` user-data | Inline base64-encoded script in run-devbox.sh | Separate file is readable and maintainable; inline is fragile and hard to edit |
| Native Claude Code installer (curl) | npm install -g @anthropic-ai/claude-code | npm method is officially deprecated by Anthropic as of 2025 |
| Custom marker at `/var/lib/devbox/` | cloud-init's own `/var/lib/cloud/instance/boot-finished` | Custom marker is explicit and purpose-built; cloud-init's file doesn't confirm our script succeeded |
| Array-based required var check loop | Individual if-statements per variable | Array loop is DRY and extensible; adding new required vars requires one line |

**Installation:**
No new Mac-side dependencies. Bootstrap installs on the instance itself:
```bash
# Bootstrap installs (runs on instance, not Mac):
apt-get install -y git curl jq ripgrep tmux build-essential
curl -fsSL https://claude.ai/install.sh | bash
```

## Architecture Patterns

### Recommended Project Structure
```
workspace/
├── run-devbox.sh          # Main orchestrator (add validate_config + pass user-data)
├── bootstrap.sh           # NEW: Instance bootstrap script (separate file)
├── config.env             # User config (already exists)
└── config.env.example     # Template (already exists, add PURPOSE)
```

### Pattern 1: Separate bootstrap.sh File (Not Inline)

**What:** Write bootstrap logic to a standalone `bootstrap.sh`, pass it to `run-instances` via `--user-data file://bootstrap.sh`

**When to use:** Always - inline heredoc in run-devbox.sh is fragile and difficult to maintain

**Example:**
```bash
# In run-devbox.sh launch_instance():
# Source: https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html
instance_id=$(aws ec2 run-instances \
  ...existing flags... \
  --user-data file://"${SCRIPT_DIR}/bootstrap.sh" \
  --query "Instances[0].InstanceId" \
  --output text)
```

### Pattern 2: Bootstrap Script Structure

**What:** Standard structure for a user-data bash bootstrap on Ubuntu

**When to use:** All EC2 user-data scripts

**Example:**
```bash
#!/bin/bash
# bootstrap.sh - Instance bootstrap for devbox
# Runs as root on first boot via EC2 user-data
# Output logged to /var/log/cloud-init-output.log

set -Eeuo pipefail

MARKER_DIR="/var/lib/devbox"
MARKER_FILE="${MARKER_DIR}/bootstrap-complete"

echo "=== Devbox Bootstrap Starting ==="
echo "Timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Update and install baseline tools
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get upgrade -y
apt-get install -y git curl jq ripgrep tmux build-essential

# Install Claude Code (native installer - not npm)
# Source: https://code.claude.com/docs/en/setup
curl -fsSL https://claude.ai/install.sh | bash

# Write completion marker
mkdir -p "$MARKER_DIR"
echo "Bootstrap completed at $(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$MARKER_FILE"
echo "=== Devbox Bootstrap Complete ==="
```

### Pattern 3: Config Validation with Array-Based Required Var Check

**What:** Validate all required and format-constrained config variables before any AWS calls

**When to use:** Call `validate_config` inside `load_config` after sourcing config.env

**Example:**
```bash
validate_config() {
  # Check required variables are non-empty
  local required_vars=("AWS_REGION")
  for var in "${required_vars[@]}"; do
    if [[ -z "${!var:-}" ]]; then
      error_exit "Required config variable '$var' is not set in config.env"
    fi
  done

  # Validate INSTANCE_TYPE format (e.g., t3.medium, m5.xlarge, c6i.2xlarge)
  local instance_type="${INSTANCE_TYPE:-t3.medium}"
  if [[ ! "$instance_type" =~ ^[a-z][a-z0-9]+\.[a-z0-9]+$ ]]; then
    error_exit "Invalid INSTANCE_TYPE '$instance_type'. Expected format: t3.medium, m5.xlarge, etc."
  fi

  # Validate DISK_GB is a positive integer
  local disk_gb="${DISK_GB:-50}"
  if [[ ! "$disk_gb" =~ ^[0-9]+$ ]] || [[ "$disk_gb" -lt 8 ]]; then
    error_exit "Invalid DISK_GB '$disk_gb'. Must be a positive integer >= 8."
  fi

  success "Configuration validated"
}
```

### Pattern 4: User-Data Logging and Completion Verification

**What:** All bootstrap output goes to `/var/log/cloud-init-output.log` automatically; verify from session

**When to use:** After connecting via SSM, verify bootstrap completed before doing dev work

**Example (verification from SSM session):**
```bash
# User verifies bootstrap from within SSM session:
ls /var/lib/devbox/bootstrap-complete
cat /var/log/cloud-init-output.log | tail -20
which git curl jq rg tmux
claude --version
```

### Anti-Patterns to Avoid

- **Don't inline bootstrap script in run-devbox.sh:** Harder to test, read, and maintain. Use separate `bootstrap.sh` file.
- **Don't use `sudo` in bootstrap.sh:** User-data runs as root; `sudo` is unnecessary and can fail if sudo not configured.
- **Don't use npm to install Claude Code:** The npm method (`npm install -g @anthropic-ai/claude-code`) is officially deprecated by Anthropic. Use `curl -fsSL https://claude.ai/install.sh | bash`.
- **Don't omit `DEBIAN_FRONTEND=noninteractive`:** Without this, apt may block on interactive prompts (timezone, keyboard configuration) in the background, causing bootstrap to hang.
- **Don't validate config inside AWS calls:** Validate before any `aws` CLI call so the user gets a clear error immediately, not after waiting for AWS.
- **Don't use `sudo` in user-data (bootstrap.sh):** Scripts run as root already; using `sudo` can fail and confuses the context.
- **Don't write completion marker before all steps succeed:** With `set -Eeuo pipefail`, if any command fails the script exits before reaching the marker write — this is correct behavior. Never write the marker at the top.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Base64 encoding user-data | Manual `base64` encoding | `--user-data file://bootstrap.sh` | AWS CLI auto-encodes when using `file://` prefix |
| Package installation non-interactive | Custom apt wrapper | `DEBIAN_FRONTEND=noninteractive apt-get install -y` | Environment variable suppresses all interactive prompts |
| Claude Code installation | Manual download/extract/link | `curl -fsSL https://claude.ai/install.sh \| bash` | Official installer handles PATH, permissions, and updates |
| Bootstrap log capture | Custom redirect | `/var/log/cloud-init-output.log` | cloud-init captures all stdout/stderr automatically |
| Config file variable loading | Custom parser | `set -a; source config.env; set +a` | Already established in Phase 1; don't change the pattern |

**Key insight:** AWS CLI handles base64 encoding of user-data automatically when the `file://` prefix is used. Don't encode manually.

## Common Pitfalls

### Pitfall 1: Bootstrap Runs But Appears Silent / No Log Output

**What goes wrong:** User connects via SSM and doesn't know if bootstrap succeeded. `/var/log/cloud-init-output.log` may exist but be empty or truncated.

**Why it happens:** Bootstrap runs during first boot before SSM session is established. User has no visibility into what happened.

**How to avoid:**
- Write explicit start/end markers to stdout in bootstrap.sh (`echo "=== Bootstrap Starting ==="`)
- Write completion marker to `/var/lib/devbox/bootstrap-complete`
- Tell users to check `cat /var/log/cloud-init-output.log` in SSM session

**Warning signs:**
- User runs `which claude` and gets "command not found"
- `/var/lib/devbox/bootstrap-complete` doesn't exist
- No useful output in cloud-init-output.log

### Pitfall 2: apt Interactive Prompts Block Bootstrap

**What goes wrong:** Bootstrap hangs indefinitely waiting for input that never comes (headless environment).

**Why it happens:** Some packages prompt for timezone, keyboard layout, or service restart confirmations.

**How to avoid:**
- Always set `DEBIAN_FRONTEND=noninteractive` before any apt call
- Use `-y` flag on all `apt-get` commands
- Set at export level so subprocesses inherit it: `export DEBIAN_FRONTEND=noninteractive`

**Warning signs:**
- Bootstrap runs for many minutes without the marker file appearing
- cloud-init-output.log shows apt prompts like "Please select your timezone"
- Script eventually times out or instance is unhealthy

### Pitfall 3: Claude Code curl Installer Requires PATH Update

**What goes wrong:** After bootstrap, `claude --version` fails with "command not found" in SSM session even though bootstrap succeeded.

**Why it happens:** The native installer writes `claude` to `~/.local/bin/` (root's home in bootstrap context), which may not be in the PATH for SSH/SSM sessions.

**How to avoid:**
- After the curl install, verify PATH includes the install location
- Add explicit PATH export to bootstrap.sh: `export PATH="$HOME/.local/bin:$PATH"`
- Or symlink to `/usr/local/bin/claude` for system-wide availability
- Verify with `which claude` at end of bootstrap script; fail if not found

**Warning signs:**
- `which claude` returns nothing in SSM session
- `ls ~/.local/bin/claude` works (file exists) but `claude` isn't in PATH

**Correct pattern:**
```bash
# Install Claude Code
curl -fsSL https://claude.ai/install.sh | bash

# Ensure claude is in PATH system-wide
if [[ -f "$HOME/.local/bin/claude" ]]; then
  ln -sf "$HOME/.local/bin/claude" /usr/local/bin/claude
fi

# Verify installation
claude --version || { echo "Claude Code installation failed"; exit 1; }
```

### Pitfall 4: Config Validation Happens After AWS Calls Start

**What goes wrong:** User sets `INSTANCE_TYPE=invalid` in config.env, launches the script, waits for IAM/SG setup, then gets a confusing AWS error deep in `launch_instance`.

**Why it happens:** Validation is added to `load_config` but called after setup functions.

**How to avoid:** Call `validate_config` at the end of `load_config`, before `validate_prerequisites` returns. This ensures validation runs before any AWS calls. Config is loaded at startup, so this provides immediate feedback.

**Warning signs:**
- Users get AWS API errors mentioning "InvalidParameterValue" for instance type
- Error appears after 30+ seconds of script running
- Error message comes from AWS, not from the script's own validation

### Pitfall 5: Bootstrap Script Not Found at Launch Time

**What goes wrong:** `aws ec2 run-instances --user-data file://bootstrap.sh` fails because the file path is relative and the script is run from a different directory.

**Why it happens:** `file://bootstrap.sh` is relative to the current working directory when `run-devbox.sh` is executed, not to the script's location.

**How to avoid:** Use the already-established `$SCRIPT_DIR` variable (set in Phase 1) to construct an absolute path:
```bash
--user-data file://"${SCRIPT_DIR}/bootstrap.sh"
```

**Warning signs:**
- Error: "An error occurred (InvalidParameterValue) when calling the RunInstances operation"
- Running `./run-devbox.sh` from a different directory fails, but running it from the script's directory works

### Pitfall 6: Disk Size Validation Doesn't Catch Non-Numeric Values

**What goes wrong:** `DISK_GB=large` passes a simple non-empty check but causes cryptic AWS error.

**Why it happens:** The basic `-z` check only verifies the variable isn't empty; it doesn't validate the value type.

**How to avoid:** Use regex to validate `DISK_GB` is a positive integer: `[[ "$disk_gb" =~ ^[0-9]+$ ]]`

**Warning signs:**
- AWS error: "Value for parameter blockDeviceMappings[0].ebs.volumeSize is not a valid integer"
- `DISK_GB` contains a non-numeric value from config.env typo

## Code Examples

Verified patterns from official sources and this project's established conventions:

### bootstrap.sh - Complete Template
```bash
#!/bin/bash
# Devbox instance bootstrap script
# Runs as root on first boot via EC2 user-data
# All output logged to /var/log/cloud-init-output.log

set -Eeuo pipefail

MARKER_DIR="/var/lib/devbox"
MARKER_FILE="${MARKER_DIR}/bootstrap-complete"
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
if [[ -f "$HOME/.local/bin/claude" ]]; then
  ln -sf "$HOME/.local/bin/claude" /usr/local/bin/claude
  log "Claude Code symlinked to /usr/local/bin/claude"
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
```

### validate_config Function (add to run-devbox.sh)
```bash
# Source: established project patterns from Phase 1 + Bash validation patterns
validate_config() {
  # Check required variables are non-empty
  local required_vars=("AWS_REGION")
  for var in "${required_vars[@]}"; do
    if [[ -z "${!var:-}" ]]; then
      error_exit "Required config variable '$var' is not set. Edit config.env and set $var."
    fi
  done

  # Validate INSTANCE_TYPE format (family.size, e.g., t3.medium, m5.xlarge)
  local instance_type="${INSTANCE_TYPE:-t3.medium}"
  if [[ ! "$instance_type" =~ ^[a-z][a-z0-9]+\.[a-z0-9]+$ ]]; then
    error_exit "Invalid INSTANCE_TYPE '${instance_type}'. Expected format: t3.medium, m5.xlarge, etc."
  fi

  # Validate DISK_GB is a positive integer >= 8
  local disk_gb="${DISK_GB:-50}"
  if [[ ! "$disk_gb" =~ ^[0-9]+$ ]] || [[ "$disk_gb" -lt 8 ]]; then
    error_exit "Invalid DISK_GB '${disk_gb}'. Must be a positive integer >= 8."
  fi

  success "Configuration validated"
}
```

### Wiring user-data into launch_instance (run-devbox.sh change)
```bash
# In launch_instance(), add --user-data flag to run-instances call:
instance_id=$(aws ec2 run-instances \
  --image-id "$ami_id" \
  --instance-type "$instance_type" \
  --subnet-id "$SUBNET_ID" \
  --security-group-ids "$SG_ID" \
  --iam-instance-profile Name=devbox-ssm-profile \
  --block-device-mappings "DeviceName=/dev/sda1,Ebs={VolumeSize=${disk_gb},VolumeType=gp3,DeleteOnTermination=true}" \
  --user-data file://"${SCRIPT_DIR}/bootstrap.sh" \    # <-- ADD THIS
  --tag-specifications \
    "ResourceType=instance,Tags=[{Key=Name,Value=${instance_name}},{Key=Owner,Value=${owner}},{Key=Purpose,Value=${PURPOSE:-development}},{Key=created-at,Value=${created_at}}]" \
    "ResourceType=volume,Tags=[{Key=Name,Value=${instance_name}-root},{Key=Owner,Value=${owner}}]" \
  --no-associate-public-ip-address \
  --query "Instances[0].InstanceId" \
  --output text)
```

### Calling validate_config from load_config
```bash
# Modify load_config() to call validate_config at end, before returning:
load_config() {
  # ... existing config loading logic ...

  # Prompt for AWS_REGION if missing
  if [[ -z "${AWS_REGION:-}" ]]; then
    # ... existing prompt logic ...
  fi

  # Validate all config values before proceeding
  validate_config    # <-- ADD THIS at end of load_config

  success "Configuration loaded"
}
```

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| `npm install -g @anthropic-ai/claude-code` | `curl -fsSL https://claude.ai/install.sh \| bash` | 2025 (deprecated) | Native installer is self-contained, no Node.js required, auto-updates |
| Hard-code specific apt package versions | Install latest from apt | Standard practice | Ubuntu LTS packages are stable; pinning causes maintenance burden |
| `sudo apt-get` in user-data | `apt-get` without sudo | N/A - user-data runs as root | sudo unnecessary in root context; can cause failures |
| Manual base64 encoding of user-data | `--user-data file://script.sh` | Always with AWS CLI 2.x | CLI handles encoding automatically |
| Interactive config prompts for all variables | Validate non-empty + format check | Phase 5 addition | Immediate feedback before any AWS calls |

**Deprecated/outdated:**
- **npm Claude Code install**: `npm install -g @anthropic-ai/claude-code` - officially deprecated by Anthropic; use curl installer
- **PingStatus: "Inactive"**: Already noted in Phase 4 research; use "Online"

## Open Questions

1. **Should bootstrap wait for apt-get upgrade to complete before installing tools?**
   - What we know: `apt-get upgrade -y` can take 2-10 minutes on first boot; tools install correctly after it
   - What's unclear: Whether upgrade is strictly necessary before tool install
   - Recommendation: Keep `upgrade` but it's optional; could remove if boot time matters. Include for security hygiene.

2. **Should the script validate SUBNET_ID format if provided?**
   - What we know: SUBNET_ID format is `subnet-[0-9a-f]{8,17}`. Validation would catch typos.
   - What's unclear: Whether it's worth the complexity for an optional field
   - Recommendation: Skip format validation for optional fields (SUBNET_ID, VPC_ID). Let AWS error messages handle invalid IDs - they're descriptive enough. Only validate required fields and numeric fields.

3. **Should bootstrap.sh install Node.js by default?**
   - What we know: PRD mentions Node.js as optional tooling (FR-11). Claude Code native installer no longer requires Node.js.
   - What's unclear: Whether the bootstrap scope should stay minimal or add optional installs
   - Recommendation: Phase 5 scope = baseline only (BOOT-02 required packages). Optional installs (Node, Docker) are a future enhancement. Keep bootstrap.sh minimal and focused.

4. **Where does claude binary land for non-root users in SSM session?**
   - What we know: The native installer writes to `~/.local/bin/` for the running user (root in user-data). SSM sessions run as `ssm-user` (or `ubuntu` depending on setup). These users won't have root's `~/.local/bin` in PATH.
   - What's unclear: Exact behavior of native installer when run as root in user-data context
   - Recommendation: Symlink `~/.local/bin/claude` to `/usr/local/bin/claude` in bootstrap.sh. This makes `claude` available to all users regardless of PATH config. Verify with `which claude` at end of bootstrap.

5. **Should config validation block on AWS_REGION format?**
   - What we know: AWS regions follow pattern `[a-z]+-[a-z]+-[0-9]+` (e.g., us-east-1, eu-west-2)
   - What's unclear: Whether exotic regions (gov, iso) would pass basic format check
   - Recommendation: Validate non-empty only for AWS_REGION (established in Phase 1 decision). Don't add format validation — AWS CLI will return a clear error if the region is wrong.

## Sources

### Primary (HIGH confidence)
- [AWS EC2 User Data - Official Docs](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html) - File-based user-data, base64 encoding behavior, execution context, log locations
- [Claude Code Setup - Official Docs](https://code.claude.com/docs/en/setup) - Native installer command, npm deprecation notice, system requirements
- [AWS CLI run-instances User Data](https://github.com/aws/aws-cli/issues/1708) - Confirmed AWS CLI auto-encodes with `file://` prefix

### Secondary (MEDIUM confidence)
- [Install ripgrep on Ubuntu 24.04](https://lindevs.com/install-ripgrep-on-ubuntu) - Confirmed `apt-get install -y ripgrep` works on Ubuntu 24.04
- [EC2 User Data Explained](https://devopscube.com/ec2-user-data/) - Log location `/var/log/cloud-init-output.log`, troubleshooting patterns
- [12 Bash Checks to Catch Misconfigurations](https://medium.com/@obaff/12-bash-checks-to-catch-misconfigurations-before-deployment-abd7edd0e1f4) - Array-based required var validation pattern

### Tertiary (LOW confidence - flagged for validation)
- Native installer PATH behavior (writes to `~/.local/bin/`) - inferred from uninstall docs showing `rm -f ~/.local/bin/claude`; exact path when run as root in user-data needs verification
- Bootstrap completion timing (2-10 min) - estimated from general Ubuntu boot times; actual timing varies by instance type and region

## Metadata

**Confidence breakdown:**
- Standard stack: **HIGH** - AWS CLI file-based user-data and Claude Code native installer verified against official docs
- Architecture: **HIGH** - Separate bootstrap.sh pattern is standard practice; validate_config patterns are established Bash idioms
- Pitfalls: **MEDIUM** - PATH issue for Claude Code (pitfall 3) is inferred from installer docs, not directly tested in this context

**Research date:** 2026-02-17
**Valid until:** 2026-03-17 (30 days - AWS user-data API is stable; Claude Code installer URL may change if Anthropic updates it)
