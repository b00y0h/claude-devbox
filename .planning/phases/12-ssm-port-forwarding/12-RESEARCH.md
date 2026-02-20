# Phase 12: SSM Port Forwarding - Research

**Researched:** 2026-02-20
**Domain:** AWS SSM Session Manager port forwarding for localhost service access
**Confidence:** HIGH

## Summary

This phase enables users to access services running on the EC2 instance (web servers, databases, etc.) via localhost ports using AWS SSM Session Manager's built-in port forwarding capability. Research confirms that SSM port forwarding uses the `AWS-StartPortForwardingSession` document (built into SSM) and requires one separate session per port. Multiple simultaneous port forwarding sessions are supported since SSM Agent 3.0.222.0 (Ubuntu 24.04 LTS includes 3.x by default). Port forwarding sessions run as blocking foreground processes or can be backgrounded, requiring explicit PID tracking for cleanup. Standard shell patterns include trap handlers for signal propagation, array-based PID tracking, and lsof-based port conflict detection.

**Primary stack:** Bash built-ins (trap, kill, wait), aws CLI with `AWS-StartPortForwardingSession` document, lsof for port checking, PID array management.

**Primary recommendation:** Use array to track background port forwarding PIDs, configure default ports in config.env, support additional ports via CLI flag, implement trap EXIT/INT/TERM handler to kill all forwarding processes on disconnect, check port availability with lsof before binding.

## Standard Stack

### Core
| Library | Version | Purpose | Why Standard |
|---------|---------|---------|--------------|
| aws CLI | 2.x | Start port forwarding sessions | Required for SSM, already installed |
| session-manager-plugin | 1.2+ | Port forwarding support | Required for interactive sessions (already present) |
| SSM Agent (EC2 side) | 3.0.222.0+ | Multiple simultaneous connections | Ubuntu 24.04 LTS includes 3.x |
| bash built-ins | 4.0+ | trap, kill, wait, arrays | Universal signal handling and process management |

### Supporting
| Library | Version | Purpose | When to Use |
|---------|---------|---------|-------------|
| lsof | 4.x | Port availability checking | Before starting forwarding, prevent bind errors |
| grep | GNU | Port status filtering | Parse lsof output |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| Background processes | SSH tunneling | SSM required by project constraints (no inbound ports) |
| Single session | Multiple separate sessions | AWS limitation - one port per session |
| PID array | Job control %% | Array more explicit, works better with multiple processes |

**Installation:**
```bash
# All dependencies already installed in v1.0
# session-manager-plugin verified in Phase 1 (prerequisite check)
# SSM Agent 3.x pre-installed in Ubuntu 24.04 LTS AMI
# lsof available in all standard Linux distributions
```

## Architecture Patterns

### Recommended Implementation Structure
```
config.env                    # Default ports to forward
run-devbox.sh
├── validate_ports()         # Check local ports available
├── start_port_forwarding()  # Launch background sessions
├── PORT_FORWARD_PIDS=()     # Track PIDs for cleanup
└── trap cleanup EXIT INT TERM
```

### Pattern 1: Background Port Forwarding with PID Tracking
**What:** Start multiple `aws ssm start-session` commands in background, store PIDs in array for cleanup
**When to use:** Required for multiple simultaneous port forwards
**Example:**
```bash
# Source: Greg's Wiki - ProcessManagement
declare -a PORT_FORWARD_PIDS=()

for port in "${FORWARD_PORTS[@]}"; do
  aws ssm start-session \
    --target "$INSTANCE_ID" \
    --document-name AWS-StartPortForwardingSession \
    --parameters "{\"portNumber\":[\"$port\"],\"localPortNumber\":[\"$port\"]}" &
  PORT_FORWARD_PIDS+=($!)
done
```

### Pattern 2: Trap-Based Cleanup Handler
**What:** Use trap to kill all background port forwarding processes on script exit or interrupt
**When to use:** Essential for preventing orphaned processes
**Example:**
```bash
# Source: Greg's Wiki - SignalTrap
cleanup_port_forwarding() {
  echo "Stopping port forwarding..."
  for pid in "${PORT_FORWARD_PIDS[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  wait 2>/dev/null  # Wait for processes to terminate
}

trap cleanup_port_forwarding EXIT INT TERM
```

