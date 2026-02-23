---
phase: 13-idle-auto-shutdown
plan: 01
subsystem: idle-monitoring
tags: [infrastructure, configuration, monitoring, cost-optimization]
dependency_graph:
  requires: [config.env, config.env.example]
  provides: [IDLE_TIMEOUT_MINUTES, idle-monitor.sh, idle-detection-functions]
  affects: [auto-shutdown-system]
tech_stack:
  added: [flock, /proc/loadavg, w-command, awk-arithmetic]
  patterns: [singleton-enforcement, dual-metric-detection, sourceable-functions]
key_files:
  created: [idle-monitor.sh]
  modified: [config.env, config.env.example]
decisions:
  - "Use awk for decimal arithmetic instead of bc (Phase 11 pattern)"
  - "Move flock inside main guard to allow function sourcing"
  - "User-specific lock file path to support multi-user systems"
metrics:
  duration: 761
  completed: 2026-02-23
---

# Phase 13 Plan 01: Idle Monitoring Infrastructure Summary

**One-liner:** Configurable idle monitoring with flock singleton, dual-metric detection (terminal + CPU), and sourceable helper functions for auto-shutdown system

## What Was Built

Created the foundational idle monitoring infrastructure with:

1. **Configuration System**
   - Added `IDLE_TIMEOUT_MINUTES` to config.env.example with comprehensive documentation
   - Default timeout: 30 minutes
   - Set to 0 to disable auto-shutdown
   - Explains CPU-intensive task detection behavior

2. **Idle Monitor Script (idle-monitor.sh)**
   - Flock-based singleton enforcement (only one monitor instance per user)
   - Three core detection functions:
     - `get_idle_timeout_seconds`: Reads config, returns timeout in seconds
     - `is_cpu_busy`: Checks /proc/loadavg against 25% CPU capacity threshold
     - `get_min_idle_seconds`: Parses `w` command output for terminal idle time
   - Main loop placeholder for Plan 02 completion
   - Functions are sourceable for testing and reuse

3. **Technical Implementation**
   - Used awk for decimal arithmetic (bc-free, following Phase 11 decision)
   - Handles all `w` command idle time formats: "0.01s", "2:30" (MM:SS), "3:05m" (HH:MM), "2days"
   - User-specific lock file: `/tmp/devbox-idle-monitor-${USER}.lock`
   - Graceful handling when idle monitoring is disabled (IDLE_TIMEOUT_MINUTES=0)

## Tasks Completed

| Task | Description | Commit | Files Modified |
|------|-------------|--------|----------------|
| 1 | Add IDLE_TIMEOUT_MINUTES configuration | 7eb4591 | config.env.example |
| 2 | Create idle-monitor.sh script | 4676698 | idle-monitor.sh |
| 3 | Test idle detection functions | b03fe69 | idle-monitor.sh (bug fix) |

## Deviations from Plan

### Auto-fixed Issues

**1. [Rule 1 - Bug] Flock enforcement prevented function sourcing**
- **Found during:** Task 3 testing
- **Issue:** Flock `exec 200>` and `flock -n 200` were executing at script load time, preventing sourcing for testing
- **Fix:** Moved flock singleton enforcement inside the main execution guard (`if [[ "${BASH_SOURCE[0]}" == "${0}" ]]`)
- **Files modified:** idle-monitor.sh
- **Commit:** b03fe69

This was necessary because the plan specified functions should be testable when sourced, but the flock enforcement was blocking that capability.

## Technical Decisions

1. **Awk for decimal arithmetic**: Continued Phase 11 pattern of using awk instead of bc for better portability
2. **Flock inside main guard**: Allows functions to be sourced for testing while maintaining singleton when executed
3. **User-specific lock file**: Supports potential multi-user scenarios on same system
4. **CONFIG_FILE path**: Points to `/usr/local/bin/config.env` (copied during bootstrap, will be implemented in Plan 02)

## Verification Results

All verification criteria passed:

- ✓ config.env contains IDLE_TIMEOUT_MINUTES=30
- ✓ config.env.example contains IDLE_TIMEOUT_MINUTES with documentation
- ✓ idle-monitor.sh is executable and passes bash -n syntax check
- ✓ Flock prevents multiple monitor instances
- ✓ CPU load detection uses /proc/loadavg and nproc
- ✓ Terminal idle detection parses w command output
- ✓ All functions can be sourced and called without error

## Next Steps (Plan 02)

Plan 02 will complete the idle monitoring system:

- Implement main monitoring loop with idle tracking
- Add warning system using `wall` command (5 min before shutdown)
- Integrate IMDSv2 instance ID retrieval
- Add auto-stop functionality via AWS CLI
- Auto-start monitoring on session begin (via /etc/profile.d/)
- Bootstrap integration to copy config.env to /usr/local/bin/

## Integration Points

**Requires:**
- config.env with IDLE_TIMEOUT_MINUTES setting
- /proc/loadavg for CPU load monitoring
- `w` command for terminal idle detection
- flock for singleton enforcement

**Provides:**
- Idle timeout configuration (IDLE_TIMEOUT_MINUTES)
- idle-monitor.sh script with detection functions
- Foundation for auto-shutdown system

**Affects:**
- Auto-shutdown system (Plan 02)
- Session lifecycle management
- Cost optimization strategy

## Self-Check: PASSED

**Files created:**
- idle-monitor.sh: EXISTS ✓

**Files modified:**
- config.env: EXISTS, contains IDLE_TIMEOUT_MINUTES ✓
- config.env.example: EXISTS, contains IDLE_TIMEOUT_MINUTES with docs ✓

**Commits:**
- 7eb4591: EXISTS ✓
- 4676698: EXISTS ✓
- b03fe69: EXISTS ✓

**Function verification:**
- get_idle_timeout_seconds: Returns 1800 for 30 minutes ✓
- is_cpu_busy: Executes without error, checks CPU load ✓
- get_min_idle_seconds: Executes without error, returns 999999 (no users) ✓
- Singleton enforcement: Second instance correctly exits ✓

All files exist, all commits present, all functions operational.
