#!/usr/bin/env bash
#
# Ephemeral Claude Code Devbox - Main Entry Script
# Validates prerequisites and provisions ephemeral development environment
#

set -Eeuo pipefail

# Color codes for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m' # No Color

# Script directory for finding config files
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly CONFIG_FILE="${SCRIPT_DIR}/config.env"
readonly CONFIG_EXAMPLE="${SCRIPT_DIR}/config.env.example"

# Session state directory and files
readonly DEVBOX_DIR="${HOME}/.devbox"
readonly SESSION_STATE_FILE="${DEVBOX_DIR}/session-state"
readonly SESSION_LOG_FILE="${DEVBOX_DIR}/session-history.log"

# Global array for validated, available ports
declare -a FORWARD_PORTS_ARRAY=()

# Global array for port forwarding process IDs
declare -a PORT_FORWARD_PIDS=()

#######################################
# Print success message with green checkmark
# Arguments:
#   Message to print
# Outputs:
#   Writes message to stdout
#######################################
success() {
  echo -e "${GREEN}✓${NC} $1"
}

#######################################
# Print error message with red X and exit
# Arguments:
#   Error message to print
# Outputs:
#   Writes message to stderr and exits with code 1
#######################################
error_exit() {
  echo -e "${RED}✗${NC} $1" >&2
  exit 1
}

#######################################
# Print warning message with yellow indicator
# Arguments:
#   Warning message to print
# Outputs:
#   Writes message to stdout
#######################################
warning() {
  echo -e "${YELLOW}⚠${NC} $1"
}

#######################################
# Get hourly price for instance type
# Arguments:
#   instance_type: EC2 instance type (e.g., t3.medium)
# Outputs:
#   Hourly price as string, or "unknown" if type not in table
#######################################
get_instance_price() {
  local instance_type="$1"

  # Hardcoded pricing table (us-east-1 on-demand Linux, approximate)
  declare -A prices=(
    ["t3.micro"]="0.0104"
    ["t3.small"]="0.0208"
    ["t3.medium"]="0.0416"
    ["t3.large"]="0.0832"
    ["t3.xlarge"]="0.1664"
    ["t3.2xlarge"]="0.3328"
    ["m5.large"]="0.096"
    ["m5.xlarge"]="0.192"
    ["m5.2xlarge"]="0.384"
    ["c5.large"]="0.085"
    ["c5.xlarge"]="0.17"
  )

  if [[ -n "${prices[$instance_type]:-}" ]]; then
    echo "${prices[$instance_type]}"
  else
    echo "unknown"
  fi
}

#######################################
# Display cost estimate in user-friendly format
# Arguments:
#   instance_type: EC2 instance type
# Outputs:
#   Cost estimate line: "$X.XX/hr (~$Y/month)"
#######################################
show_cost_estimate() {
  local instance_type="$1"
  local hourly_price
  hourly_price=$(get_instance_price "$instance_type")

  if [[ "$hourly_price" == "unknown" ]]; then
    echo "  Cost: Unknown (instance type not in pricing table)"
    return
  fi

  # Calculate monthly (hourly * 730) using awk for decimal arithmetic
  local monthly
  monthly=$(awk "BEGIN {printf \"%.2f\", $hourly_price * 730}")

  # Smart round monthly: whole dollar if >= 10, else 2 decimals
  local monthly_display
  if (( $(awk "BEGIN {print ($monthly >= 10)}") )); then
    monthly_display=$(printf "%.0f" "$monthly")
  else
    monthly_display=$(printf "%.2f" "$monthly")
  fi

  echo "  Cost: \$${hourly_price}/hr (~\$${monthly_display}/month)"
}

#######################################
# Initialize session state file with start time and instance metadata
# Arguments:
#   instance_id: EC2 instance ID
#   instance_type: EC2 instance type (e.g., t3.medium)
#   instance_name: Instance Name tag value
# Creates:
#   ~/.devbox/session-state with session metadata
#######################################
init_session_state() {
  local instance_id="$1"
  local instance_type="$2"
  local instance_name="$3"

  # Ensure devbox directory exists
  mkdir -p "$DEVBOX_DIR"

  # Write session state (simple key=value format for easy parsing)
  cat > "$SESSION_STATE_FILE" <<EOF
START_TIME=$(date +%s)
START_TIME_HUMAN="$(date -u +"%Y-%m-%d %H:%M:%S UTC")"
INSTANCE_ID=${instance_id}
INSTANCE_TYPE=${instance_type}
INSTANCE_NAME=${instance_name}
REGION=${AWS_REGION}
HOURLY_RATE=$(get_instance_price "$instance_type")
EOF
}

#######################################
# Load session state from file into global variables
# Sets globals: SESSION_START_TIME, SESSION_INSTANCE_ID, etc.
# Returns:
#   0 if state file exists and was loaded
#   1 if no state file
#######################################
load_session_state() {
  if [[ ! -f "$SESSION_STATE_FILE" ]]; then
    return 1
  fi
  # Source the state file to set variables
  # shellcheck disable=SC1090
  source "$SESSION_STATE_FILE"
  return 0
}

#######################################
# Format seconds into human-readable duration
# Arguments:
#   seconds: Total seconds
# Outputs:
#   Human-readable string like "2h 15m" or "45m" or "<1m"
#######################################
format_duration() {
  local seconds="$1"
  local hours=$((seconds / 3600))
  local minutes=$(((seconds % 3600) / 60))

  if [[ $hours -gt 0 ]]; then
    echo "${hours}h ${minutes}m"
  elif [[ $minutes -gt 0 ]]; then
    echo "${minutes}m"
  else
    echo "<1m"
  fi
}

#######################################
# Validate a single port number
# Arguments:
#   port: Port number to validate
# Returns:
#   0 if valid (numeric, 1-65535), 1 if invalid
# Outputs:
#   Error message to stderr on failure
#######################################
validate_port_number() {
  local port="$1"
  if ! [[ "$port" =~ ^[0-9]+$ ]] || [[ "$port" -lt 1 ]] || [[ "$port" -gt 65535 ]]; then
    echo "ERROR: Invalid port number: $port (must be 1-65535)" >&2
    return 1
  fi
  return 0
}

#######################################
# Check if a local port is available
# Arguments:
#   port: Port number to check
# Returns:
#   0 if available (no listener), 1 if in use
# Outputs:
#   Error message to stderr on failure with troubleshooting hint
#######################################
check_port_available() {
  local port="$1"
  if lsof -Pi ":$port" -sTCP:LISTEN -t >/dev/null 2>&1; then
    echo "ERROR: Port $port already in use" >&2
    echo "  To identify process: lsof -i :$port" >&2
    return 1
  fi
  return 0
}

#######################################
# Parse and validate comma or space-separated port list
# Arguments:
#   port_string: String like "3000,8080" or "3000 8080"
# Returns:
#   0 if all ports valid, 1 if any invalid
# Outputs:
#   Space-separated validated ports to stdout
#######################################
parse_port_list() {
  local port_string="$1"
  local -a ports=()
  # Replace commas with spaces, then split
  port_string="${port_string//,/ }"
  read -ra ports <<< "$port_string"

  local validated=""
  for port in "${ports[@]}"; do
    port=$(echo "$port" | tr -d ' ')  # Trim whitespace
    [[ -z "$port" ]] && continue
    validate_port_number "$port" || return 1
    validated+="$port "
  done
  echo "${validated% }"  # Trim trailing space
}

