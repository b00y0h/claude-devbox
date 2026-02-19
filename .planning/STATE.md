# Project State: Ephemeral Claude Code Devbox

**Project:** [PROJECT.md](PROJECT.md)
**Roadmap:** [ROADMAP.md](ROADMAP.md)
**Requirements:** [REQUIREMENTS.md](REQUIREMENTS.md)

## Current Status

| Field | Value |
|-------|-------|
| Current Phase | 10 |
| Current Plan | 1 of 1 |
| Phase Name | Menu Display Formatting |
| Status | Complete |
| Blockers | None |

## Phase Progress

| Phase | Name | Status | Completion |
|-------|------|--------|------------|
| 1 | Foundation & Prerequisites | Complete | 100% |
| 2 | IAM & Security Setup | Complete | 100% |
| 3 | Instance Provisioning | Complete | 100% |
| 4 | SSM Connection & Lifecycle | Complete | 100% |
| 5 | Bootstrap & Configuration | Complete | 100% |
| 6 | Documentation & Polish | Complete | 100% |
| 7 | Instance Management | Complete | 100% |
| 8 | VPC Selection Menu | Complete | 100% |
| 9 | Instance Naming | Complete | 100% |
| 10 | Menu Display Formatting | Complete | 100% |

## Recent Updates

| Date | Update |
|------|--------|
| 2026-02-19 | Completed plan 10-01: print_menu() helper and vertical menu display for all menus (instance, VPC, terminate) - Phase 10 complete |
| 2026-02-19 | Phase 10 added: Menu Display Formatting (vertical options instead of horizontal wrap) |
| 2026-02-19 | Completed plan 09-01: build_instance_name() with devbox-OWNER-PROJECT format, wired into launch_instance() - Phase 9 complete |
| 2026-02-19 | Phase 9 added: Instance Naming (user + project identifiers) |
| 2026-02-19 | Completed plan 08-02: VPC selection menu (show_vpc_menu, select_vpc_if_needed) wired into main() - Phase 8 complete |
| 2026-02-19 | Completed plan 08-01: VPC discovery (list_available_vpcs) and SSM connectivity validation (check_vpc_dns_support, check_vpc_ssm_endpoints, check_vpc_nat_gateway, check_vpc_internet_gateway, check_vpc_ssm_connectivity) |
| 2026-02-19 | Phase 8 added: VPC Selection Menu |
| 2026-02-19 | Completed plan 06-01: README.md with prerequisites, configuration table (8 vars), private subnet VPC endpoint guide, troubleshooting (7 exact errors) |
| 2026-02-19 | Phase 6 (Documentation & Polish) complete - 100% |
| 2026-02-19 | Completed plan 07-02: bootstrap wait (wait_for_bootstrap) and instance termination (terminate_instance) with typed confirmation |
| 2026-02-19 | Phase 7 (Instance Management) complete - 100% |
| 2026-02-19 | Completed plan 07-01: instance discovery (list_devbox_instances) and interactive menu (show_instance_menu) wired into main() |
| 2026-02-17 | Completed plan 05-02: bootstrap.sh wired into launch_instance, validate_config integrated into load_config |
| 2026-02-17 | Phase 5 (Bootstrap & Configuration) complete - 100% |
| 2026-02-17 | Completed plan 05-01: bootstrap.sh and validate_config function |
| 2026-02-13 | Completed plan 04-01: SSM connection and lifecycle management |
| 2026-02-13 | Phase 4 (SSM Connection & Lifecycle) complete - 100% |
| 2026-02-13 | Completed plan 03-01: EC2 instance provisioning with SSM-based AMI lookup |

## Blockers

None currently.

## Decisions

