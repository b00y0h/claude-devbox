---
phase: 03-instance-provisioning
plan: 01
subsystem: instance-provisioning
tags: [ec2, ssm, ubuntu, automation]

dependency_graph:
  requires:
    - 02-01 (IAM role, instance profile, security group)
  provides:
    - launch_instance() function
    - resolve_subnet() helper
    - get_security_group_id() helper
    - EC2 instance launch capability
  affects:
    - run-devbox.sh main flow

tech_stack:
  added:
    - EC2 run-instances with SSM parameter AMI lookup
    - Ubuntu 24.04 LTS via resolve:ssm prefix
    - gp3 EBS volumes
  patterns:
    - Dynamic AMI resolution via SSM parameters
    - Configurable instance sizing via environment variables
    - Comprehensive resource tagging
    - No public IP by default (SSM-only access)

key_files:
  created: []
  modified:
    - run-devbox.sh

decisions:
  - Use resolve:ssm prefix for AMI lookup (AWS CLI feature)
  - Auto-select first subnet from VPC if SUBNET_ID not configured
  - Reference instance profile by Name instead of ARN
  - Tag both instance and root volume for cost tracking
  - Use /dev/sda1 for Ubuntu 24.04 root device
  - Wait for instance-running state before returning

metrics:
  duration_seconds: 128
  tasks_completed: 3
  files_modified: 1
  commits: 3
  completed_at: 2026-02-13T22:43:10Z
---

# Phase 03 Plan 01: EC2 Instance Provisioning Summary

**One-liner:** EC2 instance provisioning with SSM-based Ubuntu 24.04 AMI lookup, configurable sizing, comprehensive tagging, and SSM-only access (no public IP).

## What Was Built

Implemented EC2 instance provisioning functionality that launches SSM-ready instances with the IAM role and security group created in Phase 2.

### Core Components Added

1. **resolve_subnet()** - Subnet resolution helper
   - Uses SUBNET_ID from config.env if set
   - Auto-selects first subnet from VPC if not configured
   - Validates VPC and subnet availability

2. **get_security_group_id()** - Security group lookup
   - Retrieves devbox-sg created in Phase 2
   - Validates security group exists before launch

3. **launch_instance()** - Main EC2 provisioning function
   - Uses SSM parameter for Ubuntu 24.04 AMI (resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id)
   - Configurable instance type (default: t3.medium)
   - Configurable disk size (default: 50GB gp3)
   - Tags instance with Name, Owner, created-at
   - Tags root volume for cost tracking
   - Launches without public IP (--no-associate-public-ip-address)
   - Waits for instance-running state
   - Returns instance ID

4. **main() integration** - Orchestration
   - Calls launch_instance() after IAM/security setup
   - Outputs instance ID to user
   - Clean separation of concerns

## Task Breakdown

| Task | Name | Commit | Files |
|------|------|--------|-------|
| 1 | Add subnet and security group lookup functions | 1563945 | run-devbox.sh |
| 2 | Add launch_instance function with full EC2 configuration | e9384cc | run-devbox.sh |
| 3 | Integrate instance launch into main flow | 291e744 | run-devbox.sh |

## Deviations from Plan

None - plan executed exactly as written.

## Verification Results

All verification checks passed:

- ✓ Bash syntax validation (bash -n)
- ✓ SSM AMI lookup pattern (PROV-06)
- ✓ Instance type configuration (PROV-04)
- ✓ Disk size configuration (PROV-05)
- ✓ No public IP flag (PROV-07)
- ✓ Required tags: Name, Owner, created-at (PROV-08)
- ✓ All functions exist (launch_instance, resolve_subnet, get_security_group_id)
- ✓ main() integration
- ✓ Wait for instance-running state

## Success Criteria Met

- [x] run-devbox.sh contains launch_instance(), resolve_subnet(), get_security_group_id() functions
- [x] AMI ID uses resolve:ssm parameter lookup (not hardcoded)
- [x] Instance type defaults to t3.medium, configurable via INSTANCE_TYPE
- [x] Disk size defaults to 50GB gp3, configurable via DISK_GB
- [x] Instance tagged with Name, Owner, created-at on launch
- [x] Instance launches with --no-associate-public-ip-address
- [x] Script waits for instance-running state
- [x] main() outputs instance ID after successful launch
- [x] Bash syntax validation passes

## Technical Highlights

### SSM Parameter AMI Lookup

Using `resolve:ssm:` prefix allows AWS CLI to dynamically resolve AMI IDs:
```bash
ami_id="resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
```

Benefits:
- Always uses latest Ubuntu 24.04 LTS AMI
- No hardcoded AMI IDs (region-specific)
- Automatic updates when Canonical publishes new AMIs

### Resource Tagging Strategy

Tags both instance and volume in single command:
```bash
--tag-specifications \
  "ResourceType=instance,Tags=[{Key=Name,Value=${instance_name}},{Key=Owner,Value=${owner}},{Key=created-at,Value=${created_at}}]" \
  "ResourceType=volume,Tags=[{Key=Name,Value=${instance_name}-root},{Key=Owner,Value=${owner}}]"
```

Enables:
- Cost tracking by owner
- Resource identification
- Automated cleanup by age

### SSM-Only Access Pattern

Using `--no-associate-public-ip-address` ensures:
- No internet-facing attack surface
- SSM-only access (requires Phase 2 IAM role)
- Reduced security risk
- Lower cost (no Elastic IP charges)

## Next Steps

Phase 4 will implement:
- SSM connection via `aws ssm start-session`
- Instance lifecycle management (status checks, termination)
- User-friendly connection scripts

## Self-Check: PASSED

All claimed functionality verified:

**Created files:** None (modifications only)

**Modified files:**
- /workspace/run-devbox.sh - EXISTS ✓

**Commits:**
- 1563945 - EXISTS ✓
- e9384cc - EXISTS ✓
- 291e744 - EXISTS ✓

**Functions:**
```bash
grep -q "^resolve_subnet()" /workspace/run-devbox.sh && echo "✓"
grep -q "^get_security_group_id()" /workspace/run-devbox.sh && echo "✓"
grep -q "^launch_instance()" /workspace/run-devbox.sh && echo "✓"
```
All functions verified to exist.

**Patterns:**
```bash
grep -q "resolve:ssm:/aws/service/canonical/ubuntu" /workspace/run-devbox.sh && echo "✓"
grep -q "no-associate-public-ip-address" /workspace/run-devbox.sh && echo "✓"
grep -q "instance-running" /workspace/run-devbox.sh && echo "✓"
```
All key patterns verified.