#######################################
# Configure port forwarding from config and CLI
# Arguments:
#   cli_ports: Port list from --ports flag (or empty string)
# Returns:
#   0 if ports configured successfully, 1 on validation error
# Sets:
#   FORWARD_PORTS_ARRAY global with validated, available ports
#######################################
configure_port_forwarding() {
  local cli_ports="$1"

  # Merge config and CLI ports
  local all_ports="${FORWARD_PORTS:-}"
  if [[ -n "$cli_ports" ]]; then
    all_ports="$all_ports $cli_ports"
  fi

  # Empty is valid (no forwarding)
  if [[ -z "$all_ports" || "$all_ports" =~ ^[[:space:]]*$ ]]; then
    FORWARD_PORTS_ARRAY=()
    return 0
  fi

  # Parse and validate
  local validated
  validated=$(parse_port_list "$all_ports") || return 1

  # Check availability
  read -ra FORWARD_PORTS_ARRAY <<< "$validated"
  for port in "${FORWARD_PORTS_ARRAY[@]}"; do
    check_port_available "$port" || return 1
  done

  if [[ ${#FORWARD_PORTS_ARRAY[@]} -gt 0 ]]; then
    success "Port forwarding configured: ${FORWARD_PORTS_ARRAY[*]}"
  fi

  return 0
}

#######################################
# Start port forwarding sessions for all configured ports
# Arguments:
#   instance_id: EC2 instance ID to forward to
# Returns:
#   0 on success (or if no ports configured)
# Sets:
#   PORT_FORWARD_PIDS array with background process IDs
#######################################
start_port_forwarding() {
  local instance_id="$1"

  # Skip if no ports configured
  if [[ ${#FORWARD_PORTS_ARRAY[@]} -eq 0 ]]; then
    return 0
  fi

  echo "Starting port forwarding..."

  for port in "${FORWARD_PORTS_ARRAY[@]}"; do
    echo "  Forwarding localhost:$port -> EC2:$port"
    aws ssm start-session \
      --target "$instance_id" \
      --document-name AWS-StartPortForwardingSession \
      --parameters "{\"portNumber\":[\"$port\"],\"localPortNumber\":[\"$port\"]}" \
      --region "${AWS_REGION}" \
      >/dev/null 2>&1 &
    PORT_FORWARD_PIDS+=($!)
  done

  # Brief delay for sessions to establish
  sleep 1

  success "Port forwarding active: ${FORWARD_PORTS_ARRAY[*]}"
}

#######################################
# Stop all port forwarding sessions
# Kills all tracked background processes and clears PID array
# Returns:
#   0 on success (or if no processes to clean up)
#######################################
cleanup_port_forwarding() {
  if [[ ${#PORT_FORWARD_PIDS[@]} -eq 0 ]]; then
    return 0
  fi

  echo "Stopping port forwarding..."
  for pid in "${PORT_FORWARD_PIDS[@]}"; do
    # Kill child processes first (session-manager-plugin spawned by aws cli)
    pkill -P "$pid" 2>/dev/null || true
    # Then kill the parent aws process
    kill "$pid" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  PORT_FORWARD_PIDS=()
}

#######################################
# Calculate session cost based on duration and hourly rate
# Arguments:
#   start_time: Unix epoch start time
#   end_time: Unix epoch end time
#   hourly_rate: Hourly rate as decimal string
# Outputs:
#   Cost formatted as "X.XX" (2 decimal places)
#######################################
calculate_session_cost() {
  local start_time="$1"
  local end_time="$2"
  local hourly_rate="$3"

  if [[ "$hourly_rate" == "unknown" ]]; then
    echo "unknown"
    return
  fi

  local duration_seconds=$((end_time - start_time))
  local duration_hours
  duration_hours=$(awk "BEGIN {printf \"%.6f\", $duration_seconds / 3600}")

  local cost
  cost=$(awk "BEGIN {printf \"%.2f\", $duration_hours * $hourly_rate}")

  echo "$cost"
}

#######################################
# Display session summary and append to log file
# Reads from session state file, calculates duration and cost
# Outputs:
#   Session summary to stdout
#   Appends record to ~/.devbox/session-history.log
#######################################
show_session_summary() {
  # Load session state
  if ! load_session_state; then
    # No session state - nothing to summarize
    return
  fi

  local end_time
  end_time=$(date +%s)
  local end_time_human
  end_time_human=$(date -u +"%Y-%m-%d %H:%M:%S UTC")

  local duration_seconds=$((end_time - START_TIME))
  local duration_human
  duration_human=$(format_duration "$duration_seconds")

  local cost
  cost=$(calculate_session_cost "$START_TIME" "$end_time" "$HOURLY_RATE")

  # Display summary
  echo
  echo "============================================"
  echo "  SESSION SUMMARY"
  echo "============================================"
  echo "  Instance:   ${INSTANCE_NAME} (${INSTANCE_ID})"
  echo "  Type:       ${INSTANCE_TYPE}"
  echo "  Region:     ${REGION}"
  echo "  Started:    ${START_TIME_HUMAN}"
  echo "  Ended:      ${end_time_human}"
  echo "  Duration:   ${duration_human}"
  if [[ "$cost" != "unknown" ]]; then
    echo "  Cost:       \$${cost}"
  else
    echo "  Cost:       Unknown (instance type not in pricing table)"
  fi
  echo "============================================"
  echo

  # Append to log file (atomic append using >>)
  # Format: ISO date | instance_id | type | region | name | duration_seconds | cost
  mkdir -p "$DEVBOX_DIR"
  local log_entry
  log_entry="$(date -Iseconds)|${INSTANCE_ID}|${INSTANCE_TYPE}|${REGION}|${INSTANCE_NAME}|${duration_seconds}|${cost}"
  echo "$log_entry" >> "$SESSION_LOG_FILE"

  # Clean up session state file
  rm -f "$SESSION_STATE_FILE"
}

#######################################
# Generate the cost shell function script
# Creates a script that calculates running session cost
# Arguments:
#   start_time: Unix epoch start time of session
#   hourly_rate: Hourly rate as decimal string
#   instance_type: Instance type for display
# Outputs:
#   Shell script content to stdout
#######################################
generate_cost_function_script() {
  local start_time="$1"
  local hourly_rate="$2"
  local instance_type="$3"

  cat <<'EOFSCRIPT'
#!/bin/bash
# DevBox cost tracking function
# Injected by run-devbox.sh at session start

cost() {
  local start_time=START_TIME_PLACEHOLDER
  local hourly_rate="HOURLY_RATE_PLACEHOLDER"
  local instance_type="INSTANCE_TYPE_PLACEHOLDER"

  local now
  now=$(date +%s)
  local duration_seconds=$((now - start_time))
  local hours=$((duration_seconds / 3600))
  local minutes=$(((duration_seconds % 3600) / 60))

  # Format duration
  local duration_str
  if [[ $hours -gt 0 ]]; then
    duration_str="${hours}h ${minutes}m"
  elif [[ $minutes -gt 0 ]]; then
    duration_str="${minutes}m"
  else
    duration_str="<1m"
  fi

  # Calculate cost
  if [[ "$hourly_rate" == "unknown" ]]; then
    echo "Running: ${duration_str} | Cost: unknown (instance type not in pricing table)"
    return
  fi

  local duration_hours
  duration_hours=$(awk "BEGIN {printf \"%.6f\", $duration_seconds / 3600}")
  local cost
  cost=$(awk "BEGIN {printf \"%.2f\", $duration_hours * $hourly_rate}")

  echo "Instance: ${instance_type}"
  echo "Running:  ${duration_str}"
  echo "Cost:     \$${cost} @ \$${hourly_rate}/hr"
}
EOFSCRIPT
}

#######################################
# Inject the cost function into the EC2 instance
# Creates /etc/profile.d/devbox-cost.sh for all users
# Arguments:
#   instance_id: EC2 instance ID
#   start_time: Unix epoch start time
#   hourly_rate: Hourly rate as decimal string
#   instance_type: Instance type for display
# Returns:
#   0 on success, 1 on failure (non-fatal)
#######################################
inject_cost_function() {
  local instance_id="$1"
  local start_time="$2"
  local hourly_rate="$3"
  local instance_type="$4"

  # Generate the cost function script with values substituted
  local script_content
  script_content=$(generate_cost_function_script "$start_time" "$hourly_rate" "$instance_type" | \
    sed "s/START_TIME_PLACEHOLDER/${start_time}/" | \
    sed "s/HOURLY_RATE_PLACEHOLDER/${hourly_rate}/" | \
    sed "s/INSTANCE_TYPE_PLACEHOLDER/${instance_type}/")

  # Use SSM to write the script to /etc/profile.d/
  # This makes the 'cost' function available in all new shells
  local command_id
  command_id=$(aws ssm send-command \
    --instance-ids "$instance_id" \
    --document-name "AWS-RunShellScript" \
    --parameters "commands=[
      \"cat > /etc/profile.d/devbox-cost.sh << 'EOF'\n${script_content}\nEOF\",
      \"chmod +x /etc/profile.d/devbox-cost.sh\"
    ]" \
    --query "Command.CommandId" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "")

  if [[ -z "$command_id" || "$command_id" == "None" ]]; then
    # Non-fatal - cost function is a nice-to-have
    warning "Could not inject cost function (SSM command failed)"
    return 0
  fi

  # Wait for command to complete (short timeout)
  aws ssm wait command-executed \
    --command-id "$command_id" \
    --instance-id "$instance_id" \
    --region "${AWS_REGION}" 2>/dev/null || true

  return 0
}

#######################################
# Generate idle monitor script content for EC2 injection
# Outputs:
#   Complete idle-monitor.sh script content
#######################################
generate_idle_monitor_script() {
    cat "${SCRIPT_DIR}/idle-monitor.sh"
}

#######################################
# Generate profile.d script to auto-start idle monitor
# Outputs:
#   Shell script content for /etc/profile.d/
#######################################
generate_idle_monitor_profile() {
    cat <<'PROFILE'
# DevBox Idle Monitor Auto-Start
# Starts idle monitor in background when user logs in

if [[ -x /usr/local/bin/idle-monitor.sh ]]; then
    # Start in background, detached from terminal
    nohup /usr/local/bin/idle-monitor.sh >/dev/null 2>&1 &
    disown
fi
PROFILE
}

#######################################
# Inject idle monitor into EC2 instance
# Arguments:
#   instance_id: EC2 instance ID
# Outputs:
#   Status messages
#######################################
inject_idle_monitor() {
    local instance_id="$1"

    # Get timeout configs
    local idle_timeout="${IDLE_TIMEOUT_MINUTES:-30}"
    local disconnect_timeout="${DISCONNECT_TIMEOUT_MINUTES:-5}"

    # Skip if both disabled
    if [[ "$idle_timeout" == "0" && "$disconnect_timeout" == "0" ]]; then
        echo "  Auto-shutdown: disabled"
        return 0
    fi

    echo "  Injecting idle monitor..."

    # Generate and inject the monitor script
    local monitor_script
    monitor_script=$(generate_idle_monitor_script)

    # Inject monitor script to /usr/local/bin/
    local script_command="cat > /usr/local/bin/idle-monitor.sh << 'MONITOR_EOF'
${monitor_script}
MONITOR_EOF
chmod +x /usr/local/bin/idle-monitor.sh"

    # Inject profile.d script for TMOUT (shell idle) and monitor auto-start
    local tmout_seconds=$((idle_timeout * 60))
    local profile_command="cat > /etc/profile.d/devbox-idle-monitor.sh << 'PROFILE_EOF'
# DevBox Idle Monitor
# TMOUT: Shell auto-exits after this many seconds idle at prompt
# Monitor: Stops instance after disconnect
PROFILE_EOF"

    # Add TMOUT if idle timeout enabled
    if [[ "$idle_timeout" != "0" ]]; then
        profile_command="${profile_command}
echo 'export TMOUT=${tmout_seconds}' >> /etc/profile.d/devbox-idle-monitor.sh"
    fi

    # Add monitor auto-start
    profile_command="${profile_command}
cat >> /etc/profile.d/devbox-idle-monitor.sh << 'PROFILE2_EOF'

# Start disconnect monitor in background (if not already running)
if [[ -x /usr/local/bin/idle-monitor.sh ]]; then
    nohup /usr/local/bin/idle-monitor.sh >/dev/null 2>&1 &
    disown
fi
PROFILE2_EOF
chmod +x /etc/profile.d/devbox-idle-monitor.sh"

    # Config for the monitor to read DISCONNECT_TIMEOUT_MINUTES
    local config_command="cat > /usr/local/bin/config.env << 'CONFIG_EOF'
DISCONNECT_TIMEOUT_MINUTES=${disconnect_timeout}
CONFIG_EOF"

    # Start the monitor directly (profile.d doesn't work with SSM sessions)
    # Uses flock internally to prevent duplicate instances
    local start_command="nohup /usr/local/bin/idle-monitor.sh >/var/log/devbox-idle-monitor.log 2>&1 &"

    # Make SSM sessions start in bash (SSM defaults to sh)
    # Add to /etc/profile so sh execs bash on login
    local bash_command="grep -q 'exec bash' /etc/profile 2>/dev/null || echo '
# DevBox: Switch to bash for better experience and TMOUT support
if [ -n \"\$SSH_CONNECTION\" ] || [ -n \"\$SESSION_MANAGER\" ] || [ \"\$(ps -o comm= -p \$PPID 2>/dev/null)\" = \"ssm-session-wor\" ]; then
  if [ -x /bin/bash ] && [ \"\$(basename \"\$SHELL\")\" != \"bash\" ]; then
    exec /bin/bash --login
  fi
fi
' >> /etc/profile"

    # Inject TMOUT to bash.bashrc (sourced by interactive bash sessions)
    local tmout_command=""
    if [[ "$idle_timeout" != "0" ]]; then
        tmout_command="grep -q 'TMOUT=' /etc/bash.bashrc 2>/dev/null || echo 'export TMOUT=${tmout_seconds}  # DevBox: auto-exit shell after idle' >> /etc/bash.bashrc"
    fi

    # Combine commands
    local combined_command="${script_command}
${profile_command}
${config_command}
${bash_command}
${tmout_command}
${start_command}"

    # Send via SSM
    if ! aws ssm send-command \
        --instance-ids "$instance_id" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"${combined_command//\"/\\\"}\"]" \
        --output text >/dev/null 2>&1; then
        warning "Failed to inject idle monitor (non-fatal)"
        return 0  # Non-fatal - session continues
    fi

    # Wait briefly for command to complete
    sleep 2

    local msg="Idle monitor ready"
    [[ "$idle_timeout" != "0" ]] && msg="${msg} (shell exits after ${idle_timeout}m idle)"
    [[ "$disconnect_timeout" != "0" ]] && msg="${msg} (stops ${disconnect_timeout}m after disconnect)"
    success "$msg"
}

#######################################
# Print menu options vertically with numbered prefixes
# Arguments:
#   Array name (by reference) containing menu options
# Outputs:
#   Numbered menu options, one per line with 2-space indent
#######################################
print_menu() {
  local -n options_ref="$1"
  local i
  for i in "${!options_ref[@]}"; do
    printf "  %d) %s\n" "$((i + 1))" "${options_ref[$i]}"
  done
}

#######################################
# Check if AWS CLI is installed
# Exits with error if not found
#######################################
check_aws_cli() {
  if ! command -v aws >/dev/null 2>&1; then
    error_exit "AWS CLI not found. Install: brew install awscli"
  fi
  success "AWS CLI is installed"
}

#######################################
# Validate AWS credentials are configured
# Exits with error if credentials invalid
#######################################
validate_aws_credentials() {
  if ! aws sts get-caller-identity >/dev/null 2>&1; then
    error_exit "AWS credentials not configured. Run: aws configure"
  fi
  success "AWS credentials are valid"
}

#######################################
# Check if session-manager-plugin is installed
# Calls install_ssm_plugin if not found
#######################################
check_ssm_plugin() {
  if ! command -v session-manager-plugin >/dev/null 2>&1; then
    warning "session-manager-plugin not found"
    install_ssm_plugin
  fi
  success "session-manager-plugin is installed"
}

#######################################
# Install session-manager-plugin via Homebrew
# Prompts to install Homebrew if not present
# Exits with error if installation fails
#######################################
install_ssm_plugin() {
  # Check if Homebrew is installed
  if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew not found. Homebrew is required to auto-install session-manager-plugin."
    read -p "Install Homebrew now? (y/n): " -n 1 -r
    echo

    if [[ $REPLY =~ ^[Yy]$ ]]; then
      echo "Installing Homebrew..."
      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || \
        error_exit "Failed to install Homebrew. Please install manually: https://brew.sh"
    else
      error_exit "Homebrew required for auto-install. Manual install: https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html"
    fi
  fi

  # Install session-manager-plugin
  echo "Installing session-manager-plugin via Homebrew..."
  if ! brew install --cask session-manager-plugin; then
    error_exit "Failed to install session-manager-plugin. Manual install: https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html"
  fi

  success "session-manager-plugin installed successfully"
}

#######################################
# Load configuration from config.env
# Creates config.env from template if missing
# Prompts for required values interactively
#######################################
load_config() {
  # Create config.env from template if it doesn't exist
  if [[ ! -f "$CONFIG_FILE" ]]; then
    if [[ ! -f "$CONFIG_EXAMPLE" ]]; then
      error_exit "config.env.example not found. Cannot create configuration."
    fi
    echo "Creating config.env from template..."
    cp "$CONFIG_EXAMPLE" "$CONFIG_FILE"
  fi

  # Load config file with reliable pattern
  set -a
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
  set +a

  # Prompt for required values if missing
  if [[ -z "${AWS_REGION:-}" ]]; then
    warning "AWS_REGION not set in config.env"

    # Prompt for AWS region
    local region=""
    while [[ -z "$region" ]]; do
      read -rp "Enter AWS region (e.g., us-west-2): " region
      if [[ -z "$region" ]]; then
        echo "AWS_REGION cannot be empty. Please try again."
      fi
    done

    # Append to config.env and export
    echo "AWS_REGION=${region}" >> "$CONFIG_FILE"
    export AWS_REGION="$region"
  fi

  # Validate all config values before proceeding
  validate_config

  success "Configuration loaded"
}

#######################################
# Validate configuration values
# Checks required variables and validates formats
# Exits with error on invalid configuration
#######################################
validate_config() {
  # Check required variables are non-empty
  local required_vars=("AWS_REGION")
  for var in "${required_vars[@]}"; do
    if [[ -z "${!var:-}" ]]; then
      error_exit "Required config variable '$var' is not set. Edit config.env and set $var."
    fi
  done

  # Set defaults for optional tagging variables
  PURPOSE="${PURPOSE:-development}"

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

#######################################
# Build composite instance name from owner and project folder
# Format: devbox-<owner>-<project>
# Sanitized: lowercase, alphanumeric + hyphen only
# Outputs:
#   Composite name string on stdout
#######################################
build_instance_name() {
  local owner="${OWNER:-$USER}"
  local project_folder
  project_folder="$(basename "${SCRIPT_DIR}")"

  # Sanitize: lowercase, non-alphanumeric (except hyphen) -> hyphen, trim hyphens
  owner="$(echo "${owner}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//')"
  project_folder="$(echo "${project_folder}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//')"

  # Fallback for empty strings
  owner="${owner:-unknown}"
  project_folder="${project_folder:-devbox}"

  echo "devbox-${owner}-${project_folder}"
}

#######################################
# Setup IAM role for SSM access
# Creates role with EC2 trust policy and attaches SSM managed policy
# Idempotent - reuses existing role if found
#######################################
setup_iam_role() {
  local ROLE_NAME="devbox-ssm-role"
  local POLICY_ARN="arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"

  # Define trust policy for EC2 service
  local TRUST_POLICY
  read -r -d '' TRUST_POLICY <<'EOF' || true
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "ec2.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF

  # Check if role exists
  if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
    success "Reusing existing IAM role: $ROLE_NAME"
  else
    # Create role
    if ! aws iam create-role \
      --role-name "$ROLE_NAME" \
      --assume-role-policy-document "$TRUST_POLICY" \
      --description "SSM access role for ephemeral devbox instances" \
      --tags Key=Name,Value="$ROLE_NAME" Key=created-by,Value=devbox \
      >/dev/null 2>&1; then
      error_exit "Failed to create IAM role $ROLE_NAME. Check IAM permissions."
    fi
    success "Created IAM role: $ROLE_NAME"
    sleep 5  # Wait for eventual consistency
  fi

  # Check if SSM policy is attached
  local attached
  attached=$(aws iam list-attached-role-policies \
    --role-name "$ROLE_NAME" \
    --query "AttachedPolicies[?PolicyArn=='$POLICY_ARN'].PolicyArn" \
    --output text 2>/dev/null || echo "")

  if [[ -n "$attached" ]]; then
    success "SSM policy already attached to $ROLE_NAME"
  else
    # Attach SSM policy
    if ! aws iam attach-role-policy \
      --role-name "$ROLE_NAME" \
      --policy-arn "$POLICY_ARN" 2>&1; then
      error_exit "Failed to attach SSM policy to $ROLE_NAME. Check IAM permissions."
    fi
    sleep 5  # Wait for eventual consistency
    success "Attached SSM policy to $ROLE_NAME"
  fi

  # Add inline policy for self-stop (idle auto-shutdown feature)
  local SELF_STOP_POLICY
  read -r -d '' SELF_STOP_POLICY <<'EOF' || true
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "ec2:StopInstances",
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "ec2:ResourceTag/created-by": "devbox"
        }
      }
    }
  ]
}
EOF

  # Check if self-stop policy exists
  if aws iam get-role-policy --role-name "$ROLE_NAME" --policy-name "devbox-self-stop" >/dev/null 2>&1; then
    success "Self-stop policy already attached"
  else
    if ! aws iam put-role-policy \
      --role-name "$ROLE_NAME" \
      --policy-name "devbox-self-stop" \
      --policy-document "$SELF_STOP_POLICY" 2>&1; then
      warning "Failed to add self-stop policy (idle shutdown may not work)"
    else
      success "Added self-stop policy for idle shutdown"
    fi
  fi
}

#######################################
# Setup instance profile for EC2
# Creates profile and adds IAM role to it
# Idempotent - reuses existing profile
#######################################
setup_instance_profile() {
  local PROFILE_NAME="devbox-ssm-profile"
  local ROLE_NAME="devbox-ssm-role"

  # Check if instance profile exists
  if aws iam get-instance-profile --instance-profile-name "$PROFILE_NAME" >/dev/null 2>&1; then
    success "Reusing existing instance profile: $PROFILE_NAME"
  else
    # Create instance profile
    if ! aws iam create-instance-profile \
      --instance-profile-name "$PROFILE_NAME" \
      --tags Key=Name,Value="$PROFILE_NAME" Key=created-by,Value=devbox \
      >/dev/null 2>&1; then
      error_exit "Failed to create instance profile $PROFILE_NAME. Check IAM permissions."
    fi
    sleep 2  # Wait for eventual consistency
    success "Created instance profile: $PROFILE_NAME"
  fi

  # Add role to instance profile (idempotent - returns error if already added)
  local add_result
  add_result=$(aws iam add-role-to-instance-profile \
    --instance-profile-name "$PROFILE_NAME" \
    --role-name "$ROLE_NAME" 2>&1) || true

  if echo "$add_result" | grep -q "LimitExceeded"; then
    success "Role already in instance profile"
  elif echo "$add_result" | grep -qi "error"; then
    error_exit "Failed to add role to instance profile: $add_result"
  else
    sleep 5  # Wait for eventual consistency
    success "Added role $ROLE_NAME to instance profile"
  fi
}

#######################################
# Setup SSM Session Manager preferences
# Configures sessions to start in bash instead of sh
# Creates or updates SSM-SessionManagerRunShell document
# Idempotent - only updates if shellProfile not set
#######################################
setup_ssm_session_preferences() {
  local DOC_NAME="SSM-SessionManagerRunShell"

  # Check if document exists
  local doc_exists
  doc_exists=$(aws ssm describe-document --name "$DOC_NAME" --query "Document.Name" --output text 2>/dev/null || echo "")

  if [[ -z "$doc_exists" ]]; then
    # Create the document
    local doc_content
    doc_content=$(cat <<'EOF'
{
  "schemaVersion": "1.0",
  "description": "Session Manager preferences for devbox - starts bash shell",
  "sessionType": "Standard_Stream",
  "inputs": {
    "s3BucketName": "",
    "s3KeyPrefix": "",
    "s3EncryptionEnabled": true,
    "cloudWatchLogGroupName": "",
    "cloudWatchEncryptionEnabled": true,
    "cloudWatchStreamingEnabled": false,
    "kmsKeyId": "",
    "runAsEnabled": false,
    "runAsDefaultUser": "",
    "idleSessionTimeout": "",
    "maxSessionDuration": "",
    "shellProfile": {
      "windows": "",
      "linux": "exec /bin/bash"
    }
  }
}
EOF
)
    if aws ssm create-document \
      --name "$DOC_NAME" \
      --content "$doc_content" \
      --document-type "Session" \
      --document-format JSON \
      --region "${AWS_REGION}" >/dev/null 2>&1; then
      success "Created SSM session preferences (bash shell)"
    else
      warning "Could not create SSM session preferences (may require admin permissions)"
    fi
  else
    # Check if shellProfile is already set to bash
    local current_shell
    current_shell=$(aws ssm get-document --name "$DOC_NAME" --query "Content" --output text 2>/dev/null | grep -o '"linux"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 || echo "")

    if [[ "$current_shell" == *"bash"* ]]; then
      success "SSM session preferences already configured (bash shell)"
    else
      # Update the document to use bash
      local doc_content
      doc_content=$(cat <<'EOF'
{
  "schemaVersion": "1.0",
  "description": "Session Manager preferences for devbox - starts bash shell",
  "sessionType": "Standard_Stream",
  "inputs": {
    "s3BucketName": "",
    "s3KeyPrefix": "",
    "s3EncryptionEnabled": true,
    "cloudWatchLogGroupName": "",
    "cloudWatchEncryptionEnabled": true,
    "cloudWatchStreamingEnabled": false,
    "kmsKeyId": "",
    "runAsEnabled": false,
    "runAsDefaultUser": "",
    "idleSessionTimeout": "",
    "maxSessionDuration": "",
    "shellProfile": {
      "windows": "",
      "linux": "exec /bin/bash"
    }
  }
}
EOF
)
      if aws ssm update-document \
        --name "$DOC_NAME" \
        --content "$doc_content" \
        --document-version "\$LATEST" \
        --region "${AWS_REGION}" >/dev/null 2>&1; then
        # Set the new version as default
        local new_version
        new_version=$(aws ssm describe-document --name "$DOC_NAME" --query "Document.LatestVersion" --output text 2>/dev/null || echo "")
        if [[ -n "$new_version" ]]; then
          aws ssm update-document-default-version \
            --name "$DOC_NAME" \
            --document-version "$new_version" \
            --region "${AWS_REGION}" >/dev/null 2>&1 || true
        fi
        success "Updated SSM session preferences (bash shell)"
      else
        warning "Could not update SSM session preferences (sessions may start in sh)"
      fi
    fi
  fi
}

#######################################
# Setup security group with no inbound rules
# Creates security group in default VPC or configured VPC
# Validates existing SG has no inbound rules
# Idempotent - reuses existing SG if no inbound rules
#######################################
setup_security_group() {
  local SG_NAME="devbox-sg"
  local VPC_ID="${VPC_ID:-}"

  # Get VPC ID if not set in config
  if [[ -z "$VPC_ID" ]]; then
    VPC_ID=$(aws ec2 describe-vpcs \
      --filters "Name=isDefault,Values=true" \
      --query "Vpcs[0].VpcId" \
      --output text 2>/dev/null || echo "")

    if [[ -z "$VPC_ID" || "$VPC_ID" == "None" ]]; then
      error_exit "No default VPC found and VPC_ID not set in config.env. Please set VPC_ID in config.env."
    fi
  fi

  # Check if security group exists
  local SG_ID
  SG_ID=$(aws ec2 describe-security-groups \
    --filters "Name=group-name,Values=$SG_NAME" "Name=vpc-id,Values=$VPC_ID" \
    --query "SecurityGroups[0].GroupId" \
    --output text 2>/dev/null || echo "")

  if [[ -n "$SG_ID" && "$SG_ID" != "None" ]]; then
    # Check inbound rule count
    local inbound_count
    inbound_count=$(aws ec2 describe-security-groups \
      --group-ids "$SG_ID" \
      --query "SecurityGroups[0].IpPermissions | length(@)" \
      --output text 2>/dev/null || echo "0")

    if [[ "$inbound_count" -gt 0 ]]; then
      error_exit "Security group $SG_NAME has $inbound_count inbound rule(s). Manual cleanup required: delete security group or remove inbound rules."
    fi

    success "Reusing existing security group: $SG_NAME (no inbound rules)"
  else
    # Create security group
    SG_ID=$(aws ec2 create-security-group \
      --group-name "$SG_NAME" \
      --description "Security group for ephemeral devbox (no inbound rules - SSM only)" \
      --vpc-id "$VPC_ID" \
      --tag-specifications "ResourceType=security-group,Tags=[{Key=Name,Value=$SG_NAME},{Key=created-by,Value=devbox}]" \
      --query "GroupId" \
      --output text 2>&1)

    if [[ -z "$SG_ID" ]] || echo "$SG_ID" | grep -qi "error"; then
      error_exit "Failed to create security group: $SG_ID"
    fi

    success "Created security group: $SG_NAME ($SG_ID)"
  fi
}

#######################################
# Resolve subnet ID for instance launch
# Uses SUBNET_ID from config.env if set, otherwise auto-selects from default VPC
# Exports SUBNET_ID for use by launch_instance
#######################################
resolve_subnet() {
  # Use configured subnet if available
  if [[ -n "${SUBNET_ID:-}" ]]; then
    success "Using configured subnet: $SUBNET_ID"
    return 0
  fi

  # Auto-select first subnet from VPC
  local VPC_ID="${VPC_ID:-}"

  # Get VPC ID if not already set
  if [[ -z "$VPC_ID" ]]; then
    VPC_ID=$(aws ec2 describe-vpcs \
      --filters "Name=isDefault,Values=true" \
      --query "Vpcs[0].VpcId" \
      --output text 2>/dev/null || echo "")

    if [[ -z "$VPC_ID" || "$VPC_ID" == "None" ]]; then
      error_exit "No default VPC found and VPC_ID not set in config.env"
    fi
  fi

  # Get first subnet from VPC
  SUBNET_ID=$(aws ec2 describe-subnets \
    --filters "Name=vpc-id,Values=$VPC_ID" \
    --query "Subnets[0].SubnetId" \
    --output text 2>/dev/null || echo "")

  if [[ -z "$SUBNET_ID" || "$SUBNET_ID" == "None" ]]; then
    error_exit "No subnets found in VPC $VPC_ID"
  fi

  success "Auto-selected subnet: $SUBNET_ID"
  export SUBNET_ID
}

#######################################
# List existing devbox EC2 instances
# Queries AWS EC2 for instances tagged created-by=devbox
# in running or stopped state (excludes terminated)
# Outputs:
#   Tab-delimited lines: InstanceId State Name LaunchTime
#######################################
list_devbox_instances() {
  aws ec2 describe-instances \
    --filters \
      "Name=tag:created-by,Values=devbox" \
      "Name=instance-state-name,Values=running,stopped" \
    --query "Reservations[*].Instances[*].[InstanceId,State.Name,Tags[?Key=='Name']|[0].Value,LaunchTime]" \
    --output text \
    --region "${AWS_REGION}"
}

#######################################
# List all available VPCs with Name tag and CIDR
# Queries AWS EC2 for all VPCs in available state
# Outputs:
#   Tab-delimited lines: VpcId CidrBlock IsDefault Name
#######################################
list_available_vpcs() {
  aws ec2 describe-vpcs \
    --filters "Name=state,Values=available" \
    --query "Vpcs[*].[VpcId, CidrBlock, IsDefault, Tags[?Key=='Name']|[0].Value]" \
    --output text \
    --region "${AWS_REGION}"
}

#######################################
# Check if a VPC has DNS support enabled
# Arguments:
#   vpc_id: VPC ID to check
# Returns:
#   0 (true) if DNS support is enabled, 1 (false) otherwise
# Note: describe-vpcs does NOT include DNS attributes; requires
#   separate describe-vpc-attribute call per VPC
#######################################
check_vpc_dns_support() {
  local vpc_id="$1"
  local dns_support
  dns_support=$(aws ec2 describe-vpc-attribute \
    --vpc-id "$vpc_id" \
    --attribute enableDnsSupport \
    --query "EnableDnsSupport.Value" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "false")
  [[ "$dns_support" == "True" || "$dns_support" == "true" ]]
}

#######################################
# Check if a VPC has all three required SSM interface endpoints
# Arguments:
#   vpc_id: VPC ID to check
# Returns:
#   0 (true) if VPC has ssm, ssmmessages, and ec2messages endpoints, 1 otherwise
# Note: Uses JMESPath contains() as a workaround for service-name filter bug
#   in some AWS accounts (github.com/aws/aws-cli/issues/8391)
#######################################
check_vpc_ssm_endpoints() {
  local vpc_id="$1"
  local endpoint_count
  endpoint_count=$(aws ec2 describe-vpc-endpoints \
    --filters "Name=vpc-id,Values=$vpc_id" "Name=vpc-endpoint-state,Values=available" \
    --query "VpcEndpoints[?contains(ServiceName, '.ssm') || contains(ServiceName, 'ssmmessages') || contains(ServiceName, 'ec2messages')] | length(@)" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "0")
  [[ "$endpoint_count" -ge 3 ]]
}

#######################################
# Check if a VPC has an available NAT gateway
# Arguments:
#   vpc_id: VPC ID to check
# Returns:
#   0 (true) if VPC has at least one available NAT gateway, 1 otherwise
#######################################
check_vpc_nat_gateway() {
  local vpc_id="$1"
  local nat_count
  nat_count=$(aws ec2 describe-nat-gateways \
    --filter "Name=vpc-id,Values=$vpc_id" "Name=state,Values=available" \
    --query "NatGateways | length(@)" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "0")
  [[ "$nat_count" -gt 0 ]]
}

#######################################
# Check if a VPC has an internet gateway attached
# Arguments:
#   vpc_id: VPC ID to check
# Returns:
#   0 (true) if VPC has an attached internet gateway, 1 otherwise
#######################################
check_vpc_internet_gateway() {
  local vpc_id="$1"
  local igw_count
  igw_count=$(aws ec2 describe-internet-gateways \
    --filters "Name=attachment.vpc-id,Values=$vpc_id" "Name=attachment.state,Values=available" \
    --query "InternetGateways | length(@)" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "0")
  [[ "$igw_count" -gt 0 ]]
}

#######################################
# Determine SSM connectivity path for a VPC
# Checks endpoints first, then NAT gateway, then internet gateway
# Uses short-circuit OR logic to minimize API calls
# Arguments:
#   vpc_id: VPC ID to check
# Outputs:
#   "endpoints" | "NAT" | "IGW" | "" (empty = no connectivity path)
# Returns:
#   0 if any connectivity path found, 1 if none
#######################################
check_vpc_ssm_connectivity() {
  local vpc_id="$1"
  if check_vpc_ssm_endpoints "$vpc_id"; then
    echo "endpoints"
  elif check_vpc_nat_gateway "$vpc_id"; then
    echo "NAT"
  elif check_vpc_internet_gateway "$vpc_id"; then
    echo "IGW"
  fi
  # Returns empty string (and exit code 1) if no connectivity path found
}

#######################################
# Display interactive menu of SSM-compatible VPCs
# Filters VPCs by DNS support and SSM connectivity
# Auto-selects if only one compatible VPC; shows numbered select menu if multiple
# Sets global VPC_ID on selection
# Returns:
#   exits with error if no compatible VPCs found
#######################################
show_vpc_menu() {
  local -a vpc_ids=()
  local -a vpc_labels=()

  echo "Scanning VPCs for SSM compatibility..."

  while IFS=$'\t' read -r vid cidr is_default name; do
    [[ -z "$vid" ]] && continue
    [[ "$name" == "None" || -z "$name" ]] && name="(unnamed)"
    [[ "$is_default" == "True" ]] && name="$name [default]"

    # DNS support check (required for SSM)
    if ! check_vpc_dns_support "$vid"; then
      continue
    fi

    # SSM connectivity check - returns connectivity type or empty
    local conn_type
    conn_type=$(check_vpc_ssm_connectivity "$vid")
    if [[ -z "$conn_type" ]]; then
      continue
    fi

    local label="${name} (${vid}) ${cidr} [SSM via ${conn_type}]"
    vpc_ids+=("$vid")
    vpc_labels+=("$label")
  done < <(list_available_vpcs)

  # Handle empty list
  if [[ ${#vpc_ids[@]} -eq 0 ]]; then
    error_exit "No VPCs found with DNS support and SSM connectivity. Configure VPC endpoints or NAT gateway, or set VPC_ID manually in config.env."
  fi

  # Auto-select if only one option
  if [[ ${#vpc_ids[@]} -eq 1 ]]; then
    success "Auto-selected only available VPC: ${vpc_labels[0]}"
    VPC_ID="${vpc_ids[0]}"
    export VPC_ID
    return 0
  fi

  # Multiple VPCs - show selection menu
  echo
  echo "Select a VPC for the devbox instance:"
  echo

  while true; do
    echo ""
    print_menu vpc_labels
    echo ""
    read -rp "Select VPC [1-${#vpc_labels[@]}]: " REPLY

    if ! [[ "$REPLY" =~ ^[0-9]+$ ]]; then
      echo "Invalid selection. Enter 1-${#vpc_labels[@]}"
      continue
    fi

    local idx=$((REPLY - 1))
    if [[ $idx -ge 0 && $idx -lt ${#vpc_ids[@]} ]]; then
      VPC_ID="${vpc_ids[$idx]}"
      export VPC_ID
      success "Selected VPC: ${vpc_labels[$idx]}"
      return 0
    fi

    echo "Invalid selection. Enter 1-${#vpc_labels[@]}"
  done
}

#######################################
# Select VPC if not already configured
# No-op if VPC_ID is already set in config.env
# Calls show_vpc_menu for interactive selection otherwise
#######################################
select_vpc_if_needed() {
  # If VPC_ID is already configured, use it directly
  if [[ -n "${VPC_ID:-}" ]]; then
    success "Using configured VPC: $VPC_ID"
    return 0
  fi

  # No VPC configured - show selection menu
  show_vpc_menu
}

#######################################
# Display interactive menu of existing devbox instances
# Lets user choose: connect to existing, launch new, or quit
# Sets globals on successful instance selection:
#   SELECTED_INSTANCE_ID, SELECTED_INSTANCE_STATE, SELECTED_INSTANCE_LABEL
# Returns:
#   0 if user selected an existing instance
#   1 if no instances exist or user chose "Launch new instance"
#   exits 0 if user chose "Quit"
#######################################
show_instance_menu() {
  local -a instance_ids=()
  local -a instance_labels=()
  local -a instance_states=()

  # Build arrays from list_devbox_instances output
  local raw_output
  raw_output=$(list_devbox_instances)

  # Debug: show what we got (remove this after fixing)
  if [[ -z "$raw_output" ]]; then
    echo "DEBUG: list_devbox_instances returned empty" >&2
    echo "DEBUG: AWS_REGION=$AWS_REGION" >&2
  fi

  while IFS=$'\t' read -r iid state name launched_at; do
    [[ -z "$iid" ]] && continue
    # Handle missing Name tag (JMESPath returns "None")
    [[ "$name" == "None" || -z "$name" ]] && name="(unnamed)"
    local label="${name} (${iid}) [${state}] launched ${launched_at%T*}"
    instance_ids+=("$iid")
    instance_labels+=("$label")
    instance_states+=("$state")
  done <<< "$raw_output"

  # If no instances, show simplified menu
  if [[ ${#instance_ids[@]} -eq 0 ]]; then
    echo ""
    echo "No devbox instances found."
    echo ""

    local -a options=("Launch new instance" "Quit")
    while true; do
      echo ""
      print_menu options
      echo ""
      read -rp "Select action [1-${#options[@]}]: " REPLY

      # Validate input is numeric
      if ! [[ "$REPLY" =~ ^[0-9]+$ ]]; then
        echo "Invalid selection. Enter 1-${#options[@]}"
        continue
      fi

      case "$REPLY" in
        1)
          # Show cost estimate before confirming launch
          echo
          local instance_type="${INSTANCE_TYPE:-t3.medium}"
          echo "Instance type: $instance_type"
          show_cost_estimate "$instance_type"
          echo
          read -rp "Proceed with launch? (y/n): " confirm
          if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
            echo "Launch cancelled."
            show_instance_menu
            return $?
          fi
          return 1
          ;;
        2) return 2 ;;  # Quit
        *) echo "Invalid selection. Enter 1-${#options[@]}" ;;
      esac
    done
  fi

  echo "Found ${#instance_ids[@]} existing devbox instance(s):"
  echo

  # Build menu options
  local -a options=()
  for label in "${instance_labels[@]}"; do
    options+=("Connect: $label")
  done
  options+=("Terminate instance...")
  options+=("Launch new instance")
  options+=("Quit")

  # Display menu
  local num_instances=${#instance_ids[@]}
  local terminate_opt=$((num_instances + 1))
  local launch_opt=$((num_instances + 2))
  local quit_opt=$((num_instances + 3))

  while true; do
    echo ""
    print_menu options
    echo ""
    read -rp "Select action [1-${#options[@]}]: " REPLY

    # Validate REPLY is a number
    if ! [[ "$REPLY" =~ ^[0-9]+$ ]]; then
      echo "Invalid selection. Enter 1-${#options[@]}"
      continue
    fi

    if [[ "$REPLY" -ge 1 && "$REPLY" -le "$num_instances" ]]; then
      # User selected an instance to connect
      local idx=$((REPLY - 1))
      SELECTED_INSTANCE_ID="${instance_ids[$idx]}"
      SELECTED_INSTANCE_STATE="${instance_states[$idx]}"
      SELECTED_INSTANCE_LABEL="${instance_labels[$idx]}"
      return 0

    elif [[ "$REPLY" -eq "$terminate_opt" ]]; then
      # Terminate instance - show sub-menu
      echo
      echo "Select instance to terminate:"
      local -a term_options=("${instance_labels[@]}" "Cancel")

      while true; do
        echo ""
        print_menu term_options
        echo ""
        read -rp "Terminate which instance? [1-${#term_options[@]}]: " REPLY

        if ! [[ "$REPLY" =~ ^[0-9]+$ ]]; then
          echo "Invalid selection. Enter 1-${#term_options[@]}"
          continue
        fi

        local term_idx=$((REPLY - 1))
        if [[ $term_idx -ge 0 && $term_idx -lt $num_instances ]]; then
          if terminate_instance "${instance_ids[$term_idx]}" "${instance_labels[$term_idx]}"; then
            # Instance terminated, refresh menu
            echo
            echo "Refreshing instance list..."
            show_instance_menu
            return $?
          fi
        elif [[ "$REPLY" -eq "${#term_options[@]}" ]]; then
          # Cancel selected
          break
        else
          echo "Invalid selection. Enter 1-${#term_options[@]}"
          continue
        fi
      done
      # Return to main menu
      show_instance_menu
      return $?

    elif [[ "$REPLY" -eq "$launch_opt" ]]; then
      # Show cost estimate before confirming launch
      echo
      local instance_type="${INSTANCE_TYPE:-t3.medium}"
      echo "Instance type: $instance_type"
      show_cost_estimate "$instance_type"
      echo
      read -rp "Proceed with launch? (y/n): " confirm
      if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        echo "Launch cancelled."
        show_instance_menu
        return $?
      fi
      return 1  # Signal to proceed with launch

    elif [[ "$REPLY" -eq "$quit_opt" ]]; then
      # Quit - return 2 to signal exit without launch
      return 2

    else
      echo "Invalid selection. Enter 1-${#options[@]}"
    fi
  done
}

#######################################
# Terminate an instance with typed confirmation
# Arguments:
#   instance_id: EC2 instance ID to terminate
#   instance_label: Human-readable label for display
# Returns:
#   0 on successful termination
#   1 if user cancelled
#######################################
terminate_instance() {
  local instance_id="$1"
  local instance_label="$2"

  echo
  warning "PERMANENT: Terminate will DELETE $instance_label ($instance_id)"
  warning "All data on the instance will be lost. This cannot be undone."
  echo

  local confirm=""
  read -rp "Type instance ID to confirm termination: " confirm

  if [[ "$confirm" != "$instance_id" ]]; then
    echo "Termination cancelled."
    return 1
  fi

  echo "Terminating instance $instance_id..."
  aws ec2 terminate-instances \
    --instance-ids "$instance_id" \
    --region "${AWS_REGION}" \
    >/dev/null 2>&1

  success "Instance $instance_id terminated"
  return 0
}

#######################################
# Get security group ID for instance launch
# Retrieves SG_ID from existing devbox-sg security group
# Exports SG_ID for use by launch_instance
#######################################
get_security_group_id() {
  local SG_NAME="devbox-sg"
  local VPC_ID="${VPC_ID:-}"

  # Get VPC ID if not set
  if [[ -z "$VPC_ID" ]]; then
    VPC_ID=$(aws ec2 describe-vpcs \
      --filters "Name=isDefault,Values=true" \
      --query "Vpcs[0].VpcId" \
      --output text 2>/dev/null || echo "")

    if [[ -z "$VPC_ID" || "$VPC_ID" == "None" ]]; then
      error_exit "No default VPC found and VPC_ID not set in config.env"
    fi
  fi

  # Get security group ID
  SG_ID=$(aws ec2 describe-security-groups \
    --filters "Name=group-name,Values=$SG_NAME" "Name=vpc-id,Values=$VPC_ID" \
    --query "SecurityGroups[0].GroupId" \
    --output text 2>/dev/null || echo "")

  if [[ -z "$SG_ID" || "$SG_ID" == "None" ]]; then
    error_exit "Security group $SG_NAME not found. Run setup_iam_and_security first."
  fi

  success "Using security group: $SG_ID"
  export SG_ID
}

#######################################
# Launch EC2 instance with SSM configuration
# Uses Ubuntu 24.04 AMI via SSM parameter lookup
# Configurable instance type and disk size from config.env
# Tags instance with Name, Owner, created-at
# No public IP by default (SSM access only)
# Outputs instance ID
#######################################
launch_instance() {
  local instance_name="${INSTANCE_NAME:-$(build_instance_name)}"
  local instance_type="${INSTANCE_TYPE:-t3.medium}"
  local disk_gb="${DISK_GB:-50}"
  local owner="${OWNER:-$USER}"
  local created_at
  created_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  echo "Launching EC2 instance..."

  # Resolve subnet and security group
  resolve_subnet
  get_security_group_id

  # Ubuntu 24.04 LTS AMI via SSM parameter lookup
  local ami_id="resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"

  # Launch instance with full configuration
  local instance_id
  instance_id=$(aws ec2 run-instances \
    --image-id "$ami_id" \
    --instance-type "$instance_type" \
    --subnet-id "$SUBNET_ID" \
    --security-group-ids "$SG_ID" \
    --iam-instance-profile Name=devbox-ssm-profile \
    --block-device-mappings "DeviceName=/dev/sda1,Ebs={VolumeSize=${disk_gb},VolumeType=gp3,DeleteOnTermination=true}" \
    --user-data file://"${SCRIPT_DIR}/bootstrap.sh" \
    --tag-specifications \
      "ResourceType=instance,Tags=[{Key=Name,Value=${instance_name}},{Key=Owner,Value=${owner}},{Key=Purpose,Value=${PURPOSE:-development}},{Key=created-at,Value=${created_at}},{Key=created-by,Value=devbox}]" \
      "ResourceType=volume,Tags=[{Key=Name,Value=${instance_name}-root},{Key=Owner,Value=${owner}},{Key=created-by,Value=devbox}]" \
    --no-associate-public-ip-address \
    --query "Instances[0].InstanceId" \
    --output text)

  if [[ -z "$instance_id" || "$instance_id" == "None" ]]; then
    error_exit "Failed to launch instance"
  fi

  success "Instance launched: $instance_id"

  # Wait for instance to reach running state
  echo "Waiting for instance to reach running state..."
  aws ec2 wait instance-running --instance-ids "$instance_id"

  success "Instance is running"

  # Initialize session state for cost tracking
  init_session_state "$instance_id" "$instance_type" "$instance_name"

  # Export for use by caller
  INSTANCE_ID="$instance_id"
}

#######################################
# Wait for SSM agent to register with exponential backoff
# Arguments:
#   Instance ID to wait for
# Outputs:
#   Status messages and elapsed time
# Returns:
#   0 on success, exits with error on timeout
#######################################
wait_for_ssm_agent() {
  local instance_id="$1"
  local max_wait=120
  local delay=1
  local elapsed=0
  local start_time
  start_time=$(date +%s)

  echo "Waiting for SSM agent to register..."

  while [[ $elapsed -lt $max_wait ]]; do
    # Check if SSM agent is online
    local ping_status
    ping_status=$(aws ssm describe-instance-information \
      --filters "Key=InstanceIds,Values=$instance_id" \
      --query "InstanceInformationList[0].PingStatus" \
      --output text 2>/dev/null || echo "")

    if [[ "$ping_status" == "Online" ]]; then
      elapsed=$(($(date +%s) - start_time))
      success "SSM agent ready (${elapsed}s)"
      return 0
    fi

    # Exponential backoff with cap at 16s
    sleep "$delay"
    elapsed=$(($(date +%s) - start_time))
    delay=$((delay * 2))
    if [[ $delay -gt 16 ]]; then
      delay=16
    fi
  done

  # Timeout - provide actionable error message
  error_exit "SSM agent failed to register after ${max_wait}s. Check VPC endpoints for SSM or ensure NAT gateway is configured."
}

#######################################
# Wait for bootstrap completion marker via SSM Run Command
# Arguments:
#   Instance ID to poll
# Outputs:
#   Progress messages with elapsed time
# Returns:
#   0 when bootstrap marker exists, exits with error on timeout
#######################################
wait_for_bootstrap() {
  local instance_id="$1"
  local marker="/var/lib/devbox/bootstrap-complete"
  local max_wait=600
  local poll_interval=15
  local start_time
  start_time=$(date +%s)

  echo "Waiting for bootstrap to complete..."

  while true; do
    local elapsed=$(( $(date +%s) - start_time ))
    if [[ $elapsed -gt $max_wait ]]; then
      error_exit "Bootstrap did not complete after ${max_wait}s. Check /var/log/cloud-init-output.log on the instance."
    fi

    # Send SSM command to check marker file
    local command_id
    command_id=$(aws ssm send-command \
      --instance-ids "$instance_id" \
      --document-name "AWS-RunShellScript" \
      --parameters "commands=[\"test -f ${marker} && echo exists || echo missing\"]" \
      --query "Command.CommandId" \
      --output text \
      --region "${AWS_REGION}" 2>/dev/null || echo "")

    # If send-command failed (agent not ready), wait and retry
    if [[ -z "$command_id" || "$command_id" == "None" ]]; then
      echo "  Bootstrap in progress... (${elapsed}s)"
      sleep "$poll_interval"
      continue
    fi

    # Wait for command to complete (built-in waiter, polls every 5s)
    aws ssm wait command-executed \
      --command-id "$command_id" \
      --instance-id "$instance_id" \
      --region "${AWS_REGION}" 2>/dev/null || true

    # Get command output
    local output
    output=$(aws ssm get-command-invocation \
      --command-id "$command_id" \
      --instance-id "$instance_id" \
      --query "StandardOutputContent" \
      --output text \
      --region "${AWS_REGION}" 2>/dev/null || echo "")

    if [[ "$output" == *"exists"* ]]; then
      success "Bootstrap complete (${elapsed}s)"
      return 0
    fi

    echo "  Bootstrap in progress... (${elapsed}s)"
    sleep "$poll_interval"
  done
}

#######################################
# Cleanup and stop instance
# Arguments:
#   Instance ID to stop
# Outputs:
#   Status messages
#######################################
cleanup_and_stop_instance() {
  local instance_id="$1"

  # Stop port forwarding first
  cleanup_port_forwarding

  # Show session summary before stopping
  show_session_summary

  # Check current instance state
  local state
  state=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].State.Name" \
    --output text 2>/dev/null || echo "")

  # Only stop if running
  if [[ "$state" == "running" ]]; then
    echo
    echo "Stopping instance $instance_id..."
    aws ec2 stop-instances --instance-ids "$instance_id" >/dev/null 2>&1
    success "Instance stopped"
  fi
}

#######################################
# Setup lifecycle traps for cleanup
# Arguments:
#   Instance ID to cleanup on exit
#######################################
setup_lifecycle_traps() {
  local instance_id="$1"
  trap "cleanup_and_stop_instance '$instance_id'" EXIT
}

#######################################
# Start interactive SSM session
# Arguments:
#   Instance ID to connect to
# Outputs:
#   Usage instructions and session connection
#######################################
start_ssm_session() {
  local instance_id="$1"

  echo
  echo "Starting SSM session to $instance_id..."
  echo "Type 'exit' or press Ctrl+D to disconnect and stop the instance."
  echo
  aws ssm start-session --target "$instance_id"
}

#######################################
# Resume a stopped instance
# Arguments:
#   Instance ID to resume
# Outputs:
#   Status messages and session connection
#######################################
resume_instance() {
  local instance_id="$1"

  # Check current instance state
  local state
  state=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].State.Name" \
    --output text 2>/dev/null || echo "")

  # Handle different states
  if [[ -z "$state" || "$state" == "None" ]]; then
    error_exit "Instance $instance_id not found"
  elif [[ "$state" == "terminated" ]]; then
    error_exit "Instance $instance_id is terminated and cannot be resumed"
  elif [[ "$state" == "stopped" ]]; then
    echo "Starting stopped instance..."
    aws ec2 start-instances --instance-ids "$instance_id" >/dev/null 2>&1
    aws ec2 wait instance-running --instance-ids "$instance_id"
    success "Instance started"
  elif [[ "$state" == "running" ]]; then
    success "Instance already running"
  else
    error_exit "Instance $instance_id is in unexpected state: $state"
  fi

  # Connect via SSM
  wait_for_ssm_agent "$instance_id"
  # Get instance details for session tracking
  local instance_type
  instance_type=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].InstanceType" \
    --output text 2>/dev/null || echo "unknown")
  local instance_name
  instance_name=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].Tags[?Key=='Name']|[0].Value" \
    --output text 2>/dev/null || echo "unknown")
  init_session_state "$instance_id" "$instance_type" "$instance_name"
  # Inject cost function for in-session cost tracking
  local hourly_rate
  hourly_rate=$(get_instance_price "$instance_type")
  inject_cost_function "$instance_id" "$(date +%s)" "$hourly_rate" "$instance_type"
  inject_idle_monitor "$instance_id"
  start_port_forwarding "$instance_id"
  setup_lifecycle_traps "$instance_id"
  start_ssm_session "$instance_id"
}

#######################################
# Setup IAM and security resources
# Orchestrates IAM role, instance profile, and security group setup
#######################################
setup_iam_and_security() {
  echo "Setting up IAM & Security..."
  echo

  setup_iam_role
  setup_instance_profile
  setup_security_group
  setup_ssm_session_preferences

  echo
  success "IAM & Security: Ready (role, profile, SG, SSM preferences configured)"
}

#######################################
# Validate all prerequisites in order
# Checks AWS CLI, credentials, and SSM plugin
# Exits on first failure (fail-fast)
#######################################
validate_prerequisites() {
  echo "Validating prerequisites..."
  echo

  check_aws_cli
  validate_aws_credentials
  check_ssm_plugin
  load_config
}

#######################################
# Main script execution
#######################################
main() {
  # Parse --ports flag first
  local cli_ports=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ports)
        cli_ports="$2"
        shift 2
        ;;
      *)
        break
        ;;
    esac
  done

  local mode="${1:-auto}"
  local instance_id="${2:-}"

  # Handle explicit resume mode (unchanged)
  if [[ "$mode" == "resume" ]]; then
    if [[ -z "$instance_id" ]]; then
      error_exit "Usage: $0 resume <instance-id>"
    fi
    validate_prerequisites
    echo
    resume_instance "$instance_id"
    return 0
  fi

  # Prerequisite checks first (loads config including AWS_REGION)
  validate_prerequisites

  echo ""
  success "All prerequisites validated"

  # Configure port forwarding (after config is loaded)
  configure_port_forwarding "$cli_ports"

  # VPC selection - no-op if VPC_ID already configured
  echo
  select_vpc_if_needed

  # Auto-detect: check for existing instances
  local menu_result
  # Note: capture exit code on same line to prevent set -e from triggering on non-zero return
  show_instance_menu && menu_result=0 || menu_result=$?

  case "$menu_result" in
    0)
      # User selected an existing instance
      echo
      echo "Selected: $SELECTED_INSTANCE_LABEL"
      echo

      if [[ "$SELECTED_INSTANCE_STATE" == "running" ]]; then
        # Connect to running instance
        wait_for_ssm_agent "$SELECTED_INSTANCE_ID"
        # Inject cost function for in-session cost tracking
        local instance_type
        instance_type=$(aws ec2 describe-instances \
          --instance-ids "$SELECTED_INSTANCE_ID" \
          --query "Reservations[0].Instances[0].InstanceType" \
          --output text 2>/dev/null || echo "unknown")
        local hourly_rate
        hourly_rate=$(get_instance_price "$instance_type")
        inject_cost_function "$SELECTED_INSTANCE_ID" "$(date +%s)" "$hourly_rate" "$instance_type"
        inject_idle_monitor "$SELECTED_INSTANCE_ID"
        start_port_forwarding "$SELECTED_INSTANCE_ID"
        setup_lifecycle_traps "$SELECTED_INSTANCE_ID"
        start_ssm_session "$SELECTED_INSTANCE_ID"
      else
        # Resume stopped instance (uses existing resume_instance function)
        resume_instance "$SELECTED_INSTANCE_ID"
      fi
      return 0
      ;;
    1)
      # User chose "Launch new instance" - continue to launch flow
      ;;
    2)
      # User chose "Quit"
      echo "Exiting."
      return 0
      ;;
  esac

  # Launch new instance flow
  echo
  setup_iam_and_security

  echo
  echo "Launching instance..."
  launch_instance
  local instance_id="$INSTANCE_ID"

  echo
  success "Devbox launched: $instance_id"

  # Wait for SSM agent first (required for bootstrap check)
  wait_for_ssm_agent "$instance_id"

  # Wait for bootstrap to complete (Claude Code installed)
  wait_for_bootstrap "$instance_id"

  # Inject cost function for in-session cost tracking
  local hourly_rate
  hourly_rate=$(get_instance_price "${INSTANCE_TYPE:-t3.medium}")
  inject_cost_function "$instance_id" "$(date +%s)" "$hourly_rate" "${INSTANCE_TYPE:-t3.medium}"
  inject_idle_monitor "$instance_id"

  echo
  success "Devbox ready: $instance_id"

  start_port_forwarding "$instance_id"
  setup_lifecycle_traps "$instance_id"
  start_ssm_session "$instance_id"
}

# Run main function
main "$@"
