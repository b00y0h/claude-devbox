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

# Helper: Get configured timeout in seconds
get_idle_timeout_seconds() {
    local default_minutes=30
    local timeout_minutes=$default_minutes

    if [[ -f "$CONFIG_FILE" ]]; then
        # shellcheck disable=SC1090
        source "$CONFIG_FILE"
        timeout_minutes=${IDLE_TIMEOUT_MINUTES:-$default_minutes}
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

# Helper: Get minimum idle seconds from all sessions
# Works with both traditional logins (w command) and SSM sessions (PTY access time)
get_min_idle_seconds() {
    local min_idle=999999
    local now
    now=$(date +%s)

    # Method 1: Check PTY device access times (works for SSM)
    # When user types, the PTY device is accessed
    for pty in /dev/pts/*; do
        [[ -e "$pty" ]] || continue
        [[ "$pty" == "/dev/pts/ptmx" ]] && continue  # Skip master device

        # Get last access time of PTY
        local atime
        atime=$(stat -c %X "$pty" 2>/dev/null) || continue
        local idle_secs=$((now - atime))

        if [[ $idle_secs -lt $min_idle ]]; then
            min_idle=$idle_secs
        fi
    done

    # Method 2: Fall back to w command for traditional logins
    if [[ $min_idle -eq 999999 ]]; then
        while IFS= read -r line; do
            [[ -z "$line" ]] && continue
            # Extract IDLE column (field 4)
            local idle=$(echo "$line" | awk '{print $4}')
            local idle_seconds=0

            # Parse idle time format
            if [[ "$idle" =~ ^[0-9]+\.[0-9]+s$ ]]; then
                idle_seconds=0
            elif [[ "$idle" =~ ^[0-9]+:[0-9]+$ ]]; then
                local mins=${idle%:*}
                local secs=${idle#*:}
                idle_seconds=$((mins * 60 + secs))
            elif [[ "$idle" =~ ^[0-9]+:[0-9]+m$ ]]; then
                local hrs=${idle%:*}
                local mins=${idle#*:}
                mins=${mins%m}
                idle_seconds=$((hrs * 3600 + mins * 60))
            elif [[ "$idle" == "-" ]]; then
                idle_seconds=0
            else
                idle_seconds=999999
            fi

            if [[ $idle_seconds -lt $min_idle ]]; then
                min_idle=$idle_seconds
            fi
        done < <(w -h 2>/dev/null)
    fi

    echo "$min_idle"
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
    timeout_seconds=$(get_idle_timeout_seconds)

    if [[ "$timeout_seconds" -eq 0 ]]; then
        echo "Idle monitoring disabled (IDLE_TIMEOUT_MINUTES=0)"
        exit 0
    fi

    local warning_threshold=$((timeout_seconds - WARNING_BEFORE_SHUTDOWN))
    local idle_start_time=0
    local warning_sent=false

    echo "DevBox idle monitor started (timeout: $((timeout_seconds / 60)) minutes)"

    while true; do
        # Skip shutdown if CPU is busy (background work running)
        if is_cpu_busy; then
            idle_start_time=0
            warning_sent=false
            sleep "$CHECK_INTERVAL"
            continue
        fi

        # Get minimum idle time across all sessions
        local idle_seconds
        idle_seconds=$(get_min_idle_seconds)

        if [[ $idle_seconds -lt 60 ]]; then
            # Recent activity detected - reset timer
            idle_start_time=0
            warning_sent=false
        else
            # Still idle
            if [[ $idle_start_time -eq 0 ]]; then
                # Start tracking idle period
                idle_start_time=$(date +%s)
            fi

            local current_time
            current_time=$(date +%s)
            local total_idle=$((current_time - idle_start_time))

            # Send warning before shutdown
            # For short timeouts (< 5 min), warn at half the timeout
            local effective_warning_threshold
            if [[ $timeout_seconds -lt $WARNING_BEFORE_SHUTDOWN ]]; then
                effective_warning_threshold=$((timeout_seconds / 2))
            else
                effective_warning_threshold=$warning_threshold
            fi

            if [[ $total_idle -gt $effective_warning_threshold ]] && [[ "$warning_sent" == "false" ]]; then
                local secs_remaining=$((timeout_seconds - total_idle))
                if [[ $secs_remaining -gt 60 ]]; then
                    send_warning "$((secs_remaining / 60)) minutes" || true
                else
                    send_warning "$secs_remaining seconds" || true
                fi
                warning_sent=true
            fi

            # Shutdown if timeout exceeded
            if [[ $total_idle -gt $timeout_seconds ]]; then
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
