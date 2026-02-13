# Phase 4: SSM Connection & Lifecycle - Research

**Researched:** 2026-02-13
**Domain:** AWS Systems Manager Session Manager, EC2 lifecycle management, Bash signal handling
**Confidence:** HIGH

## Summary

This phase implements SSM session connection and instance lifecycle management (start, stop, resume). The core technical challenges are: (1) polling for EC2 instance running state, (2) polling for SSM agent registration with exponential backoff, (3) managing interactive SSM sessions, (4) handling cleanup via Bash trap handlers, and (5) implementing resume workflows.

AWS provides native CLI commands for most operations. `aws ec2 wait instance-running` handles EC2 state polling automatically (polls every 15s). For SSM agent detection, we must poll `aws ssm describe-instance-information` with custom retry logic since there's no built-in wait command. The `aws ssm start-session` command launches an interactive shell that blocks until the user exits. Instance lifecycle management uses `aws ec2 stop-instances` (preserves instance for resume) instead of terminate (permanent deletion).

**Primary recommendation:** Use AWS CLI wait commands where available (`aws ec2 wait instance-running`), implement exponential backoff polling for SSM agent registration (1s→2s→4s→8s→16s...max 120s), trap EXIT signal only for cleanup (handles INT/TERM automatically in Bash), and use stop-instances (not terminate) to enable resume workflow.

## Standard Stack

### Core
| Library | Version | Purpose | Why Standard |
|---------|---------|---------|--------------|
| AWS CLI | 2.x | EC2 and SSM operations | Official AWS command-line tool, required for Session Manager |
| session-manager-plugin | Latest | Interactive SSM sessions | Required plugin for `aws ssm start-session`, already installed in Phase 1 |
| Bash | 4.x+ | Shell scripting | Native to macOS/Linux, sufficient for all logic needs |

### Supporting
| Library | Version | Purpose | When to Use |
|---------|---------|---------|-------------|
| jq | 1.6+ | JSON parsing for AWS CLI output | If complex filtering needed (basic queries use --query) |
| AWS EC2 wait commands | Built-in | Polling EC2 state changes | Always use for instance-running, instance-status-ok states |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| Custom polling loop | `aws ec2 wait instance-running` | Wait command is simpler, more reliable, standard practice |
| Trap multiple signals | Trap EXIT only | EXIT handles INT/TERM automatically in Bash (simpler, avoids duplicate execution) |
| Terminate instance | Stop instance | Stop preserves EBS data and enables resume; terminate is permanent |

**Installation:**
No new dependencies - all tools installed in Phase 1 (AWS CLI, session-manager-plugin).

## Architecture Patterns

### Recommended Script Flow

```
run-devbox.sh (new mode)
├── validate_prerequisites()        # Phase 1 (existing)
├── setup_iam_and_security()        # Phase 2 (existing)
├── launch_instance()               # Phase 3 (existing)
├── wait_for_running_state()        # NEW - Phase 4
├── wait_for_ssm_agent()            # NEW - Phase 4 (exponential backoff)
├── setup_lifecycle_traps()         # NEW - Phase 4 (cleanup handler)
├── start_ssm_session()             # NEW - Phase 4 (interactive)
└── cleanup_and_stop_instance()     # NEW - Phase 4 (called by trap)

run-devbox.sh resume <instance-id>  # NEW - resume workflow
├── validate_prerequisites()
├── start_stopped_instance()        # NEW - aws ec2 start-instances + wait
├── wait_for_ssm_agent()            # Reuse from launch workflow
├── setup_lifecycle_traps()         # Reuse from launch workflow
├── start_ssm_session()             # Reuse from launch workflow
└── cleanup_and_stop_instance()     # Reuse from launch workflow
```

### Pattern 1: EC2 State Polling (Native Wait Command)