### Pattern 3: Port Availability Check
**What:** Verify local port not already in use before attempting to bind
**When to use:** Before starting each port forwarding session
**Example:**
```bash
# Source: nixCraft - Check if port is in use
check_port_available() {
  local port="$1"
  if lsof -Pi ":$port" -sTCP:LISTEN -t >/dev/null 2>&1; then
    echo "ERROR: Port $port already in use"
    echo "  Find process: lsof -i :$port"
    return 1
  fi
  return 0
}
```

### Pattern 4: Config-Based Port Specification
**What:** Read default ports from config.env, merge with CLI-specified ports
**When to use:** Balancing convenience (defaults) with flexibility (overrides)
**Example:**
```bash
# config.env
FORWARD_PORTS="3000 8080"  # Default: frontend + backend

# In script
IFS=' ' read -ra DEFAULT_PORTS <<< "$FORWARD_PORTS"
# Merge with CLI flags: --ports 5432,27017
FINAL_PORTS=("${DEFAULT_PORTS[@]}" "${CLI_PORTS[@]}")
```

### Anti-Patterns to Avoid
- **Single session for multiple ports:** AWS SSM does not support this - each port requires separate session
- **Ignoring port conflicts:** Always check availability before binding
- **Not tracking PIDs:** Without PID array, cannot reliably kill background processes
- **Using kill 0 without process group:** May terminate parent script prematurely

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Port forwarding protocol | Custom TCP relay or SSH tunnel | `aws ssm start-session` with `AWS-StartPortForwardingSession` | AWS handles encryption, authentication, session management |
| Port availability detection | Manual netstat parsing | `lsof -Pi :PORT -sTCP:LISTEN -t` | Robust, handles edge cases like bound-but-not-listening |
| Process group management | Custom job tracking | Bash trap + PID array | Standard pattern, well-tested |
| Signal propagation | Manual signal forwarding | trap with kill array pattern | Handles EXIT, INT, TERM uniformly |

**Key insight:** Port forwarding is deceptively complex (encryption, multiplexing, error handling). AWS SSM Session Manager solves this comprehensively. Focus implementation on orchestration (launching/cleanup), not protocol implementation.

## Common Pitfalls

### Pitfall 1: Port Forwarding Sessions Don't Support Logging
**What goes wrong:** Attempting to enable CloudWatch logging for port forwarding sessions fails silently or with error
**Why it happens:** AWS design decision - SSH encrypts all session data within TLS, preventing logging layer from seeing traffic
**How to avoid:** Don't configure logging for port forwarding sessions; use logging only for interactive terminal sessions
**Warning signs:** Session history shows `AWS-StartPortForwardingSession` but no logs in CloudWatch

### Pitfall 2: Forgetting to Kill Background Processes
**What goes wrong:** Port forwarding sessions persist after script exit, consuming resources and preventing port reuse
**Why it happens:** Background processes (`&`) don't automatically terminate when parent exits
**How to avoid:** Always use trap handler to kill PID array: `trap 'kill "${PORT_FORWARD_PIDS[@]}"' EXIT INT TERM`
**Warning signs:** `lsof -i :3000` shows active listener after script exited; cannot restart forwarding due to "port in use"

### Pitfall 3: Race Condition with Immediate Connection
**What goes wrong:** Script attempts to use forwarded port immediately after starting background session, connection refused
**Why it happens:** Port forwarding session needs time to establish connection with SSM agent
**How to avoid:** Add small delay (1-2 seconds) after starting forwarding before printing "ready" message; optionally poll port with netstat until listening
**Warning signs:** "Connection refused" errors on localhost:PORT immediately after launching

### Pitfall 4: Assuming Single Port Per Use Case
**What goes wrong:** Hardcoding single port (e.g., 3000) fails for users running multiple services
**Why it happens:** Modern development often requires frontend (3000) + backend (8080) + database (5432) simultaneously
**How to avoid:** Support array of ports in config, allow CLI override with comma-separated list
**Warning signs:** User requests "can I forward more than one port?"

