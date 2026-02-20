---
phase: 11-pricing-display
plan: 01
subsystem: pricing
tags: [cost-display, user-experience, pricing]
dependency_graph:
  requires: [run-devbox.sh]
  provides: [get_instance_price, show_cost_estimate]
  affects: [launch_flow, instance_menu]
tech_stack:
  added: [awk-arithmetic]
  patterns: [hardcoded-pricing-table, smart-rounding]
key_files:
  created: []
  modified: [run-devbox.sh]
decisions:
  - "Use awk for decimal arithmetic instead of bc (more universally available)"
  - "Hardcoded pricing table for common instance types (simpler than AWS API)"
  - "Smart rounding: whole dollars for monthly >= $10, else 2 decimals"
  - "730-hour month for monthly cost calculation (AWS standard)"
metrics:
  duration: 150
  tasks: 3
  commits: 3
  files_modified: 1
  completed: 2026-02-20
---

# Phase 11 Plan 01: Add Pricing Display Summary

**One-liner:** Hardcoded pricing lookup with pre-launch cost display showing hourly/monthly estimates using smart rounding.

## What Was Built

Added cost visibility to the devbox launch flow by implementing:

1. **Pricing Lookup Function** (`get_instance_price`)
   - Hardcoded pricing table for 11 common instance types (t3, m5, c5 families)
   - O(1) lookup using associative arrays
   - Returns "unknown" for unrecognized instance types
   - Prices are us-east-1 on-demand Linux rates (approximate)

2. **Cost Display Function** (`show_cost_estimate`)
   - Format: `$X.XX/hr (~$Y/month)`
   - Monthly calculation: hourly * 730 (AWS standard)
   - Smart rounding: whole dollars for monthly >= $10, else 2 decimals
   - Example: `$0.0416/hr (~$30/month)` for t3.medium

3. **Launch Flow Integration**
   - Cost estimate shown before user confirms instance launch
   - Integration in two menu paths:
     - "No instances found" → Launch new instance
     - "Existing instances" → Launch new instance option
   - User can cancel launch after seeing cost estimate
   - Provides cost visibility before any AWS resources are created

## Deviations from Plan

### Auto-fixed Issues

**1. [Rule 3 - Blocking] Replaced bc with awk for decimal arithmetic**
- **Found during:** Task 2 - Cost display function implementation
- **Issue:** Plan specified using `bc` for decimal arithmetic, but `bc` is not available in the target environment (ClaudeBox container)
- **Fix:** Replaced `bc` commands with `awk` for decimal calculations
  - Monthly calculation: `awk "BEGIN {printf \"%.2f\", $hourly_price * 730}"`
  - Comparison: `awk "BEGIN {print ($monthly >= 10)}"`
- **Files modified:** run-devbox.sh
- **Commit:** 34ddedd
- **Justification:** awk is more universally available than bc and provides the same functionality for our decimal arithmetic needs

## Verification Results

**Function Testing:**
- ✅ `get_instance_price` returns correct hourly rates for all 11 hardcoded instance types
- ✅ `get_instance_price` returns "unknown" for unrecognized types
- ✅ `show_cost_estimate` displays correct format: `$X.XX/hr (~$Y/month)`
- ✅ Monthly estimates use 730-hour calculation
- ✅ Smart rounding works: whole dollars for >= $10, 2 decimals for < $10
  - t3.micro ($0.0104/hr): `~$7.59/month` (2 decimals)
  - t3.medium ($0.0416/hr): `~$30/month` (whole dollar)
  - m5.2xlarge ($0.384/hr): `~$280/month` (whole dollar)

**Integration Testing:**
- ✅ Bash syntax check passed
- ✅ Cost display integrated into "no instances" menu path
- ✅ Cost display integrated into "launch new instance" menu path
- ✅ User can cancel launch after seeing cost estimate
- ✅ Recursive menu call preserves flow when user cancels

## Known Limitations

1. **Regional Pricing:** Hardcoded prices are for us-east-1 only. Users in other regions will see incorrect estimates.
2. **Instance Type Coverage:** Only 11 common instance types are supported. Others show "Unknown" message.
3. **Pricing Freshness:** Prices are hardcoded and may become outdated as AWS adjusts rates.
4. **Spot Pricing:** Does not support spot instance pricing, only on-demand.

These limitations are acceptable for v1.1 as noted in research phase - simplicity and speed preferred over comprehensive pricing coverage.

## Success Criteria

- ✅ get_instance_price returns correct rates for all hardcoded types
- ✅ show_cost_estimate displays "$X.XX/hr (~$Y/month)" format
- ✅ Cost estimate appears before user confirms instance launch
- ✅ Monthly estimates use 730-hour calculation
- ✅ Smart rounding: whole dollars for monthly >= $10

All success criteria met.

## Self-Check

Verifying all claims in this summary:

**Files created/modified:**
```
✅ run-devbox.sh exists and contains get_instance_price
✅ run-devbox.sh exists and contains show_cost_estimate
✅ run-devbox.sh contains cost display integration in launch flow
```

**Commits:**
```
✅ a72758c: feat(11-01): add pricing lookup function
✅ 34ddedd: feat(11-01): add cost display function with smart rounding
✅ 47dae33: feat(11-01): integrate cost display into launch flow
```

**Functions work as claimed:**
```
✅ Pricing lookup tested with multiple instance types
✅ Cost display tested with various price points
✅ Smart rounding verified for values above and below $10
```

## Self-Check: PASSED

All files, commits, and functionality verified.
