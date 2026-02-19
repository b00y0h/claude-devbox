---
phase: 07-instance-management
plan: 02
subsystem: infra
tags: [aws, ec2, bash, ssm, bootstrap, termination]

# Dependency graph
requires:
  - phase: 07-01
    provides: show_instance_menu, list_devbox_instances, SELECTED_INSTANCE_ID/STATE/LABEL globals
  - phase: 04-ssm-connection
    provides: wait_for_ssm_agent, setup_lifecycle_traps, start_ssm_session
  - phase: 05-bootstrap
    provides: /var/lib/devbox/bootstrap-complete marker written by bootstrap.sh
provides:
  - Bootstrap completion detection via wait_for_bootstrap() polling SSM send-command
  - Instance termination with typed full-ID confirmation via terminate_instance()
  - Menu terminate option with sub-menu routing in show_instance_menu()
  - Fresh launch flow waits for bootstrap before connecting
affects: [06-documentation, any phase building on launch/connect flow]

# Tech tracking
tech-stack:
  added: []
  patterns:
    - SSM send-command polling pattern with aws ssm wait command-executed built-in waiter
    - Typed ID confirmation guard for destructive operations (full instance ID, not "yes")
    - Recursive menu refresh after destructive action (show_instance_menu calls itself)
    - Split status messages: "launched" before waiting, "ready" after bootstrap complete

key-files:
  created: []
  modified:
    - run-devbox.sh

key-decisions:
  - "SSM agent must be online before wait_for_bootstrap (send-command requires registered agent)"
  - "15s poll interval for bootstrap check to avoid SSM API throttling during 10-min bootstrap window"
  - "Typed full instance ID confirmation for termination (stronger than yes/no for destructive ops)"
  - "Terminate sub-menu recurses back to main menu via show_instance_menu() call after action"

patterns-established:
  - "Pattern: SSM send-command + wait command-executed + get-command-invocation for remote file checks"
  - "Pattern: typed-ID confirmation guard for irreversible AWS operations"
  - "Pattern: split launch messages (launched/ready) to communicate multi-step waiting to user"

# Metrics
duration: 2min
completed: 2026-02-19
---

# Phase 7 Plan 02: Instance Management - Bootstrap Wait and Termination Summary

**SSM send-command polling for bootstrap marker with typed-ID termination confirmation and fresh launch wait gate**

## Performance

- **Duration:** ~2 min
- **Started:** 2026-02-19T14:19:25Z
- **Completed:** 2026-02-19T14:20:45Z
- **Tasks:** 3
- **Files modified:** 1

## Accomplishments
- Added `wait_for_bootstrap()` using SSM Run Command to poll for `/var/lib/devbox/bootstrap-complete` marker with 15s intervals and 600s timeout
- Added `terminate_instance()` with typed full-instance-ID confirmation and clear permanent-data-loss warnings
- Updated `show_instance_menu()` to include "Terminate instance..." option with instance sub-menu and post-termination refresh
- Updated `main()` launch flow: `wait_for_ssm_agent` then `wait_for_bootstrap` before connecting, with split "Devbox launched" / "Devbox ready" messages

## Task Commits

Each task was committed atomically:

1. **Task 1: Add wait_for_bootstrap function** - `31de14a` (feat)
2. **Task 2: Add terminate_instance and update menu** - `dab09eb` (feat)
3. **Task 3: Wire bootstrap wait into launch flow** - `c41f111` (feat)

## Files Created/Modified
- `/workspace/run-devbox.sh` - Added wait_for_bootstrap, terminate_instance functions; updated show_instance_menu with terminate option and sub-menu; updated main() launch flow with bootstrap wait

## Decisions Made
- SSM agent must be online before `wait_for_bootstrap` can work - `send-command` requires a registered agent, so order is: `wait_for_ssm_agent` first, then `wait_for_bootstrap`
- 15s polling interval chosen to avoid API throttling during the ~10-minute bootstrap window (apt-get upgrade + Claude Code install)
- Typed full instance ID for termination confirmation rather than "yes/no" - stronger guard for irreversible data loss
- After termination success, menu recurses via `show_instance_menu` call to refresh the instance list with the terminated instance removed

## Deviations from Plan

None - plan executed exactly as written.

## Issues Encountered
None

## User Setup Required

None - no external service configuration required.

## Next Phase Readiness
- Phase 07 (Instance Management) is now complete with all planned features: discovery, menu, connect, resume, bootstrap wait, and termination
- Phase 06 (Documentation & Polish) can proceed to document the full launch flow including bootstrap wait behavior
- Running instances connect directly (no bootstrap wait); stopped instances resume via `resume_instance()` (no bootstrap wait); only fresh launches wait for bootstrap

---
*Phase: 07-instance-management*
*Completed: 2026-02-19*

## Self-Check: PASSED

- run-devbox.sh: FOUND
- 07-02-SUMMARY.md: FOUND
- wait_for_bootstrap() function: FOUND
- terminate_instance() function: FOUND
- Terminate instance menu option: FOUND
- Devbox launched message: FOUND
- Commit 31de14a (Task 1): FOUND
- Commit dab09eb (Task 2): FOUND
- Commit c41f111 (Task 3): FOUND