| Phase | Decision |
|-------|----------|
| 10 | Use bash nameref (local -n) for generic array printing in print_menu() |
| 10 | Replace bash select with while/read loops for vertical display control |
| 10 | Add numeric input validation before processing selections |
| 10 | Maintain consistent prompt format: "Select action [1-N]:" |
| 09 | Use ${OWNER:-$USER} for zero-config owner detection; works without any config, improves with OWNER set |
| 09 | Use inline ${INSTANCE_NAME:-$(build_instance_name)} substitution rather than two-step for cleaner override pattern |
| 09 | Sanitize owner/project with tr+sed: lowercase, non-alphanumeric to hyphen, trim leading/trailing hyphens |
| 07 | Use return code from show_instance_menu to decide launch vs connect (0=selected, 1=no-instances/launch-new) |
| 07 | Set globals SELECTED_INSTANCE_ID/STATE/LABEL inside select loop for main() routing |
| 07 | Change main() default mode from launch to auto to trigger discovery flow |
| 07 | Truncate LaunchTime at T for date-only display in menu labels |
| 05 | Wire bootstrap.sh via file://SCRIPT_DIR path in --user-data for portable absolute path resolution |
| 05 | Call validate_config inside load_config (not validate_prerequisites) so validation runs after config is sourced |
| 05 | Use ${PURPOSE:-development} inline in tag-specifications for safe fallback without pre-export requirement |
| 05 | Use separate bootstrap.sh file (not inline heredoc) for readability and maintainability |
| 05 | Install Claude Code via curl native installer - npm method is officially deprecated |
| 05 | Symlink ~/.local/bin/claude to /usr/local/bin/claude for system-wide SSM session access |
| 05 | validate_config() validates format only for INSTANCE_TYPE and DISK_GB; AWS_REGION non-empty only |
| 05 | Set PURPOSE default in validate_config so it is always available for tagging |
| 03 | Use resolve:ssm prefix for dynamic AMI lookup |
| 03 | Auto-select first subnet from VPC if SUBNET_ID not configured |
| 03 | Tag both instance and root volume for cost tracking |
| 02 | Use check-before-create pattern for all AWS resources |
| 02 | Add 5-second wait after IAM operations for eventual consistency |
| 02 | Validate security group has no inbound rules before reuse |
| 02 | Auto-detect default VPC or use VPC_ID from config |
| 02 | Use heredoc for inline JSON trust policy |
| 01 | Use Homebrew for session-manager-plugin auto-install |
| 01 | Implement fail-fast prerequisite checking |
| 01 | Use colored output with ANSI codes for validation feedback |
| 01 | Use set -a/set +a pattern for reliable config sourcing |
| 01 | Auto-create config.env from template instead of prompting user to copy |
| 01 | Prompt interactively for AWS_REGION if missing rather than failing |
- [Phase 04]: Use exponential backoff (1s→2s→4s...16s) for SSM agent polling with 120s timeout
- [Phase 04]: Configure single EXIT trap that handles all cleanup scenarios (exit/Ctrl+C/Ctrl+D)
- [Phase 04]: Fire-and-forget stop-instances (don't wait for stopped state)
- [Phase 07]: SSM agent must be online before wait_for_bootstrap (send-command requires registered agent)
- [Phase 07]: 15s poll interval for bootstrap check to avoid SSM API throttling during 10-min bootstrap window
- [Phase 07]: Typed full instance ID confirmation for termination (stronger than yes/no for irreversible ops)
| 06 | Document AWS_PROFILE as env var only (not config.env) with explicit note it is not configurable via config file |
| 06 | Private subnet section ordered Mode C (simplest) to Mode A (recommended) so simple cases come first |
| 06 | Troubleshooting headers use exact error_exit() strings for Ctrl+F discoverability |
- [Phase 08]: Use JMESPath contains() instead of service-name filter on describe-vpc-endpoints to avoid documented AWS CLI bug #8391
- [Phase 08]: check_vpc_ssm_connectivity returns type string (endpoints/NAT/IGW) not boolean to enable labeled display in VPC menu
- [Phase 08]: select_vpc_if_needed placed after validate_prerequisites (loads config/AWS_REGION) and before show_instance_menu (before IAM/security setup needs VPC_ID)
- [Phase 08]: Auto-select single compatible VPC (no menu shown) to minimize friction for most users with one qualifying VPC

## Performance Metrics

| Phase-Plan | Duration | Tasks | Files | Date |
|------------|----------|-------|-------|------|
| 01-01 | 97s | 3 | 2 | 2026-02-13 |
| 01-02 | 97s | 3 | 1 | 2026-02-13 |
| 02-01 | 103s | 3 | 1 | 2026-02-13 |
| 03-01 | 128s | 3 | 1 | 2026-02-13 |
| 04-01 | 133s | 3 | 1 | 2026-02-13 |
| 05-01 | 109s | 2 | 2 | 2026-02-17 |
| 05-02 | 121s | 3 | 2 | 2026-02-17 |
| 07-01 | 95s | 3 | 1 | 2026-02-19 |
| 07-02 | 80s | 3 | 1 | 2026-02-19 |
| 06-01 | 127s | 3 | 1 | 2026-02-19 |
| 08-01 | 66s | 3 | 1 | 2026-02-19 |
| 08-02 | 67s | 3 | 1 | 2026-02-19 |
| 09-01 | 180s | 2 | 2 | 2026-02-19 |
| 10-01 | 116s | 3 | 1 | 2026-02-19 |

## Notes

- Mode: yolo (minimal verification prompts)
- Depth: standard (6 phases)
- Parallelization: enabled

## Last Session

- **Last run:** 2026-02-19T19:48:01Z
- **Stopped at:** Completed 10-01-PLAN.md (print_menu() helper and vertical menu display for all menus) - Phase 10 complete

---
*Last updated: 2026-02-19*

