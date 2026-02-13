---
phase: 02-iam-security-setup
plan: 01
subsystem: iam-security
tags: [iam, security-group, ssm, idempotent]
dependency_graph:
  requires: [01-02]
  provides: [iam-role, instance-profile, security-group]
  affects: [run-devbox.sh]
tech_stack:
  added: []
  patterns: [check-before-create, eventual-consistency-wait, idempotent-resource-management]
key_files:
  created: []
  modified: [run-devbox.sh]
decisions:
  - Use check-before-create pattern for all AWS resources
  - Add 5-second wait after IAM operations for eventual consistency
  - Validate security group has no inbound rules before reuse
  - Auto-detect default VPC or use VPC_ID from config
  - Use heredoc for inline JSON trust policy
metrics:
  duration: 103s
  tasks: 3
  commits: 3
  files_modified: 1
completed: 2026-02-13T22:01:36Z
---

# Phase 02 Plan 01: IAM & Security Setup Summary

**One-liner:** IAM role (devbox-ssm-role) with SSM managed policy, instance profile (devbox-ssm-profile), and security group (devbox-sg) with idempotent resource management

## Overview

Added IAM role, instance profile, and security group setup functions to run-devbox.sh with full idempotency. Script now creates or reuses AWS security resources required for SSM Session Manager access, following check-before-create pattern to avoid duplicate resources.

## Tasks Completed

| Task | Name | Status | Commit | Files |
|------|------|--------|--------|-------|
| 1 | Add IAM role and policy attachment functions | ✓ | ce76ceb | run-devbox.sh |
| 2 | Add instance profile and security group functions | ✓ | 1ebff17 | run-devbox.sh |
| 3 | Integrate IAM setup into main flow with summary | ✓ | 214ca32 | run-devbox.sh |

## Key Changes

### IAM Role Setup (setup_iam_role)
- Creates IAM role `devbox-ssm-role` with EC2 trust policy
- Attaches `AmazonSSMManagedInstanceCore` managed policy
- Checks for existing role before creating
- Uses heredoc for inline JSON trust policy
- Includes 5-second wait after creation for IAM eventual consistency
- Tags: Name=devbox-ssm-role, created-by=devbox

### Instance Profile Setup (setup_instance_profile)
- Creates instance profile `devbox-ssm-profile`
- Adds IAM role to profile with idempotent handling
- Detects "LimitExceeded" error when role already added
- Tags: Name=devbox-ssm-profile, created-by=devbox

### Security Group Setup (setup_security_group)
- Creates security group `devbox-sg` with no inbound rules
- Auto-detects default VPC or uses VPC_ID from config.env
- Validates existing security group has zero inbound rules
- Errors if inbound rules exist (manual cleanup required)
- Default egress rule (allow all outbound) automatic in VPC
- Tags: Name=devbox-sg, created-by=devbox

### Integration (setup_iam_and_security)
- Orchestrates all three setup functions
- Prints "IAM & Security: Ready (role, profile, SG configured)" on success
- Integrated into main() after prerequisite validation

## Idempotency Pattern

All functions follow check-before-create pattern:
1. Check if resource exists using AWS CLI describe/get commands
2. If exists: print "Reusing existing..." with success()
3. If not exists: create resource, print "Created..." with success()
4. Additional validation for security group (no inbound rules allowed)

## Deviations from Plan

None - plan executed exactly as written.

## Output

Script now outputs:
```
Validating prerequisites...

✓ AWS CLI is installed
✓ AWS credentials are valid
✓ session-manager-plugin is installed
✓ Configuration loaded

✓ All prerequisites validated

Setting up IAM & Security...

✓ Created IAM role: devbox-ssm-role
✓ Attached SSM policy to devbox-ssm-role
✓ Created instance profile: devbox-ssm-profile
✓ Added role devbox-ssm-role to instance profile
✓ Created security group: devbox-sg (sg-xxxxx)

✓ IAM & Security: Ready (role, profile, SG configured)
```

Or when resources already exist:
```
✓ Reusing existing IAM role: devbox-ssm-role
✓ SSM policy already attached to devbox-ssm-role
✓ Reusing existing instance profile: devbox-ssm-profile
✓ Role already in instance profile
✓ Reusing existing security group: devbox-sg (no inbound rules)
```

## Next Steps

Phase 3 will implement instance provisioning:
- EC2 instance launch with appropriate instance type
- Attach instance profile for SSM access
- Attach security group
- Wait for SSM Session Manager availability
- Return instance connection details

## Self-Check: PASSED

Verifying claims:

**Created files:** None (modification only)

**Modified files:**
```bash
[ -f "run-devbox.sh" ] && echo "FOUND: run-devbox.sh" || echo "MISSING: run-devbox.sh"
# FOUND: run-devbox.sh
```

**Commits exist:**
```bash
git log --oneline --all | grep -q "ce76ceb" && echo "FOUND: ce76ceb" || echo "MISSING: ce76ceb"
# FOUND: ce76ceb

git log --oneline --all | grep -q "1ebff17" && echo "FOUND: 1ebff17" || echo "MISSING: 1ebff17"
# FOUND: 1ebff17

git log --oneline --all | grep -q "214ca32" && echo "FOUND: 214ca32" || echo "MISSING: 214ca32"
# FOUND: 214ca32
```

All files and commits verified successfully.
