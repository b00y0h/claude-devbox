#!/usr/bin/env bash
# DevBox Idle Auto-Shutdown Monitor
# Runs in background, stops instance after configured idle period
set -euo pipefail

# Ensure PATH includes common locations (needed when running as root via nohup)
export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"

# Configuration
readonly CONFIG_FILE="/usr/local/bin/config.env"  # Copied during bootstrap
readonly LOCKFILE="/tmp/devbox-idle-monitor-${USER:-ubuntu}.lock"
readonly CHECK_INTERVAL=60  # seconds
readonly WARNING_BEFORE_SHUTDOWN=300  # 5 minutes warning

# Helper: Get disconnect timeout in seconds
# This is how long to wait after all users disconnect before stopping the instance
get_disconnect_timeout_seconds() {
    local default_minutes=5
    local timeout_minutes=$default_minutes

    if [[ -f "$CONFIG_FILE" ]]; then
        # shellcheck disable=SC1090
        source "$CONFIG_FILE"
        timeout_minutes=${DISCONNECT_TIMEOUT_MINUTES:-$default_minutes}
    fi

    # Return 0 if disabled
    if [[ "$timeout_minutes" -eq 0 ]]; then
        echo 0
        return
    fi

    echo $((timeout_minutes * 60))
}

# Helper: Check if CPU is busy
is_cpu_busy() {
    local load_1min
    load_1min=$(awk '{print $1}' /proc/loadavg)

    local cpu_count
    cpu_count=$(nproc)

    # Threshold: 25% of CPU capacity
    # Using awk for decimal arithmetic (bc-free per Phase 11 decision)
    local threshold
    threshold=$(awk -v cpu="$cpu_count" 'BEGIN { printf "%.2f", cpu * 0.25 }')

    # Compare using awk (avoid 'load' - reserved in gawk)
    local is_busy
    is_busy=$(awk -v ld="$load_1min" -v thresh="$threshold" 'BEGIN { print (ld > thresh) ? 1 : 0 }')

    [[ "$is_busy" -eq 1 ]]
}

# Helper: Check if any user sessions are connected
# Returns 0 (true) if users connected, 1 (false) if no users
# For SSM: checks for interactive shell processes owned by ssm-user
# For traditional: checks w command output
has_active_sessions() {
    # Method 1: Check for ssm-user processes (SSM sessions)
    # When user connects via SSM, shell processes run as ssm-user
    # When user disconnects, these processes exit
    if pgrep -u ssm-user >/dev/null 2>&1; then
        return 0  # ssm-user has processes = user connected
    fi

    # Method 2: Check w command for traditional logins
    if w -h 2>/dev/null | grep -q .; then
        return 0  # Users connected
    fi

    return 1  # No users connected
}

# Helper: Send warning to all users
send_warning() {
    local time_remaining=$1
    # Use wall to broadcast to all logged-in users
    wall "WARNING: DevBox will auto-shutdown in ${time_remaining} due to idle timeout. Any terminal activity will reset the timer."
}

# Helper: Get instance ID using IMDSv2
get_instance_id() {
    # Get IMDSv2 token (required for secure metadata access)
    local token
    token=$(curl -X PUT "http://169.254.169.254/latest/api/token" \
        -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" \
        -s --max-time 5 2>/dev/null) || return 1

    if [[ -z "$token" ]]; then
        return 1
    fi

    # Get instance ID using token
    curl -H "X-aws-ec2-metadata-token: $token" \
        -s --max-time 5 \
        "http://169.254.169.254/latest/meta-data/instance-id" 2>/dev/null
}

# Helper: Auto-stop instance
auto_stop_instance() {
    local instance_id
    instance_id=$(get_instance_id) || {
        echo "Error: Cannot determine instance ID, aborting auto-stop" >&2
        return 1
    }

    # Final warning
    wall "DevBox shutting down NOW due to idle timeout. Instance: $instance_id"

    echo "Auto-stopping instance $instance_id due to idle timeout..."
    aws ec2 stop-instances --instance-ids "$instance_id" 2>&1 || {
        echo "Error: Failed to stop instance $instance_id" >&2
        return 1
    }
}

# Main monitoring loop
monitor_idle_and_shutdown() {
    local timeout_seconds
    timeout_seconds=$(get_disconnect_timeout_seconds)

    if [[ "$timeout_seconds" -eq 0 ]]; then
        echo "Disconnect auto-stop disabled (DISCONNECT_TIMEOUT_MINUTES=0)"
        exit 0
    fi

    local warning_threshold=$((timeout_seconds - WARNING_BEFORE_SHUTDOWN))
    local disconnect_time=0
    local warning_sent=false

    echo "DevBox disconnect monitor started (stops after $((timeout_seconds / 60)) min with no users)"

    while true; do
        # Skip shutdown if CPU is busy (background work running)
        if is_cpu_busy; then
            disconnect_time=0
            warning_sent=false
            echo "$(date): CPU busy, reset timer" >> /var/log/devbox-idle-monitor.log
            sleep "$CHECK_INTERVAL"
            continue
        fi

        # Check if any users are connected
        if has_active_sessions; then
            # Users connected - reset timer
            if [[ $disconnect_time -ne 0 ]]; then
                echo "$(date): User reconnected, reset timer" >> /var/log/devbox-idle-monitor.log
            fi
            disconnect_time=0
            warning_sent=false
        else
            # No users connected - start/continue countdown
            if [[ $disconnect_time -eq 0 ]]; then
                # Start tracking disconnect time
                disconnect_time=$(date +%s)
                echo "$(date): No users detected, starting countdown" >> /var/log/devbox-idle-monitor.log
            fi

            local current_time
            current_time=$(date +%s)
            local total_disconnected=$((current_time - disconnect_time))

            # Send warning before shutdown
            local effective_warning_threshold
            if [[ $timeout_seconds -lt $WARNING_BEFORE_SHUTDOWN ]]; then
                effective_warning_threshold=$((timeout_seconds / 2))
            else
                effective_warning_threshold=$warning_threshold
            fi

            if [[ $total_disconnected -gt $effective_warning_threshold ]] && [[ "$warning_sent" == "false" ]]; then
                local secs_remaining=$((timeout_seconds - total_disconnected))
                if [[ $secs_remaining -gt 60 ]]; then
                    send_warning "$((secs_remaining / 60)) minutes" || true
                else
                    send_warning "$secs_remaining seconds" || true
                fi
                warning_sent=true
                echo "$(date): Warning sent, ${secs_remaining}s remaining" >> /var/log/devbox-idle-monitor.log
            fi

            # Shutdown if timeout exceeded
            if [[ $total_disconnected -gt $timeout_seconds ]]; then
                echo "$(date): Timeout exceeded, stopping instance" >> /var/log/devbox-idle-monitor.log
                auto_stop_instance
                exit 0
            fi
        fi

        sleep "$CHECK_INTERVAL"
    done
}

# Only run main loop if script is executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    # Singleton enforcement with flock
    exec 200>"$LOCKFILE"
    if ! flock -n 200; then
        echo "Idle monitor already running" >&2
        exit 0  # Silent exit, not an error
    fi

    # Main monitoring loop
    monitor_idle_and_shutdown
fi