### Pitfall 5: Not Validating Port Numbers
**What goes wrong:** User provides invalid port (0, 70000, non-numeric), causing cryptic AWS CLI error
**Why it happens:** AWS CLI doesn't pre-validate parameters, fails during session establishment
**How to avoid:** Validate port range (1-65535) and numeric format before calling aws CLI
**Warning signs:** AWS error message "InvalidParameter" without clear indication that port number is invalid

### Pitfall 6: macOS Sleep Interrupting Forwarding
**What goes wrong:** Mac goes to sleep, breaks port forwarding tunnel, connections fail after wake
**Why it happens:** SSM sessions disconnect when network changes (sleep/wake cycle)
**How to avoid:** Document limitation; consider `caffeinate -i` wrapper for long-running forwards (optional enhancement)
**Warning signs:** Port forwarding works initially but fails after laptop sleep/wake

## Code Examples

Verified patterns from official sources and community best practices:

### Start Port Forwarding Session
```bash
# Source: AWS Documentation - Session Manager Port Forwarding
# https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html

aws ssm start-session \
  --target "$INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["3000"],"localPortNumber":["3000"]}'
```

### Multiple Ports with Background Processes
```bash
# Source: Adapted from AWS blog and Greg's Wiki
FORWARD_PORTS=(3000 8080 5432)
declare -a PORT_FORWARD_PIDS=()

for port in "${FORWARD_PORTS[@]}"; do
  echo "Forwarding port $port..."
  aws ssm start-session \
    --target "$INSTANCE_ID" \
    --document-name AWS-StartPortForwardingSession \
    --parameters "{\"portNumber\":[\"$port\"],\"localPortNumber\":[\"$port\"]}" \
    > /dev/null 2>&1 &
  PORT_FORWARD_PIDS+=($!)
done

echo "Port forwarding active: ${FORWARD_PORTS[*]}"
```

### Cleanup on Exit
```bash
# Source: Greg's Wiki - SignalTrap
cleanup() {
  if [[ ${#PORT_FORWARD_PIDS[@]} -gt 0 ]]; then
    echo "[INFO] Stopping port forwarding..."
    for pid in "${PORT_FORWARD_PIDS[@]}"; do
      kill "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null
  fi
}

trap cleanup EXIT INT TERM
```

### Port Conflict Detection
```bash
# Source: nixCraft - Check if port is in use on Linux
# https://www.cyberciti.biz/faq/unix-linux-check-if-port-is-in-use-command/

validate_port_available() {
  local port="$1"

  # Validate numeric range
  if ! [[ "$port" =~ ^[0-9]+$ ]] || [[ "$port" -lt 1 ]] || [[ "$port" -gt 65535 ]]; then
    echo "ERROR: Invalid port number: $port (must be 1-65535)"
    return 1
  fi

  # Check if already in use (macOS/Linux compatible)
  if lsof -Pi ":$port" -sTCP:LISTEN -t >/dev/null 2>&1; then
    echo "ERROR: Port $port already in use"
    echo "  To identify process: lsof -i :$port"
    return 1
  fi

  return 0
}
```

### Parse Comma-Separated Port List
```bash
# Source: Standard bash pattern
parse_port_list() {
  local port_string="$1"
  IFS=',' read -ra ports <<< "$port_string"

  for port in "${ports[@]}"; do
    port=$(echo "$port" | tr -d ' ')  # Trim whitespace
    validate_port_available "$port" || return 1
  done

  echo "${ports[@]}"
}

# Usage: --ports 3000,8080,5432
CLI_PORTS=($(parse_port_list "$PORTS_ARG"))
```

### Wait for Port Ready (Optional)
```bash
# Source: Standard polling pattern
wait_for_port() {
  local port="$1"
  local max_wait=5
  local waited=0

  while [[ $waited -lt $max_wait ]]; do
    if lsof -Pi ":$port" -sTCP:LISTEN -t >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
    ((waited++))
  done

  echo "WARNING: Port $port not ready after ${max_wait}s"
  return 1
}
```

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| SSH tunneling with bastion host | SSM port forwarding | 2019 (SSM feature launch) | No inbound ports needed, better security |
| Single connection limit | Multiple simultaneous connections | Oct 2020 (Agent 3.0.222.0) | Can forward many ports from one instance |
| Manual session tracking | Built-in session history | 2018 (Session Manager GA) | Audit trail for compliance |

