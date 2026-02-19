---
phase: 09-instance-naming
plan: 01
subsystem: infra
tags: [ec2, naming, aws, bash, tagging]

# Dependency graph
requires:
  - phase: 05-bootstrap-configuration
    provides: validate_config() function and SCRIPT_DIR variable established in run-devbox.sh
provides:
  - build_instance_name() function constructing devbox-OWNER-PROJECT composite names
  - launch_instance() wired to auto-generate names when INSTANCE_NAME not set
  - config.env.example documenting auto-naming format with override instructions
affects: [future-phases, aws-console-visibility, multi-user-environments]

# Tech tracking
tech-stack:
  added: []
  patterns: [sanitize-lowercase-hyphen, owner-project-composite-naming, config-override-with-auto-fallback]

key-files:
  created: []
  modified:
    - run-devbox.sh
    - config.env.example

key-decisions:
  - "Use OWNER env var falling back to $USER for owner identity - no required config"
  - "Sanitize owner and project_folder: lowercase, non-alphanumeric to hyphen, trim leading/trailing hyphens"
  - "Use inline command substitution ${INSTANCE_NAME:-$(build_instance_name)} to preserve override and auto-generate"
  - "Place build_instance_name() after validate_config() for logical grouping before IAM/launch functions"

patterns-established:
  - "Auto-naming with override: config var takes precedence, function provides default via :- expansion"
  - "Sanitization: tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//' for safe AWS tag values"

# Metrics
duration: 3min
completed: 2026-02-19
---

# Phase 9 Plan 01: Instance Naming Summary

**Composite instance name auto-generation (devbox-OWNER-PROJECT format) using $USER/$OWNER and SCRIPT_DIR basename with sanitization, preserving INSTANCE_NAME config override**

## Performance

- **Duration:** ~3 min
- **Started:** 2026-02-19T18:49:08Z
- **Completed:** 2026-02-19T18:52:00Z
- **Tasks:** 2
- **Files modified:** 2

## Accomplishments
- Added `build_instance_name()` function that constructs `devbox-<owner>-<project_folder>` names with sanitization
- Modified `launch_instance()` to call `build_instance_name()` as default when INSTANCE_NAME is not set
- Updated `config.env.example` to document auto-naming behavior, removing the static `devbox` default

## Task Commits

Each task was committed atomically:

1. **Task 1: Add build_instance_name() helper and modify launch_instance()** - `bef5bad` (feat)
2. **Task 2: Update config.env.example documentation** - `72a3909` (docs)

## Files Created/Modified
- `run-devbox.sh` - Added `build_instance_name()` after `validate_config()`, modified `launch_instance()` line 820
- `config.env.example` - Replaced active `INSTANCE_NAME=devbox` with commented override and auto-naming documentation

## Decisions Made
- Used `${OWNER:-$USER}` for zero-config owner detection: works without any configuration, improves with OWNER set
- Used `basename "${SCRIPT_DIR}"` for project folder: reads directory where script lives, not cwd
- Inline command substitution `${INSTANCE_NAME:-$(build_instance_name)}` rather than two-step assignment: cleaner and matches existing script patterns
- Sanitization strips non-alphanumeric chars to hyphens: handles email addresses (alice@company.com -> alice-company-com) safely for AWS Name tags

## Deviations from Plan

None - plan executed exactly as written.

## Issues Encountered
None.

## User Setup Required
None - no external service configuration required.

## Next Phase Readiness
- Phase 9 plan 01 complete; instances launched without INSTANCE_NAME will now show `devbox-<owner>-<project>` in AWS console Name column
- No blockers or concerns for remaining phase 9 plans (if any)

---
*Phase: 09-instance-naming*
*Completed: 2026-02-19*
