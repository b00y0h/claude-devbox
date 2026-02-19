---
phase: 07-instance-management
plan: 01
subsystem: infra
tags: [aws, ec2, bash, ssm, interactive-menu]

# Dependency graph
requires:
  - phase: 04-ssm-connection
    provides: resume_instance, wait_for_ssm_agent, setup_lifecycle_traps, start_ssm_session
  - phase: 05-bootstrap
    provides: created-by=devbox tag on instances
provides:
  - Instance discovery via list_devbox_instances() querying EC2 by tag
  - Interactive numbered bash select menu via show_instance_menu()
  - Auto-detect flow in main() replacing always-launch behavior
affects: [07-02, any phase adding new instance management actions]

# Tech tracking
tech-stack:
  added: []
  patterns:
    - bash select for interactive numbered menus with PS3 prompt
    - JMESPath tag extraction with None-guard for missing tags
    - Parallel arrays for menu option data (ids, labels, states)
    - Return-code routing: 0=selected, 1=launch-new, exit 0=quit

key-files:
  created: []
  modified:
    - run-devbox.sh

key-decisions:
  - "Use return code from show_instance_menu to decide launch vs connect (0=selected, 1=no-instances/launch-new)"
  - "Set globals SELECTED_INSTANCE_ID/STATE/LABEL inside select loop for main() routing"
  - "Change main() default mode from launch to auto to trigger discovery flow"
  - "Truncate LaunchTime at T for date-only display in menu labels"

patterns-established:
  - "Pattern: bash select menu with parallel arrays (ids, labels, states) for EC2 instance choice"
  - "Pattern: list_devbox_instances returns empty on no matches, callers check array length"

# Metrics
duration: 2min
completed: 2026-02-19
---

# Phase 7 Plan 01: Instance Management - Discovery and Menu Summary

**bash select menu over EC2 instances tagged created-by=devbox, routing to connect/resume/launch based on state and user choice**

## Performance

- **Duration:** ~2 min
- **Started:** 2026-02-19T14:16:04Z
- **Completed:** 2026-02-19T14:17:39Z
- **Tasks:** 3
- **Files modified:** 1

## Accomplishments
- Added `list_devbox_instances()` querying AWS EC2 for devbox instances by tag, filtered to running/stopped states
- Added `show_instance_menu()` presenting a numbered bash select menu with Connect/Launch new/Quit options
- Updated `main()` to auto-detect existing instances and route to connect, resume, or launch based on selection

## Task Commits

Each task was committed atomically:

1. **Task 1: Add list_devbox_instances function** - `6334a17` (feat)
2. **Task 2: Add show_instance_menu function** - `d12b891` (feat)
3. **Task 3: Update main() to use instance menu** - `fb47952` (feat)

## Files Created/Modified
- `/workspace/run-devbox.sh` - Added list_devbox_instances, show_instance_menu functions; updated main() routing

## Decisions Made
- Use return codes from `show_instance_menu` (0=instance selected, 1=no instances or launch new) to drive main() flow — cleaner than globals for the top-level decision
- Set three globals (SELECTED_INSTANCE_ID, SELECTED_INSTANCE_STATE, SELECTED_INSTANCE_LABEL) inside select loop so main() has full context for routing and display
- Change default mode from "launch" to "auto" — reflects that the script now auto-detects before launching
- Truncate LaunchTime at T for date-only labels — timestamps are noisy in menu display

## Deviations from Plan

None - plan executed exactly as written.

## Issues Encountered
None

## User Setup Required

None - no external service configuration required.

## Next Phase Readiness
- Instance discovery and selection menu is ready
- Phase 07-02 can add terminate action and bootstrap wait to build on this menu foundation
- Running instances connect directly via SSM; stopped instances route through existing resume_instance()

---
*Phase: 07-instance-management*
*Completed: 2026-02-19*

## Self-Check: PASSED

- run-devbox.sh: FOUND
- 07-01-SUMMARY.md: FOUND
- list_devbox_instances() function: FOUND
- show_instance_menu() function: FOUND
- mode=auto default in main(): FOUND
- Commit 6334a17 (Task 1): FOUND
- Commit d12b891 (Task 2): FOUND
- Commit fb47952 (Task 3): FOUND