**Deprecated/outdated:**
- **SSH ProxyCommand with SSM:** Still works but adds complexity; direct port forwarding simpler for this use case
- **session-manager-plugin 1.0-1.1:** Lacked port forwarding support; 1.2+ required (current is 1.2.x+)

## Open Questions

1. **Port forwarding connection latency**
   - What we know: Sessions need time to establish (anecdotal: 1-3 seconds)
   - What's unclear: Whether AWS provides guarantees or SLAs for connection establishment time
   - Recommendation: Add 2-second delay after backgrounding, optionally poll with wait_for_port()

2. **Maximum simultaneous sessions**
   - What we know: AWS documentation doesn't specify hard limit for port forwarding sessions
   - What's unclear: Practical limit before hitting SSM quota or instance resource constraints
   - Recommendation: Start conservative (5-10 ports), document if users report issues with more

3. **Port forwarding to remote hosts (bonus feature)**
   - What we know: `AWS-StartPortForwardingSessionToRemoteHost` exists for RDS/private host access
   - What's unclear: Whether this adds value for devbox use case (most services run on instance itself)
   - Recommendation: Defer to future enhancement; implement basic instance port forwarding first

4. **Handling macOS sleep/wake**
   - What we know: Network changes disconnect SSM sessions
   - What's unclear: Whether port forwarding auto-reconnects or requires manual restart
   - Recommendation: Document as known limitation; investigate auto-reconnect wrapper if users report friction

## Requirements Mapping

Linking research findings to phase requirements:

| Requirement | Research Finding | Implementation Approach |
|-------------|------------------|------------------------|
| PORT-01: Configure default ports | Standard pattern: space-delimited string in config.env | `FORWARD_PORTS="3000 8080"` in config.env.example |
| PORT-02: Specify additional ports at launch | Common CLI pattern: comma-separated --ports flag | Parse with IFS=',' into array, merge with defaults |
| PORT-03: Access forwarded ports on localhost | Core SSM capability with AWS-StartPortForwardingSession | Direct implementation, no additional research needed |
| PORT-04: Cleanup on disconnect | Standard trap EXIT pattern with PID array | Implement cleanup function, register trap handler |

## Sources

### Primary (HIGH confidence)
- [AWS Systems Manager - Start a session (Port Forwarding)](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html#sessions-start-port-forwarding) - Official AWS documentation
- [Port forwarding sessions support multiple simultaneous connections](https://aws.amazon.com/about-aws/whats-new/2020/10/port-forwarding-sessions-created-sessions-manager-support-multiple-simultaneous-connections/) - AWS announcement, Oct 2020
- [New – Port Forwarding Using AWS System Manager Session Manager](https://aws.amazon.com/blogs/aws/new-port-forwarding-using-aws-system-manager-sessions-manager/) - Official AWS blog

### Secondary (MEDIUM confidence)
- [How to check if port is in use on Linux](https://www.cyberciti.biz/faq/unix-linux-check-if-port-is-in-use-command/) - nixCraft, verified with official lsof documentation
- [Greg's Wiki - SignalTrap](https://mywiki.wooledge.org/SignalTrap) - Community-maintained bash patterns, widely referenced
- [Greg's Wiki - ProcessManagement](https://mywiki.wooledge.org/ProcessManagement) - Best practices for PID tracking

### Tertiary (LOW confidence, flagged for validation)
- [SSM Port Forwarding GitHub Issue #24](https://github.com/aws/session-manager-plugin/issues/24) - User request for multi-port in single session (confirms limitation)

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH - AWS documentation explicit about requirements and versions
- Architecture: HIGH - Trap/PID array pattern is industry standard, verified in multiple authoritative sources
- Pitfalls: MEDIUM-HIGH - Based on AWS documentation (logging limitation) and community reports (sleep/wake, race conditions)

**Research date:** 2026-02-20
**Valid until:** March 2026 (30 days, stable AWS feature)

**Ready for planning:** Yes - all requirements mappable to verified patterns, no blocking unknowns.
