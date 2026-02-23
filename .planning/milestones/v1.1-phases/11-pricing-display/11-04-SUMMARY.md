---
phase: 11-pricing-display
plan: 04
subsystem: cost-tracking
tags: [gap-closure, bug-fix, dependency-fix]
dependency-graph:
  requires: [11-01-pricing-display, 11-03-in-session-cost]
  provides: [bc-free-cost-function]
  affects: [in-session-cost-command]
tech-stack:
  patterns: [awk-arithmetic, shell-function-injection]
key-files:
  modified: [run-devbox.sh]
decisions:
  - Use awk for decimal arithmetic (consistent with 11-01 pattern)
  - Match calculate_session_cost implementation for consistency
metrics:
  duration: 60
  completed: 2026-02-20
---

# Phase 11 Plan 04: Fix bc Dependency in Injected Cost Function Summary

**One-liner:** Replaced bc with awk in injected cost function for EC2 compatibility

## Objective Achieved

Fixed the bc dependency in the in-session 'cost' command by replacing bc arithmetic with awk, aligning with the pattern established in 11-01 and ensuring the cost command works on EC2 instances without bc installed.

## Tasks Completed

| Task | Description | Commit | Files Modified |
|------|-------------|--------|----------------|
| 1 | Replace bc with awk in generate_cost_function_script | dcbee45 | run-devbox.sh |

## Implementation Details

### Task 1: Replace bc with awk in generate_cost_function_script

**Changes made:**
- Line 323: Changed `duration_hours=$(echo "scale=6; $duration_seconds / 3600" | bc)` to `duration_hours=$(awk "BEGIN {printf \"%.6f\", $duration_seconds / 3600}")`
- Line 325: Changed `cost=$(printf "%.2f" "$(echo "scale=4; $duration_hours * $hourly_rate" | bc)")` to `cost=$(awk "BEGIN {printf \"%.2f\", $duration_hours * $hourly_rate}")`

**Pattern consistency:**
The updated code now matches the pattern used in `calculate_session_cost()` (lines 211, 214), ensuring consistent arithmetic handling throughout the script.

**Why awk over bc:**
Per 11-01-SUMMARY deviation, "bc is not available in the target environment (ClaudeBox container)". The same applies to EC2 instances which may not have bc installed by default.

## Deviations from Plan

None - plan executed exactly as written.

## Verification Results

All verification criteria passed:
1. **Syntax check:** `bash -n run-devbox.sh` passes
2. **No bc references:** 0 occurrences of `| bc` in generate_cost_function_script
3. **Awk present:** 2 occurrences of `awk` in generate_cost_function_script (lines 323, 325)
4. **Pattern consistency:** Matches calculate_session_cost pattern (lines 211, 214)

## Success Criteria Met

- [x] generate_cost_function_script uses awk for duration_hours calculation
- [x] generate_cost_function_script uses awk for cost calculation
- [x] No bc commands remain in the injected function
- [x] bash -n run-devbox.sh passes without errors
- [x] PRICE-03 requirement unblocked (in-session cost command)

## Key Decisions

**Decision: Use awk instead of bc**
- **Context:** The injected cost function used bc for decimal arithmetic, but bc is not universally available
- **Options considered:**
  1. Keep bc and document as a dependency
  2. Use awk (matches existing pattern)
- **Choice:** Option 2 - Use awk
- **Rationale:** Consistency with calculate_session_cost, no additional dependencies, awk more universally available

## Technical Notes

**Heredoc variable expansion:**
The function uses `cat <<'EOFSCRIPT'` (quoted heredoc), which means variables are NOT expanded inside the heredoc. The placeholders (START_TIME_PLACEHOLDER, HOURLY_RATE_PLACEHOLDER, INSTANCE_TYPE_PLACEHOLDER) are replaced by sed in the inject_cost_function. This is intentional and was not changed.

**Decimal precision:**
- duration_hours: 6 decimal places (%.6f) - sufficient for sub-second precision
- cost: 2 decimal places (%.2f) - standard currency format

## Impact

**User-facing:**
- The 'cost' command now works reliably on all EC2 instances regardless of whether bc is installed
- No change to user experience or output format

**Technical:**
- Eliminates bc as an implicit runtime dependency
- Aligns arithmetic implementation across all cost calculation functions
- Closes the gap identified in 11-VERIFICATION.md

## Self-Check: PASSED

**Files created:** None (modification only)

**Files modified:**
- [x] run-devbox.sh exists and contains awk arithmetic in generate_cost_function_script

**Commits:**
- [x] dcbee45 exists in git log

**Verification commands:**
```bash
[ -f "/workspace/run-devbox.sh" ] && echo "FOUND: run-devbox.sh"
git log --oneline --all | grep -q "dcbee45" && echo "FOUND: dcbee45"
```
