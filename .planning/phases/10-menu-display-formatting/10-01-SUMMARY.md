---
phase: 10-menu-display-formatting
plan: 01
subsystem: menu-display
tags: [ui, ux, readability, menu-formatting]
dependency_graph:
  requires: []
  provides:
    - print_menu: Reusable vertical menu display helper
    - vertical_instance_menu: Improved instance selection readability
    - vertical_vpc_menu: Improved VPC selection readability
  affects:
    - show_instance_menu: Menu display behavior
    - show_vpc_menu: Menu display behavior
tech_stack:
  added: []
  patterns:
    - Vertical menu display with manual read loops
    - Bash nameref for generic array printing
    - Consistent 2-space indent and numbering
key_files:
  created: []
  modified:
    - run-devbox.sh: Added print_menu(), refactored show_instance_menu() and show_vpc_menu()
decisions:
  - Use bash nameref (local -n) for generic array printing in print_menu()
  - Replace bash select with while/read loops for vertical display control
  - Add numeric input validation before processing selections
  - Maintain consistent prompt format: "Select action [1-N]:"
metrics:
  duration: 116s
  tasks_completed: 3
  files_modified: 1
  commits: 3
  completed_at: 2026-02-19
---

# Phase 10 Plan 01: Menu Display Formatting Summary

**One-liner:** Vertical menu display for all interactive menus using print_menu() helper - eliminates horizontal wrapping with long instance names

## What Was Built

Refactored all interactive menus to display options vertically (one per line) instead of using bash's horizontal `select` builtin. This improves readability especially with long instance names that previously wrapped awkwardly.

### Components

1. **print_menu() helper function**
   - Generic vertical menu display
   - Takes array name via bash nameref
   - Prints numbered options (1-N) with 2-space indent
   - One option per line

2. **show_instance_menu() refactor**
   - Empty instances menu (Launch/Quit)
   - Main instance menu (Connect/Terminate/Launch/Quit)
   - Terminate sub-menu (instances + Cancel)
   - All use vertical display via print_menu()

3. **show_vpc_menu() refactor**
   - VPC selection menu uses vertical display
   - Preserves auto-select single VPC behavior
   - Consistent formatting with instance menus

## Implementation Details

### Menu Display Pattern

**Before (horizontal bash select):**
```bash
select choice in "${options[@]}"; do
  case "$REPLY" in
    1) ... ;;
  esac
done
```

**After (vertical manual display):**
```bash
while true; do
  echo ""
  print_menu options
  echo ""
  read -rp "Select action [1-${#options[@]}]: " REPLY

  if ! [[ "$REPLY" =~ ^[0-9]+$ ]]; then
    echo "Invalid selection. Enter 1-${#options[@]}"
    continue
  fi

  # Process selection...
done
```

### Key Behaviors Preserved

- Return codes: 0 (selected), 1 (launch new), 2 (quit)
- Recursive menu refresh after termination
- Auto-select single VPC without menu
- Error exit on no compatible VPCs
- Typed full instance ID confirmation for termination

## Deviations from Plan

None - plan executed exactly as written.

## Verification Results

1. **Syntax validation:** ✓ Passed `bash -n run-devbox.sh`
2. **Function test:** ✓ print_menu() correctly displays vertical numbered options
3. **All menus updated:** ✓ Empty instances, main instance, terminate sub-menu, VPC menu

Expected runtime verification (requires AWS environment):
- No instances: Options display vertically (Launch/Quit)
- With instances: Instance list displays vertically with long names readable
- Terminate sub-menu: Instances display vertically with Cancel at end
- Multiple VPCs: VPC options display vertically with SSM labels

## Files Modified

### run-devbox.sh
- Added `print_menu()` function (15 lines) after output helpers
- Refactored `show_instance_menu()` to use vertical display (40 lines changed)
- Refactored `show_vpc_menu()` to use vertical display (13 lines changed)

**Total:** 68 lines changed (added numeric validation, consistent prompts, vertical layout)

## Testing Strategy

Manual testing required in AWS environment:
1. Run with no instances → verify vertical display of Launch/Quit
2. Run with instances → verify instance list is vertical and readable
3. Select "Terminate instance..." → verify sub-menu is vertical
4. Unset VPC_ID → verify VPC menu displays vertically (if multiple VPCs)

## Commits

| Task | Commit | Description |
|------|--------|-------------|
| 1 | 4a2ca40 | Add print_menu() helper for vertical display |
| 2 | a791c33 | Update show_instance_menu() to use vertical display |
| 3 | b85ef3e | Update show_vpc_menu() to use vertical display |

## Success Criteria Met

- [x] All menu options display one per line (vertical, not horizontal)
- [x] Consistent 2-space indent and numbering across all menus
- [x] Menu behavior unchanged (return codes, selection logic, recursive refresh)
- [x] Long instance names readable without horizontal wrapping
- [x] print_menu() function exists in run-devbox.sh with vertical display logic
- [x] show_instance_menu displays all options vertically with consistent formatting
- [x] show_vpc_menu displays VPC options vertically with consistent formatting

## Self-Check

Verifying claims before finalizing summary.

**1. Check modified file exists:**
```bash
[ -f "run-devbox.sh" ] && echo "FOUND: run-devbox.sh" || echo "MISSING: run-devbox.sh"
```

**2. Check commits exist:**
```bash
git log --oneline --all | grep -q "4a2ca40" && echo "FOUND: 4a2ca40" || echo "MISSING: 4a2ca40"
git log --oneline --all | grep -q "a791c33" && echo "FOUND: a791c33" || echo "MISSING: a791c33"
git log --oneline --all | grep -q "b85ef3e" && echo "FOUND: b85ef3e" || echo "MISSING: b85ef3e"
```

**3. Check print_menu function exists:**
```bash
grep -q "^print_menu()" run-devbox.sh && echo "FOUND: print_menu function" || echo "MISSING: print_menu function"
```

**Self-Check Results: PASSED**

- ✓ FOUND: run-devbox.sh
- ✓ FOUND: 4a2ca40
- ✓ FOUND: a791c33
- ✓ FOUND: b85ef3e
- ✓ FOUND: print_menu function

All claims verified successfully.
