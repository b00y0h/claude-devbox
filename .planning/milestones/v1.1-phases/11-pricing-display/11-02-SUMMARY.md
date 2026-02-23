---
phase: 11-pricing-display
plan: 02
subsystem: pricing
tags: [cost-tracking, session-management, user-experience]
dependency_graph:
  requires:
    - phase: 11-01
      provides: get_instance_price function for hourly rate lookup
  provides:
    - Session state tracking with start time and instance metadata
    - Session cost calculation based on duration and hourly rate
    - End-of-session summary with cost display
    - Session history logging to ~/.devbox/session-history.log
  affects: [11-03, future-pricing-features]
tech_stack:
  added: []
  patterns: [session-state-file, atomic-log-append, human-readable-duration]
key_files:
  created: []
  modified: [run-devbox.sh]
decisions:
  - "Session state stored in key=value format for easy shell sourcing"
  - "Duration formatted as 'Xh Ym' for readability (not raw seconds)"
  - "Session history log uses pipe-delimited format for parsing"
  - "Session state file cleaned up after summary display"
metrics:
  duration: 327
  tasks: 4
  commits: 4
  files_modified: 1
  completed: 2026-02-20
---

# Phase 11 Plan 02: Session Tracking and Cost Summary

**Session-based cost tracking with end-of-session summary showing instance details, duration, and calculated cost**

## Performance

- **Duration:** 5m 27s
- **Started:** 2026-02-20T15:08:56Z
- **Completed:** 2026-02-20T15:14:23Z
- **Tasks:** 4
- **Files modified:** 1

## What Was Built

Added comprehensive session tracking to capture, calculate, and display session costs:

1. **Session State Tracking** (`init_session_state`, `load_session_state`)
   - Records session start time, instance metadata (ID, type, name, region)
   - Stores hourly rate from pricing lookup
   - State file: `~/.devbox/session-state` (key=value format)
   - Initialized on instance launch and resume

2. **Duration and Cost Calculation** (`format_duration`, `calculate_session_cost`)
   - Human-readable duration: "2h 15m", "45m", "<1m"
   - Cost calculation: duration (hours) × hourly rate
   - Uses awk for decimal arithmetic (universally available)
   - Handles "unknown" pricing gracefully

3. **Session Summary Display** (`show_session_summary`)
   - Shows at end of session (when user exits)
   - Displays: instance name, ID, type, region, start/end times, duration, cost
   - Format:
     ```
     ============================================
       SESSION SUMMARY
     ============================================
       Instance:   devbox-test (i-test123)
       Type:       t3.medium
       Region:     us-east-1
       Started:    2026-02-20 12:55:00 UTC
       Ended:      2026-02-20 15:10:00 UTC
       Duration:   2h 15m
       Cost:       $0.09
     ============================================
     ```

4. **Session History Logging**
   - Appends record to `~/.devbox/session-history.log`
   - Format: `ISO-timestamp|instance_id|type|region|name|duration_seconds|cost`
   - Atomic append operation (safe for concurrent sessions)

5. **Lifecycle Integration**
   - `launch_instance`: Initialize session state after instance running
   - `resume_instance`: Initialize session state with fetched instance metadata
   - `cleanup_and_stop_instance`: Display summary before stopping instance

## Task Commits

Each task was committed atomically:

1. **Task 1: Add session state tracking** - `b223407` (feat)
2. **Task 2: Add duration formatting and cost calculation** - `4c396ec` (feat)
3. **Task 3: Add session summary display and logging** - `a518fe6` (feat)
4. **Task 4: Integrate session tracking into lifecycle** - `33dbe6e` (feat)

## Files Created/Modified

- `run-devbox.sh` - Added session tracking constants, 6 new functions, lifecycle integration

## Accomplishments

- Users now see what their session cost when they disconnect
- Session history persisted for future cost analysis
- Duration displayed in human-friendly format (not raw seconds)
- Cost calculated accurately using awk decimal arithmetic
- Works for both new launches and resumed instances

## Decisions Made

- **Session state format:** Simple key=value format allows shell sourcing with `source` command
- **Duration formatting:** "Xh Ym" format more readable than "X hours, Y minutes" or raw seconds
- **Log format:** Pipe-delimited for easy parsing with awk/cut (more stable than CSV with potential commas in names)
- **State cleanup:** Remove session state file after summary to prevent stale data on next session

## Deviations from Plan

None - plan executed exactly as written.

## Issues Encountered

None - all functions worked as specified on first implementation.

## Verification Results

**Function Testing:**
- ✅ `init_session_state` creates session state file with all metadata
- ✅ `load_session_state` restores variables from session state file
- ✅ `format_duration` correctly formats 8100s as "2h 15m", 2700s as "45m", 30s as "<1m"
- ✅ `calculate_session_cost` calculates 1 hour at $0.0416/hr = $0.04
- ✅ `calculate_session_cost` handles "unknown" pricing gracefully
- ✅ `show_session_summary` displays all required fields in correct format
- ✅ Session log appends with correct pipe-delimited format
- ✅ Session state file cleaned up after summary

**Integration Testing:**
- ✅ Bash syntax check passed
- ✅ Session state initialized in launch flow
- ✅ Session state initialized in resume flow with instance metadata fetch
- ✅ Summary displayed before instance stop in cleanup flow

## User Setup Required

None - no external service configuration required.

## Next Phase Readiness

- Session cost tracking complete and integrated
- Session history log ready for future cost reporting features (e.g., `devbox costs` command)
- Foundation ready for idle timeout monitoring (Phase 12) which will also call cleanup_and_stop_instance

## Self-Check

Verifying all claims in this summary:

**Files created/modified:**
```bash
[ -f "/workspace/run-devbox.sh" ] && echo "✅ run-devbox.sh exists"
grep -q "init_session_state" /workspace/run-devbox.sh && echo "✅ contains init_session_state"
grep -q "load_session_state" /workspace/run-devbox.sh && echo "✅ contains load_session_state"
grep -q "format_duration" /workspace/run-devbox.sh && echo "✅ contains format_duration"
grep -q "calculate_session_cost" /workspace/run-devbox.sh && echo "✅ contains calculate_session_cost"
grep -q "show_session_summary" /workspace/run-devbox.sh && echo "✅ contains show_session_summary"
```

**Commits:**
```bash
git log --oneline | grep -q "b223407.*feat(11-02): add session state tracking" && echo "✅ b223407"
git log --oneline | grep -q "4c396ec.*feat(11-02): add duration formatting" && echo "✅ 4c396ec"
git log --oneline | grep -q "a518fe6.*feat(11-02): add session summary" && echo "✅ a518fe6"
git log --oneline | grep -q "33dbe6e.*feat(11-02): integrate session tracking" && echo "✅ 33dbe6e"
```

## Self-Check: PASSED

All files, commits, and functionality verified.

---
*Phase: 11-pricing-display*
*Plan: 02*
*Completed: 2026-02-20*
