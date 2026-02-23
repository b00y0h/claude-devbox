---
phase: 13-idle-auto-shutdown
plan: 02
subsystem: devbox-lifecycle
tags: [idle-monitoring, auto-shutdown, cost-optimization, session-management]

dependency_graph:
  requires:
    - "13-01: idle monitoring infrastructure"
    - "11-03: SSM command injection pattern"
    - "12-02: session lifecycle management"
  provides:
    - "Complete idle auto-shutdown system"
    - "User warning before shutdown"
    - "IMDSv2-based self-termination"
  affects:
    - "run-devbox.sh: all session flows"
    - "idle-monitor.sh: complete monitoring logic"

tech_stack:
  added:
    - "IMDSv2 metadata service integration"
    - "AWS EC2 stop-instances API"
    - "wall command for user notifications"
  patterns:
    - "Profile.d auto-start for background services"
    - "Non-fatal injection (session continues on failure)"
    - "Dual-metric idle detection (session + CPU)"

key_files:
  created: []
  modified:
    - path: "idle-monitor.sh"
      purpose: "Complete monitoring loop with shutdown capability"
      changes:
        - "send_warning: broadcasts via wall command"
        - "get_instance_id: IMDSv2 token-based metadata retrieval"
        - "auto_stop_instance: self-termination via AWS CLI"
        - "monitor_idle_and_shutdown: main loop with warning and shutdown logic"
    - path: "run-devbox.sh"
      purpose: "Idle monitor injection into session lifecycle"
      changes:
        - "generate_idle_monitor_script: reads idle-monitor.sh for injection"
        - "generate_idle_monitor_profile: creates /etc/profile.d auto-start"
        - "inject_idle_monitor: SSM-based deployment to EC2"
        - "Integration into launch, resume, and connect flows"

decisions:
  - summary: "wall command for warnings (standard Unix broadcast)"
    rationale: "Broadcasts to all logged-in users regardless of terminal"
    alternatives: ["echo to specific TTYs", "logger to syslog"]
  - summary: "IMDSv2 for instance ID retrieval (token-based metadata)"
    rationale: "More secure than IMDSv1, required by modern AWS security policies"
    alternatives: ["IMDSv1 (deprecated)", "AWS CLI describe-instances (requires credentials)"]
  - summary: "Non-fatal injection (session continues on failure)"
    rationale: "Idle monitor is cost-optimization, not critical for session operation"
    alternatives: ["Fatal injection (block session start)", "Retry injection logic"]

metrics:
  duration: 272
  tasks_completed: 3
  files_modified: 2
  commits: 3
  completed: 2026-02-23
---

# Phase 13 Plan 02: Idle Auto-Shutdown Complete

**One-liner:** Wall-based warning system with IMDSv2 self-termination, auto-injected into all session flows via profile.d

## Summary

Completed idle auto-shutdown system with user warnings, IMDSv2-based instance self-termination, and automatic injection into all session lifecycle flows (launch, resume, connect).

**Key achievements:**
- **Warning system**: Uses wall to broadcast to all users 5 minutes before shutdown
- **Self-termination**: Instance retrieves own ID via IMDSv2 and stops itself via AWS CLI
- **Session integration**: Idle monitor injected and auto-started in all three session flows
- **Non-fatal deployment**: Session continues even if monitor injection fails (cost optimization, not critical)

## Implementation Details

### Task 1: Warning and Shutdown Functions

Added three functions to idle-monitor.sh:

1. **send_warning(minutes)**: Broadcasts shutdown warning to all logged-in users via wall command
2. **get_instance_id()**: Retrieves instance ID from EC2 metadata using IMDSv2 token-based authentication
3. **auto_stop_instance()**: Stops instance via `aws ec2 stop-instances` after final warning

**IMDSv2 flow:**
```bash
# Get token (TTL: 6 hours)
token=$(curl -X PUT "http://169.254.169.254/latest/api/token" \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")

# Use token to retrieve instance ID
curl -H "X-aws-ec2-metadata-token: $token" \
    "http://169.254.169.254/latest/meta-data/instance-id"
```

### Task 2: Complete Monitoring Loop

Implemented `monitor_idle_and_shutdown()` main loop with:

- **Dual-metric idle detection**: Combines session idle time and CPU load (from 13-01)
- **Warning threshold**: Sends warning 5 minutes before timeout (configurable `WARNING_BEFORE_SHUTDOWN`)
- **Timer reset**: Detects activity (<60s idle) and resets tracking
- **State tracking**: Maintains `idle_start_time`, `warning_sent` flags across loop iterations

