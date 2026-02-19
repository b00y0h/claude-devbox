---
phase: 07-instance-management
verified: 2026-02-19T15:00:00Z
status: passed
score: 9/9 must-haves verified
re_verification: false
---

# Phase 7: Instance Management Verification Report

**Phase Goal:** Enable users to discover existing devbox instances, connect to or resume them, and terminate instances they no longer need.
**Verified:** 2026-02-19
**Status:** passed
**Re-verification:** No — initial verification

## Goal Achievement

### Observable Truths

| #  | Truth | Status | Evidence |
|----|-------|--------|----------|
| 1  | Running ./run-devbox.sh with existing devbox instances shows a numbered menu | VERIFIED | show_instance_menu() builds bash select with instance labels at line 427; echoes "Found N existing devbox instance(s):" at line 448 |
| 2  | User can select a running instance to connect (bypasses launch) | VERIFIED | main() lines 909-913: SELECTED_INSTANCE_STATE=="running" routes to wait_for_ssm_agent + start_ssm_session without calling launch_instance |
| 3  | User can select a stopped instance to resume | VERIFIED | main() lines 915-916: non-running state routes to resume_instance() which starts + waits + connects |
| 4  | User can choose to launch a new instance from the menu | VERIFIED | show_instance_menu() returns 1 for "Launch new instance" (line 499); main() falls through to launch flow on return 1 (line 921-943) |
| 5  | With no existing instances, script proceeds directly to launch | VERIFIED | show_instance_menu() returns 1 immediately at line 444-446 when instance_ids array is empty |
| 6  | Fresh launches wait for bootstrap completion before starting SSM session | VERIFIED | main() lines 934-937: wait_for_ssm_agent called then wait_for_bootstrap before setup_lifecycle_traps + start_ssm_session |
| 7  | User can terminate an instance from the menu with confirmation | VERIFIED | show_instance_menu() includes "Terminate instance..." option (line 456); routes to sub-menu then terminate_instance() at lines 474-495 |
| 8  | Termination requires typing the full instance ID to confirm | VERIFIED | terminate_instance() at lines 532-537: reads confirm, checks confirm != instance_id, cancels if mismatch |
| 9  | Bootstrap wait shows elapsed time progress | VERIFIED | wait_for_bootstrap() echoes "Bootstrap in progress... (${elapsed}s)" at lines 725 and 750 with elapsed=(date+s - start_time) |

**Score:** 9/9 truths verified

### Required Artifacts

| Artifact | Expected | Status | Details |
|----------|----------|--------|---------|
| `run-devbox.sh` | list_devbox_instances function | VERIFIED | Lines 407-415: substantive AWS EC2 describe-instances query with tag filter and JMESPath output |
| `run-devbox.sh` | show_instance_menu function | VERIFIED | Lines 427-511: 84-line substantive function with bash select, parallel arrays, terminate sub-menu |
| `run-devbox.sh` | wait_for_bootstrap function | VERIFIED | Lines 697-753: 56-line substantive function with SSM send-command polling, 600s timeout, elapsed display |
| `run-devbox.sh` | terminate_instance function | VERIFIED | Lines 522-547: substantive function with warning messages, typed ID confirmation, AWS terminate-instances call |
| `bootstrap.sh` | Bootstrap completion marker creation | VERIFIED | Line 56: cat > "$MARKER_FILE" writes /var/lib/devbox/bootstrap-complete at end of bootstrap |

### Key Link Verification

| From | To | Via | Status | Details |
|------|----|----|--------|---------|
| main() | show_instance_menu() | Called after validate_prerequisites before launch | WIRED | Line 903: `if show_instance_menu; then` — called after validate_prerequisites (line 897) and before launch_instance (line 927) |
| show_instance_menu() | list_devbox_instances() | Populates menu options from AWS query | WIRED | Line 441: `done < <(list_devbox_instances)` — pipes output into while-read loop that builds instance_ids/labels/states arrays |
| show_instance_menu() | terminate_instance() | Routes terminate option to confirmation flow | WIRED | Line 483: `if terminate_instance "${instance_ids[$term_idx]}" "${instance_labels[$term_idx]}"` — called inside terminate sub-menu select loop |
| main() | wait_for_bootstrap() | Called after launch_instance before start_ssm_session | WIRED | Line 937: `wait_for_bootstrap "$instance_id"` — between wait_for_ssm_agent (line 934) and setup_lifecycle_traps (line 942) |

### Requirements Coverage

| Requirement | Status | Notes |
|-------------|--------|-------|
| List existing devbox instances by tag | SATISFIED | list_devbox_instances() filters Name=tag:created-by,Values=devbox with running/stopped state filter |
| Connect to running instance or resume stopped instance | SATISFIED | main() routes on SELECTED_INSTANCE_STATE: running -> SSM connect, else -> resume_instance() |
| Terminate/remove instances | SATISFIED | terminate_instance() calls aws ec2 terminate-instances with full-ID confirmation guard |
| Wait for bootstrap completion before connecting | SATISFIED | wait_for_bootstrap() polls /var/lib/devbox/bootstrap-complete via SSM send-command; bootstrap.sh creates marker at end |
| CONN-07: Resume workflow can restart stopped instance | SATISFIED | stopped instance selection routes through existing resume_instance() which starts + waits for SSM + connects |

### Anti-Patterns Found

None detected. Scan of run-devbox.sh found:
- No TODO/FIXME/PLACEHOLDER comments
- No empty return values (return null / return {} / return [])
- No stub implementations
- bash -n syntax check: PASSED

### Human Verification Required

#### 1. Interactive bash select menu display

**Test:** Run ./run-devbox.sh with one or more EC2 instances tagged created-by=devbox in running or stopped state.
**Expected:** Terminal shows "Found N existing devbox instance(s):" followed by numbered PS3 select menu with Connect/Terminate/Launch/Quit options.
**Why human:** bash select rendering and terminal interactivity cannot be verified programmatically.

#### 2. Bootstrap wait progress during fresh launch

**Test:** Launch a fresh instance (select "Launch new instance") and observe output.
**Expected:** See "Devbox launched: i-xxx", then "Waiting for SSM agent...", then "Waiting for bootstrap to complete..." with "(Xs)" progress, then "Bootstrap complete (Xs)", then "Devbox ready: i-xxx", then SSM session starts.
**Why human:** Requires live AWS environment and timed observation.

#### 3. Full instance ID confirmation for termination

**Test:** From menu, select "Terminate instance...", pick an instance, type a wrong ID, then try again with correct ID.
**Expected:** Wrong ID shows "Termination cancelled." and no AWS call is made. Correct ID terminates instance and menu refreshes.
**Why human:** Requires interactive terminal input and live AWS environment.

#### 4. Resumed instance skips bootstrap wait

**Test:** Select a stopped (previously bootstrapped) instance from the menu.
**Expected:** Instance starts, SSM session opens without any "Waiting for bootstrap" message.
**Why human:** Requires a stopped instance in AWS and live verification that wait_for_bootstrap is not called in resume_instance() path.

### Gaps Summary

No gaps found. All 9 observable truths are verified. All four required artifacts are substantive and wired. All key links are confirmed. Bootstrap.sh creates the marker file at /var/lib/devbox/bootstrap-complete which wait_for_bootstrap() checks via SSM send-command. The SELECTED_ACTION global mentioned in plan 02 spec was not implemented, but routing via SELECTED_INSTANCE_STATE achieves the same goal — this is not a functional gap.

---

_Verified: 2026-02-19_
_Verifier: Claude (gsd-verifier)_
