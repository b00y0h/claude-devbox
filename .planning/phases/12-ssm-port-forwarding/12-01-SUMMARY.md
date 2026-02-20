---
phase: 12-ssm-port-forwarding
plan: 01
subsystem: configuration
tags: [port-forwarding, validation, configuration, cli]
dependency_graph:
  requires: [config-loading, prerequisite-validation]
  provides: [port-configuration, port-validation, port-availability-check]
  affects: [run-devbox-main, config-env]
tech_stack:
  added: [lsof-port-checking]
  patterns: [cli-flag-parsing, port-validation, config-merging]
key_files:
  created: []
  modified: [config.env.example, run-devbox.sh]
decisions:
  - Use lsof for port availability checking (standard Linux tool)
  - Support both comma and space-separated port lists for flexibility
  - Merge config ports and CLI ports (CLI extends config)
  - Validate ports early in main() after prerequisites
  - Store validated ports in global FORWARD_PORTS_ARRAY
metrics:
  duration_seconds: 154
  tasks_completed: 3
  files_modified: 2
  completed_date: 2026-02-20
---

# Phase 12 Plan 01: Port Forwarding Configuration and Validation Summary

**One-liner:** Port forwarding infrastructure with config variable, CLI flag parsing, and validation functions (port range check and availability detection via lsof).

## Objective

Add port forwarding configuration and validation infrastructure to enable users to configure default ports and specify additional ports at runtime with robust validation.

## Tasks Completed

| Task | Name | Commit | Files |
|------|------|--------|-------|
| 1 | Add FORWARD_PORTS configuration | 8e9ea1a | config.env.example |
| 2 | Add port validation functions | 230f6af | run-devbox.sh |
| 3 | Add --ports CLI flag parsing | 760df36 | run-devbox.sh |

## Implementation Details

### Task 1: FORWARD_PORTS Configuration
- Added FORWARD_PORTS variable to config.env.example
- Documented usage with examples (space-separated port list)
- Placed after PURPOSE variable to group optional features
- Supports extension via --ports flag at runtime

### Task 2: Port Validation Functions
Added three helper functions to run-devbox.sh:

1. **validate_port_number()** - Validates single port is numeric and in range 1-65535
2. **check_port_available()** - Uses lsof to detect if local port already in use
3. **parse_port_list()** - Parses comma or space-separated ports, validates all

Functions placed after format_duration() and before calculate_session_cost().

### Task 3: CLI Flag and Configuration
- Added --ports flag parsing at start of main() before mode parsing
- Created configure_port_forwarding() function that:
  - Merges FORWARD_PORTS from config with CLI --ports
  - Validates all ports using parse_port_list()
  - Checks port availability using check_port_available()
  - Populates FORWARD_PORTS_ARRAY global for later use
- Declared FORWARD_PORTS_ARRAY global near top of script
- Called configure_port_forwarding() after validate_prerequisites

## Verification Results

All verification tests passed:

1. ✅ config.env.example contains FORWARD_PORTS with documentation
2. ✅ run-devbox.sh passes bash -n syntax check
3. ✅ Port validation correctly rejects:
   - Port 0 (below valid range)
   - Port 70000 (above valid range)
   - Port "abc" (non-numeric)
4. ✅ Port validation accepts port 3000 (valid)
5. ✅ Port parsing handles comma format: "3000,8080" → "3000 8080"
6. ✅ Port parsing handles space format: "3000 8080" → "3000 8080"

## Deviations from Plan

None - plan executed exactly as written.

## Key Decisions

1. **lsof for port checking**: Used lsof with `-Pi ":$port" -sTCP:LISTEN -t` to detect port conflicts. Standard Linux tool, reliable detection.

2. **Flexible port format**: Support both comma and space-separated formats for user convenience (e.g., "3000,8080" or "3000 8080").

3. **Config + CLI merge**: CLI --ports extends (not replaces) config FORWARD_PORTS, allowing both default ports and ad-hoc additions.

4. **Early validation**: Port validation happens after prerequisites but before VPC selection, failing fast if ports invalid or unavailable.

5. **Global array storage**: FORWARD_PORTS_ARRAY stores validated, available ports for use by SSM forwarding logic in future plans.

## Success Criteria Met

- ✅ FORWARD_PORTS variable documented in config.env.example
- ✅ Port validation functions validate numeric range 1-65535
- ✅ Port availability check uses lsof to detect conflicts
- ✅ --ports flag parses and merges with config
- ✅ FORWARD_PORTS_ARRAY global contains validated, available ports

## Next Steps

Plan 02 will implement the actual SSM port forwarding logic using the validated FORWARD_PORTS_ARRAY.

## Self-Check

Verifying created files and commits:

```bash
# Check config.env.example contains FORWARD_PORTS
✅ FOUND: FORWARD_PORTS in config.env.example

# Check run-devbox.sh contains new functions
✅ FOUND: validate_port_number in run-devbox.sh
✅ FOUND: check_port_available in run-devbox.sh
✅ FOUND: parse_port_list in run-devbox.sh
✅ FOUND: configure_port_forwarding in run-devbox.sh
✅ FOUND: FORWARD_PORTS_ARRAY in run-devbox.sh

# Check commits exist
✅ FOUND: 8e9ea1a (feat(12-01): add FORWARD_PORTS configuration variable)
✅ FOUND: 230f6af (feat(12-01): add port validation and parsing functions)
✅ FOUND: 760df36 (feat(12-01): add --ports CLI flag and port configuration)
```

## Self-Check: PASSED

All files verified, all commits present, all functionality working as designed.
