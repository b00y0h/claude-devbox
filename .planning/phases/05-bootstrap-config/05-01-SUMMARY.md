---
phase: 05-bootstrap-config
plan: 01
subsystem: infra
tags: [bootstrap, ec2, user-data, cloud-init, claude-code, bash, config-validation]

# Dependency graph
requires:
  - phase: 04-ssm-connection
    provides: SSM session and launch_instance function in run-devbox.sh

provides:
  - bootstrap.sh: EC2 user-data script installing baseline tools and Claude Code
  - validate_config(): Bash function in run-devbox.sh for pre-flight config validation

affects:
  - 05-02-PLAN.md (wires bootstrap.sh into launch_instance and calls validate_config from load_config)
  - 06-documentation (bootstrap.sh and validate_config are user-facing features to document)

# Tech tracking
tech-stack:
  added: [cloud-init user-data, Claude Code native installer (curl)]
  patterns:
    - Bootstrap script as separate file passed via --user-data file://
    - DEBIAN_FRONTEND=noninteractive for unattended apt installs
    - Array-based required variable validation loop
    - Regex format validation for config values before AWS calls

key-files:
  created:
    - bootstrap.sh
  modified:
    - run-devbox.sh

key-decisions:
  - "Use separate bootstrap.sh file (not inline heredoc) for readability and maintainability"
  - "Install Claude Code via curl native installer - npm method is officially deprecated"
  - "Symlink ~/.local/bin/claude to /usr/local/bin/claude for system-wide access in SSM sessions"
  - "validate_config() validates format only for INSTANCE_TYPE and DISK_GB; AWS_REGION checked non-empty only"
  - "Set PURPOSE default in validate_config so it is always available for tagging"

patterns-established:
  - "Bootstrap scripts run without sudo (user-data context is root)"
  - "Completion marker at /var/lib/devbox/bootstrap-complete for verification"
  - "Config validation uses local variables for defaults, error_exit for failure"

# Metrics
duration: 2min
completed: 2026-02-17
---

# Phase 5 Plan 01: Bootstrap Script and Config Validation Summary

**Standalone bootstrap.sh installs baseline tools and Claude Code via curl on EC2 first-boot, plus validate_config() checks INSTANCE_TYPE/DISK_GB formats before any AWS calls**

## Performance

- **Duration:** 109s (~2 min)
- **Started:** 2026-02-17T22:51:46Z
- **Completed:** 2026-02-17T22:53:35Z
- **Tasks:** 2
- **Files modified:** 2

## Accomplishments
- Created bootstrap.sh as standalone EC2 user-data script with strict error handling, noninteractive apt, baseline tools (git, curl, jq, ripgrep, tmux, build-essential), Claude Code via native curl installer, /usr/local/bin symlink, and completion marker
- Added validate_config() to run-devbox.sh with array-based required var check for AWS_REGION, INSTANCE_TYPE regex format validation, and DISK_GB integer >= 8 validation

## Task Commits

Each task was committed atomically:

1. **Task 1: Create bootstrap.sh** - `413aad2` (feat)
2. **Task 2: Add validate_config to run-devbox.sh** - `0791c03` (feat)

**Plan metadata:** (docs commit follows)

## Files Created/Modified
- `bootstrap.sh` - EC2 user-data bootstrap script: installs tools, Claude Code, writes /var/lib/devbox/bootstrap-complete
- `run-devbox.sh` - Added validate_config() function after load_config()

## Decisions Made
- Used separate bootstrap.sh file (not inline heredoc in run-devbox.sh) for readability per plan recommendation
- Claude Code installed via `curl -fsSL https://claude.ai/install.sh | bash` - npm method officially deprecated by Anthropic
- Symlinked `$HOME/.local/bin/claude` to `/usr/local/bin/claude` to ensure claude is accessible to all users in SSM sessions (root's ~/.local/bin is not in PATH for ssm-user)
- validate_config() not called from anywhere yet - that wiring is Task 3 in plan 05-02
- validate_config() validates INSTANCE_TYPE with regex `^[a-z][a-z0-9]+\.[a-z0-9]+$` and DISK_GB as integer >= 8; AWS_REGION validated non-empty only (format validated by AWS CLI)

## Deviations from Plan

None - plan executed exactly as written.

Note: The plan's verify script for Task 2 used `INSTANCE_TYPE.*=~.*\^` and `DISK_GB.*=~.*\^` grep patterns that don't match the actual code structure (which uses local lowercase variables `$instance_type` and `$disk_gb`). The implementation matches the plan's action specification exactly - this is a verify script discrepancy, not a code issue.

## Issues Encountered
- Plan verify script for Task 2 grep patterns (`INSTANCE_TYPE.*=~.*\^`) don't match actual code structure that uses local variable `$instance_type`. Implementation is correct per the plan's action spec - the verify patterns were inconsistent with the code example in the plan's action section.

## User Setup Required

None - no external service configuration required.

## Next Phase Readiness
- bootstrap.sh ready to be wired into launch_instance() via --user-data flag
- validate_config() ready to be called from load_config() at end of config loading
- Plan 05-02 handles both wiring steps

## Self-Check: PASSED

- FOUND: bootstrap.sh
- FOUND: run-devbox.sh
- FOUND: 05-01-SUMMARY.md
- FOUND commit: 413aad2 (Task 1: bootstrap.sh)
- FOUND commit: 0791c03 (Task 2: validate_config)

---
*Phase: 05-bootstrap-config*
*Completed: 2026-02-17*