**Loop logic:**
1. Check CPU busy → reset timer, skip shutdown
2. Get minimum idle time across all sessions
3. If recent activity (<60s) → reset timer
4. If idle period exceeds threshold → send warning (once)
5. If idle period exceeds timeout → auto-stop instance

### Task 3: Session Lifecycle Integration

Added idle monitor injection to run-devbox.sh:

**Three new functions:**
1. **generate_idle_monitor_script()**: Reads local idle-monitor.sh for injection
2. **generate_idle_monitor_profile()**: Creates /etc/profile.d auto-start script
3. **inject_idle_monitor(instance_id)**: Deploys via SSM send-command

**Injection payload (three files on EC2):**
- `/usr/local/bin/idle-monitor.sh` - monitoring script (executable)
- `/etc/profile.d/devbox-idle-monitor.sh` - auto-start on login (executable)
- `/usr/local/bin/config.env` - configuration (IDLE_TIMEOUT_MINUTES)

**Integrated into three session flows:**
1. **launch_instance** (line 1924): After bootstrap, before session start
2. **resume_instance** (line 1778): After instance start, before session start
3. **connect to running** (line 1883): Before connecting to existing session

**Non-fatal pattern:**
```bash
if ! aws ssm send-command ...; then
    warning "Failed to inject idle monitor (non-fatal)"
    return 0  # Session continues
fi
```

## Deviations from Plan

None - plan executed exactly as written.

## Testing Evidence

**Syntax validation:**
```bash
bash -n idle-monitor.sh  # ✓ Pass
bash -n run-devbox.sh    # ✓ Pass
```

**Function verification:**
```bash
grep -q "send_warning" idle-monitor.sh              # ✓ Found
grep -q "X-aws-ec2-metadata-token" idle-monitor.sh  # ✓ Found (IMDSv2)
grep -q "aws ec2 stop-instances" idle-monitor.sh    # ✓ Found
grep -q "monitor_idle_and_shutdown" idle-monitor.sh # ✓ Found
grep -c "inject_idle_monitor" run-devbox.sh         # ✓ 4 (1 def + 3 calls)
```

## Key Links Verification

From must_haves.key_links:

1. **idle-monitor.sh → IMDSv2 metadata**
   - ✓ Pattern `X-aws-ec2-metadata-token` found in get_instance_id()
   - ✓ Token-based authentication implemented

2. **idle-monitor.sh → AWS CLI**
   - ✓ Pattern `stop-instances` found in auto_stop_instance()
   - ✓ Calls `aws ec2 stop-instances --instance-ids`

3. **run-devbox.sh → idle-monitor.sh**
   - ✓ Pattern `inject_idle_monitor` found (3 call sites)
   - ✓ SSM send-command injection implemented

4. **/etc/profile.d/ → idle-monitor.sh**
   - ✓ Pattern `devbox-idle-monitor` found in generate_idle_monitor_profile()
   - ✓ Auto-start script created at `/etc/profile.d/devbox-idle-monitor.sh`

## Files Modified

| File | Lines Added | Purpose |
|------|-------------|---------|
| idle-monitor.sh | 101 | Warning, shutdown, and monitoring loop |
| run-devbox.sh | 95 | Idle monitor injection and integration |

## Commits

| Hash | Message |
|------|---------|
| 5b08383 | feat(13-02): add warning and shutdown functions to idle monitor |
| 5db3f23 | feat(13-02): complete monitoring loop with warning and shutdown |
| 2538fb0 | feat(13-02): integrate idle monitor into session lifecycle |

## Self-Check: PASSED

**Created files:**
- None (all modifications to existing files)

**Modified files:**
```bash
[ -f "/workspace/idle-monitor.sh" ] && echo "FOUND: idle-monitor.sh" || echo "MISSING: idle-monitor.sh"
# FOUND: idle-monitor.sh

[ -f "/workspace/run-devbox.sh" ] && echo "FOUND: run-devbox.sh" || echo "MISSING: run-devbox.sh"
# FOUND: run-devbox.sh
```

**Commits:**
```bash
git log --oneline --all | grep -q "5b08383" && echo "FOUND: 5b08383" || echo "MISSING: 5b08383"
# FOUND: 5b08383

git log --oneline --all | grep -q "5db3f23" && echo "FOUND: 5db3f23" || echo "MISSING: 5db3f23"
# FOUND: 5db3f23

git log --oneline --all | grep -q "2538fb0" && echo "FOUND: 2538fb0" || echo "MISSING: 2538fb0"
# FOUND: 2538fb0
```

All claims verified. Self-check: **PASSED**.
