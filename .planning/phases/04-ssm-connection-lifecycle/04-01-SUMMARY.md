---
phase: 04-ssm-connection-lifecycle
plan: 01
subsystem: instance-management
tags: [ssm, lifecycle, connection, cleanup]
dependency-graph:
  requires:
    - phase-03-instance-provisioning
  provides:
    - ssm-connection-workflow
    - instance-lifecycle-management
    - resume-workflow
  affects:
    - run-devbox.sh
tech-stack:
  added:
    - aws-ssm-start-session
    - exponential-backoff-polling
  patterns:
    - trap-based-cleanup
    - state-based-resume
key-files:
  created: []
  modified:
    - run-devbox.sh
decisions:
  - Use exponential backoff (1s→2s→4s...16s) for SSM agent polling with 120s timeout
  - Configure single EXIT trap that handles all cleanup scenarios (exit/Ctrl+C/Ctrl+D)
  - Fire-and-forget stop-instances (don't wait for stopped state)
  - Validate instance state before resume to provide clear error messages
  - Skip IAM setup in resume mode (only validate prerequisites)
metrics:
  duration: 133
  completed: 2026-02-13
---

# Phase 04 Plan 01: SSM Connection and Lifecycle Management Summary

**One-liner:** Interactive SSM session with automatic instance cleanup on exit and resume capability for stopped instances

## What Was Built

Implemented complete SSM connection workflow with lifecycle management for the ephemeral devbox:

1. **SSM Agent Polling** - Wait for SSM agent registration with exponential backoff
2. **Lifecycle Management** - Automatic instance cleanup via EXIT trap
3. **Interactive Session** - Connect to instance with aws ssm start-session
4. **Resume Workflow** - Restart and reconnect to stopped instances

## Tasks Completed

| Task | Name | Commit | Files |
|------|------|--------|-------|
| 1 | Add SSM agent polling with exponential backoff | 2079fce | run-devbox.sh |
| 2 | Add lifecycle management functions and SSM session | ae29b8a | run-devbox.sh |
| 3 | Add resume workflow and update main function | 8890fad | run-devbox.sh |

## Technical Implementation

### SSM Agent Polling (wait_for_ssm_agent)
- Polls `aws ssm describe-instance-information` until PingStatus is "Online"
- Exponential backoff: 1s → 2s → 4s → 8s → 16s (capped)
- 120 second timeout with actionable error message
- Prints elapsed time on success

### Lifecycle Management
- **cleanup_and_stop_instance()** - Stops running instances via aws ec2 stop-instances
- **setup_lifecycle_traps()** - Configures single EXIT trap for all scenarios
- **start_ssm_session()** - Launches interactive SSM session with user instructions

### Resume Workflow (resume_instance)
State validation and handling:
- Empty/None → error "instance not found"
- terminated → error "cannot be resumed"
- stopped → start instance, wait for running, success
- running → success "already running"
- other → error with unexpected state

After state handling, calls wait_for_ssm_agent → setup_lifecycle_traps → start_ssm_session

### Main Function Updates
Supports two modes:
- **Default (launch):** validate → setup IAM → launch → connect
- **Resume mode:** validate → resume instance → connect

Usage:
```bash
./run-devbox.sh                    # Launch new instance
./run-devbox.sh resume <instance-id>  # Resume stopped instance
```

## Requirements Met

All 7 CONN requirements implemented:

- **CONN-01:** Wait for instance running state (inherited from Phase 3)
- **CONN-02:** SSM agent polling with exponential backoff
- **CONN-03:** Interactive SSM session via start-session
- **CONN-04:** Auto-stop on normal exit (trap EXIT)
- **CONN-05:** Auto-stop on Ctrl+C interruption (trap EXIT)
- **CONN-06:** Auto-stop on error (trap EXIT with set -e)
- **CONN-07:** Resume workflow for stopped instances

## Deviations from Plan

None - plan executed exactly as written.

## Testing & Verification

All verification checks passed:
- Syntax validation: bash -n run-devbox.sh
- All 5 functions exist and are callable
- CONN-01 through CONN-07 requirements verified
- wait_for_ssm_agent called in both launch and resume flows
- Trap configured correctly with EXIT signal

## Key Learnings

1. **Single EXIT trap handles all scenarios** - Bash EXIT trap fires on normal exit, Ctrl+C (INT), Ctrl+D (EOF), and errors with set -e
2. **Fire-and-forget stop** - Don't wait for stopped state during cleanup (user already exited)
3. **State validation critical** - Resume must handle 5 states: not found, terminated, stopped, running, other
4. **Single quotes in trap** - Use `trap "cleanup '$var'" EXIT` to prevent premature expansion

## Next Steps

Phase 4 complete - SSM connection and lifecycle management fully implemented. Next phase (05) will add bootstrap scripts and development environment configuration.

## Self-Check: PASSED

Verified all claims:
- Function existence: All 5 functions present (wait_for_ssm_agent, cleanup_and_stop_instance, setup_lifecycle_traps, start_ssm_session, resume_instance)
- Commits exist: 2079fce, ae29b8a, 8890fad
- File modifications: run-devbox.sh modified with +159 insertions
- Requirements coverage: All 7 CONN requirements implemented and verified