**What:** Use AWS CLI built-in wait commands for EC2 state changes
**When to use:** Waiting for instance-running or instance-status-ok states
**Example:**
```bash
# Wait for instance to reach running state
# Polls every 15 seconds automatically, no custom logic needed
aws ec2 wait instance-running --instance-ids "$instance_id"

# Alternative: wait for status checks to pass (takes longer)
# aws ec2 wait instance-status-ok --instance-ids "$instance_id"
```
**Source:** [AWS CLI instance-running documentation](https://docs.aws.amazon.com/cli/latest/reference/ec2/wait/instance-running.html)

### Pattern 2: SSM Agent Polling (Custom Exponential Backoff)

**What:** Poll `describe-instance-information` with exponential backoff until agent appears
**When to use:** After instance reaches running state, before starting session
**Why custom polling:** No AWS wait command exists for SSM agent registration
**Example:**
```bash
wait_for_ssm_agent() {
  local instance_id="$1"
  local max_wait=120  # Total timeout in seconds
  local delay=1       # Initial delay in seconds
  local elapsed=0
  local start_time
  start_time=$(date +%s)

  echo "Waiting for SSM agent to register..."

  while [[ $elapsed -lt $max_wait ]]; do
    # Check if instance appears in SSM describe-instance-information
    local ping_status
    ping_status=$(aws ssm describe-instance-information \
      --filters "Key=InstanceIds,Values=$instance_id" \
      --query "InstanceInformationList[0].PingStatus" \
      --output text 2>/dev/null || echo "")

    if [[ "$ping_status" == "Online" ]]; then
      local end_time
      end_time=$(date +%s)
      elapsed=$((end_time - start_time))
      success "SSM agent ready (${elapsed}s)"
      return 0
    fi

    # Exponential backoff: sleep and double delay
    sleep "$delay"
    elapsed=$((elapsed + delay))
    delay=$((delay * 2))

    # Cap delay at 16 seconds to avoid excessive waits near timeout
    if [[ $delay -gt 16 ]]; then
      delay=16
    fi
  done

  error_exit "SSM agent did not register within ${max_wait}s. Check VPC endpoints or NAT gateway for SSM connectivity."
}
```
**Source:** [AWS SSM describe-instance-information documentation](https://docs.aws.amazon.com/cli/latest/reference/ssm/describe-instance-information.html), [Exponential Backoff in Bash](https://coderwall.com/p/--eiqg/exponential-backoff-in-bash)

**Why PingStatus "Online":** The `describe-instance-information` API returns instances with their PingStatus. Valid values are "Online" or "ConnectionLost" (Inactive is deprecated). We check for "Online" to confirm the agent is ready to accept sessions.

### Pattern 3: Bash Trap for Lifecycle Cleanup

**What:** Use `trap cleanup_function EXIT` to stop instance on any exit condition
**When to use:** After instance launch, before starting interactive session
**Why EXIT only:** In Bash, EXIT trap fires on all exits including INT and TERM signals. Trapping multiple signals causes duplicate execution.
**Example:**
```bash
cleanup_and_stop_instance() {
  local instance_id="$1"

  # Check if instance still exists and is running/stopping
  local state
  state=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].State.Name" \
    --output text 2>/dev/null || echo "")

  if [[ "$state" == "running" ]]; then
    echo ""
    echo "Stopping instance $instance_id..."
    aws ec2 stop-instances --instance-ids "$instance_id" >/dev/null
    success "Instance stopped"
  fi
}

setup_lifecycle_traps() {
  local instance_id="$1"
  # Trap EXIT to handle normal exit, Ctrl+C (INT), and errors
  # In Bash, EXIT fires for all exit conditions including signals
  trap "cleanup_and_stop_instance '$instance_id'" EXIT
}
```
**Source:** [Using Trap to Exit Bash Scripts Cleanly](https://www.putorius.net/using-trap-to-exit-bash-scripts-cleanly.html), [Bash Signal Handling](https://www.baeldung.com/linux/bash-signal-handling)

**Important:** Only works reliably in Bash. Other shells (zsh, dash) only trigger EXIT if no other signal caused exit. Since project targets macOS with Bash, this is safe.

### Pattern 4: Interactive SSM Session (Blocking)

**What:** Start interactive session via `aws ssm start-session`, blocks until user exits
**When to use:** After SSM agent is online and traps are configured
**Example:**
```bash
start_ssm_session() {
  local instance_id="$1"

  echo ""
  echo "Starting SSM session to $instance_id..."
  echo "Type 'exit' or press Ctrl+D to disconnect and stop the instance."
  echo ""

  # Start session - blocks until user exits
  # Note: start-session always returns exit code 0, even if commands fail
  aws ssm start-session --target "$instance_id"

  # When this returns, user has exited the session
  # EXIT trap will fire automatically and call cleanup_and_stop_instance
}
```
**Source:** [AWS SSM start-session documentation](https://docs.aws.amazon.com/cli/latest/reference/ssm/start-session.html)

**Known limitation:** SSM Session Manager always returns exit code 0, even if commands inside the session fail. This is a [known issue](https://github.com/aws/session-manager-plugin/issues/59). For true exit code detection, would need to use `aws ssm send-command` (Run Command) instead, but that doesn't provide interactive shell.

### Pattern 5: Resume Workflow (Start Stopped Instance)

**What:** Restart a stopped instance and reconnect SSM session
**When to use:** User runs `./run-devbox.sh resume <instance-id>` after previous session
**Example:**
```bash
resume_instance() {
  local instance_id="$1"

  # Verify instance exists and get current state
  local state
  state=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].State.Name" \
    --output text 2>/dev/null || echo "")

  if [[ -z "$state" || "$state" == "None" ]]; then
    error_exit "Instance $instance_id not found"
  fi

  if [[ "$state" == "terminated" ]]; then
    error_exit "Instance $instance_id is terminated and cannot be resumed"
  fi

  if [[ "$state" == "stopped" ]]; then
    echo "Starting stopped instance $instance_id..."
    aws ec2 start-instances --instance-ids "$instance_id" >/dev/null
    aws ec2 wait instance-running --instance-ids "$instance_id"
    success "Instance is running"
  elif [[ "$state" == "running" ]]; then
    success "Instance already running"
  else
    error_exit "Instance in unexpected state: $state (expected stopped or running)"
  fi

  # Continue with SSM agent wait and session start
  wait_for_ssm_agent "$instance_id"
  setup_lifecycle_traps "$instance_id"
  start_ssm_session "$instance_id"
}
```
**Source:** [AWS EC2 start-instances documentation](https://docs.aws.amazon.com/cli/latest/reference/ec2/start-instances.html), [Stop and start Amazon EC2 instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html)

**Why stop instead of terminate:**
- **Stop:** Instance preserved, EBS volumes retained, can restart. Charged for EBS storage, NOT charged for instance hours.
- **Terminate:** Instance deleted permanently, EBS volumes deleted (unless DeleteOnTermination=false).
- Resume workflow requires stop, not terminate.

### Anti-Patterns to Avoid

- **Don't trap INT and TERM separately if trapping EXIT:** In Bash, this causes duplicate cleanup execution. EXIT fires on all exit conditions including signals.
- **Don't use terminate-instances for auto-stop:** Terminates instance permanently, prevents resume workflow and loses all data.
- **Don't rely on SSM start-session exit codes:** Always returns 0 even on failures. Use trap EXIT to detect session end, not exit code.
- **Don't poll SSM agent without timeout:** Always set max_wait limit (120s recommended). Agent may never register if networking is broken.
- **Don't hard-code poll intervals:** Use exponential backoff (1s→2s→4s...) to reduce API calls while responding quickly to fast startups.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| EC2 state polling | Custom loop checking instance state every N seconds | `aws ec2 wait instance-running` | Built-in command handles retries, timeouts, errors automatically |
| SSM session launching | Custom WebSocket or API calls to Session Manager | `aws ssm start-session` | Requires session-manager-plugin, handles all protocol complexity |
| Signal handling cleanup | Multiple trap handlers for different scenarios | Single `trap cleanup EXIT` | Simpler in Bash, handles all exit paths (normal/signal/error) |
| Instance state validation | Parse JSON and check multiple state fields | Use `--query` with JMESPath | AWS CLI has powerful filtering, no jq needed for simple queries |

**Key insight:** AWS CLI provides high-level commands for common workflows (wait, start-session). Custom polling is only needed where no native command exists (SSM agent registration).

## Common Pitfalls

### Pitfall 1: SSM Agent Not Registered Yet

**What goes wrong:** Running `aws ssm start-session` immediately after instance reaches "running" state fails with "TargetNotConnected" error.

**Why it happens:** EC2 "running" state means the VM is booted, but the SSM agent service inside the VM takes 15-60 seconds to start, register with SSM, and appear in `describe-instance-information`.

**How to avoid:** Always poll `describe-instance-information` with exponential backoff after instance reaches running state. Check for `PingStatus: "Online"` before calling `start-session`.

**Warning signs:**
- Error: "An error occurred (TargetNotConnected) when calling the StartSession operation"
- Script tries to start session too quickly after launch
- Works on second attempt but fails on first

**Source:** [Troubleshooting Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html)

### Pitfall 2: SSM Connectivity Requirements Not Met

**What goes wrong:** SSM agent never registers (describe-instance-information returns empty), polling times out.

**Why it happens:** SSM agent needs outbound HTTPS (443) access to SSM endpoints. In private subnets without public IP, this requires either VPC endpoints for SSM or NAT gateway for internet egress.

**How to avoid:**
- Document VPC endpoint requirements in README (Phase 6)
- Include actionable error message when timeout occurs: "SSM agent did not register. Check VPC endpoints or NAT gateway."
- For debugging, user can SSH to instance (if they add temporary SSH rule) and check: `sudo systemctl status amazon-ssm-agent`

**Warning signs:**
- Timeout after 120s waiting for SSM agent
- Instance launches successfully but never appears in Systems Manager → Managed Instances
- Works in public subnet but fails in private subnet

**Source:** [Troubleshoot an offline SSM Agent](https://repost.aws/knowledge-center/systems-manager-ec2-instance-not-appear)

### Pitfall 3: Trap Cleanup Executes Twice

**What goes wrong:** When using `trap cleanup INT TERM EXIT`, the cleanup function runs twice on Ctrl+C: once for INT, once for EXIT.

**Why it happens:** In Bash, receiving INT/TERM causes the script to exit, which then triggers the EXIT trap. If you trap both signals AND EXIT, cleanup runs multiple times.

**How to avoid:** Only trap EXIT in Bash scripts. EXIT fires on all exit conditions (normal completion, INT signal, TERM signal, errors with set -e).

**Warning signs:**
- Duplicate "Stopping instance..." messages
- Error messages about instance already stopped
- Cleanup logic that shouldn't run twice (like removing temp files) fails on second execution

**Source:** [Using Trap to Exit Bash Scripts Cleanly - Multiple Signal Traps](https://www.putorius.net/using-trap-to-exit-bash-scripts-cleanly.html)

### Pitfall 4: Resume Fails on Terminated Instance

**What goes wrong:** User tries to resume a terminated instance, gets confusing error or script hangs.

**Why it happens:** Terminated instances cannot be restarted. Their instance ID exists briefly in API but state is "terminated".

**How to avoid:** In resume workflow, check instance state before calling `start-instances`. Error clearly if terminated, proceed if stopped or already running.

**Warning signs:**
- `aws ec2 start-instances` returns "IncorrectInstanceState" error
- User confused about difference between stopped and terminated
- No validation of instance state before resume attempt

**Source:** [Stop and start Amazon EC2 instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html)

### Pitfall 5: No Progress Feedback During Waits

**What goes wrong:** Script appears to hang with no output for 30-60 seconds while waiting for SSM agent.

**Why it happens:** Polling loops often don't show progress, leaving user unsure if script is working or stuck.

**How to avoid:**
- Print "Waiting for SSM agent to register..." before polling loop
- Show elapsed time when successful: "SSM agent ready (47s)"
- For very long waits, consider printing dots or status every 10-15 seconds

**Warning signs:**
- No output between "Instance is running" and "Starting SSM session"
- Users press Ctrl+C thinking script is hung
- Support requests about "script freezing"

## Code Examples

Verified patterns from official sources and research:

### Wait for EC2 Instance Running State
```bash
# Source: https://docs.aws.amazon.com/cli/latest/reference/ec2/wait/instance-running.html
# Polls every 15 seconds until instance reaches running state
# Returns 0 on success, non-zero on timeout (max 40 checks = 10 minutes)
echo "Waiting for instance to reach running state..."
aws ec2 wait instance-running --instance-ids "$instance_id"
success "Instance is running"
```

### Poll for SSM Agent with Exponential Backoff
```bash
# Source: Research synthesis from AWS SSM docs + Bash backoff patterns
# Polls describe-instance-information until PingStatus is "Online"
# Exponential backoff: 1s, 2s, 4s, 8s, 16s, 16s... (capped at 16s)
# Max total wait: 120 seconds (after instance is already running)
wait_for_ssm_agent() {
  local instance_id="$1"
  local max_wait=120
  local delay=1
  local elapsed=0
  local start_time
  start_time=$(date +%s)

  echo "Waiting for SSM agent to register..."

  while [[ $elapsed -lt $max_wait ]]; do
    local ping_status
    ping_status=$(aws ssm describe-instance-information \
      --filters "Key=InstanceIds,Values=$instance_id" \
      --query "InstanceInformationList[0].PingStatus" \
      --output text 2>/dev/null || echo "")

    if [[ "$ping_status" == "Online" ]]; then
      local end_time
      end_time=$(date +%s)
      elapsed=$((end_time - start_time))
      success "SSM agent ready (${elapsed}s)"
      return 0
    fi

    sleep "$delay"
    elapsed=$((elapsed + delay))
    delay=$((delay * 2))
    [[ $delay -gt 16 ]] && delay=16
  done

  error_exit "SSM agent did not register within ${max_wait}s. Check VPC endpoints or NAT gateway for SSM connectivity."
}
```

### Trap EXIT for Cleanup
```bash
# Source: https://www.putorius.net/using-trap-to-exit-bash-scripts-cleanly.html
# Trap EXIT only - handles normal exit, Ctrl+C (INT), Ctrl+\ (TERM), and errors
# Stops instance if still running, skips if already stopped/terminated
cleanup_and_stop_instance() {
  local instance_id="$1"

  local state
  state=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].State.Name" \
    --output text 2>/dev/null || echo "")

  if [[ "$state" == "running" ]]; then
    echo ""
    echo "Stopping instance $instance_id..."
    aws ec2 stop-instances --instance-ids "$instance_id" >/dev/null
    success "Instance stopped"
  fi
}

# Set up trap before starting interactive session
setup_lifecycle_traps() {
  local instance_id="$1"
  trap "cleanup_and_stop_instance '$instance_id'" EXIT
}
```

### Start Interactive SSM Session
```bash
# Source: https://docs.aws.amazon.com/cli/latest/reference/ssm/start-session.html
# Blocks until user types 'exit' or presses Ctrl+D
# Returns immediately if Ctrl+C pressed (INT signal causes exit, triggering EXIT trap)
start_ssm_session() {
  local instance_id="$1"

  echo ""
  echo "Starting SSM session to $instance_id..."
  echo "Type 'exit' or press Ctrl+D to disconnect and stop the instance."
  echo ""

  aws ssm start-session --target "$instance_id"

  # When user exits, control returns here
  # EXIT trap fires automatically, calling cleanup_and_stop_instance
}
```

### Resume Stopped Instance
```bash
# Source: https://docs.aws.amazon.com/cli/latest/reference/ec2/start-instances.html
# Validates instance state, starts if stopped, errors if terminated
resume_instance() {
  local instance_id="$1"

  local state
  state=$(aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].State.Name" \
    --output text 2>/dev/null || echo "")

  case "$state" in
    "")
      error_exit "Instance $instance_id not found"
      ;;
    "terminated")
      error_exit "Instance $instance_id is terminated and cannot be resumed"
      ;;
    "stopped")
      echo "Starting stopped instance $instance_id..."
      aws ec2 start-instances --instance-ids "$instance_id" >/dev/null
      aws ec2 wait instance-running --instance-ids "$instance_id"
      success "Instance is running"
      ;;
    "running")
      success "Instance already running"
      ;;
    *)
      error_exit "Instance in unexpected state: $state"
      ;;
  esac

  # Continue with SSM connection (reuse existing functions)
  wait_for_ssm_agent "$instance_id"
  setup_lifecycle_traps "$instance_id"
  start_ssm_session "$instance_id"
}
```

### Command-Line Argument Parsing for Resume
```bash
# Main function with mode detection
# Usage: ./run-devbox.sh           -> launch new instance
# Usage: ./run-devbox.sh resume <instance-id>  -> resume stopped instance
main() {
  local mode="${1:-launch}"
  local instance_id="${2:-}"

  if [[ "$mode" == "resume" ]]; then
    if [[ -z "$instance_id" ]]; then
      error_exit "Usage: $0 resume <instance-id>"
    fi

    validate_prerequisites
    echo ""
    resume_instance "$instance_id"
  else
    # Default launch workflow (existing Phase 1-3 + new Phase 4)
    validate_prerequisites
    echo ""
    success "All prerequisites validated"
    echo ""
    setup_iam_and_security
    echo ""
    echo "Launching instance..."
    instance_id=$(launch_instance)
    echo ""

    # Phase 4: Wait for running state (already in launch_instance from Phase 3)
    # Phase 4: Wait for SSM agent
    wait_for_ssm_agent "$instance_id"

    # Phase 4: Set up lifecycle management
    setup_lifecycle_traps "$instance_id"

    # Phase 4: Start interactive session
    start_ssm_session "$instance_id"
  fi
}

main "$@"
```

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| Custom EC2 state polling loops | `aws ec2 wait` commands | Available since AWS CLI v1 | Simpler scripts, built-in retry logic |
| SSH for remote access | SSM Session Manager | General availability 2018 | No inbound ports, IAM-based auth, session logging |
| Trap multiple signals (INT TERM EXIT) | Trap EXIT only in Bash | Long-standing Bash behavior | Simpler code, avoids duplicate execution |
| Manual exponential backoff formulas | Double-on-retry pattern | Industry standard | Easy to implement, widely understood |
| PingStatus: "Inactive" | PingStatus: "Online" or "ConnectionLost" | Deprecated (exact date unclear) | Use "Online" for current compatibility |

**Deprecated/outdated:**
- **PingStatus: "Inactive"** - Deprecated in SSM describe-instance-information. Use "Online" to check agent status.
- **SSH-only access** - While still supported, SSM Session Manager is AWS-recommended for managed instances (no key management, session logging, no inbound rules).

## Open Questions

1. **Should we save instance ID to a file for easier resume?**
   - What we know: User must manually copy instance ID from output for resume workflow
   - What's unclear: Whether to auto-save to `.devbox-instance` file for convenience vs. keeping it explicit
   - Recommendation: Start explicit (user copies ID), add auto-save in future iteration based on feedback. Explicit is simpler for v1.

2. **Should we wait for instance-status-ok or just instance-running?**
   - What we know: `instance-running` means VM is booted (fast, ~30s). `instance-status-ok` means status checks pass (slow, 2-5 minutes).
   - What's unclear: Whether SSM agent can be ready before status checks pass
   - Recommendation: Use `instance-running` only. SSM agent polling will catch readiness. Status checks are conservative (checks networking, system reachability) - overkill for our use case.

3. **What if SSM agent registration takes longer than 120 seconds?**
   - What we know: 120s timeout is aggressive but reasonable for standard Ubuntu AMIs with SSM pre-installed
   - What's unclear: Whether larger instance types or custom AMIs take longer
   - Recommendation: Start with 120s timeout. If user reports frequent timeouts, make it configurable via `SSM_AGENT_TIMEOUT` in config.env.

4. **Should cleanup trap verify instance stopped successfully?**
   - What we know: `stop-instances` is async, returns immediately, doesn't wait for "stopped" state
   - What's unclear: Whether to wait for "stopped" confirmation or just fire-and-forget
   - Recommendation: Fire-and-forget for v1. Waiting for stopped state delays script exit by ~30s. User can verify in AWS console if concerned.

## Sources

### Primary (HIGH confidence)
- [AWS CLI EC2 wait instance-running](https://docs.aws.amazon.com/cli/latest/reference/ec2/wait/instance-running.html) - Official AWS documentation for wait commands
- [AWS CLI SSM describe-instance-information](https://docs.aws.amazon.com/cli/latest/reference/ssm/describe-instance-information.html) - Official API reference for SSM agent status
- [AWS CLI SSM start-session](https://docs.aws.amazon.com/cli/latest/reference/ssm/start-session.html) - Official documentation for interactive sessions
- [AWS EC2 stop-instances](https://docs.aws.amazon.com/cli/latest/reference/ec2/stop-instances.html) - Official documentation for instance lifecycle
- [AWS EC2 start-instances](https://docs.aws.amazon.com/cli/latest/reference/ec2/start-instances.html) - Official documentation for resuming instances
- [Stop and start Amazon EC2 instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html) - Official AWS guide on instance lifecycle

### Secondary (MEDIUM confidence)
- [Using Trap to Exit Bash Scripts Cleanly](https://www.putorius.net/using-trap-to-exit-bash-scripts-cleanly.html) - Well-regarded Bash tutorial, verified against Greg's Wiki
- [Bash Signal Handling with Trap](https://www.baeldung.com/linux/bash-signal-handling) - Baeldung Linux tutorial, cross-verified with official Bash docs
- [Exponential Backoff in Bash](https://coderwall.com/p/--eiqg/exponential-backoff-in-bash) - Community pattern, verified against multiple implementations
- [Troubleshooting Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html) - Official AWS troubleshooting guide
- [Troubleshoot an offline SSM Agent](https://repost.aws/knowledge-center/systems-manager-ec2-instance-not-appear) - AWS re:Post knowledge base article

### Tertiary (LOW confidence - flagged for validation)
- [SSM Session Manager exit codes not reported](https://github.com/aws/session-manager-plugin/issues/59) - GitHub issue, confirmed behavior but not official acknowledgment
- Various Bash trap examples on Greg's Wiki, Linux Journal, etc. - Cross-verified for consistency

## Metadata

**Confidence breakdown:**
- Standard stack: **HIGH** - AWS CLI and session-manager-plugin are definitive requirements, already installed
- Architecture: **HIGH** - Patterns based on official AWS documentation and established Bash practices
- Pitfalls: **MEDIUM** - Based on troubleshooting docs and common issues, some inferred from experience

**Research date:** 2026-02-13
**Valid until:** 2026-03-13 (30 days - AWS CLI and SSM are stable, Bash patterns are timeless)
