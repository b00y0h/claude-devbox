# Roadmap: Ephemeral Claude Code Devbox

**Created:** 2026-02-13
**Depth:** Standard (6 phases)
**Total Requirements:** 33 v1 requirements

## Phase Overview

| Phase | Name | Requirements | Status |
|-------|------|--------------|--------|
| 1 | Foundation & Prerequisites | 6 | ✓ Complete (2026-02-13) |
| 2 | IAM & Security Setup | 3 | ✓ Complete (2026-02-13) |
| 3 | Instance Provisioning | 5 | ✓ Complete (2026-02-13) |
| 4 | SSM Connection & Lifecycle | 7 | ✓ Complete (2026-02-17) |
| 5 | Bootstrap & Configuration | 8 | ✓ Complete (2026-02-17) |
| 6 | Documentation & Polish | 4 | ✓ Complete (2026-02-19) |
| 7 | Instance Management | 4 | ✓ Complete (2026-02-19) |
| 8 | VPC Selection Menu | 3 | ✓ Complete (2026-02-19) |
| 9 | Instance Naming | 3 | ✓ Complete (2026-02-19) |
| 10 | Menu Display Formatting | 2 | ✓ Complete (2026-02-19) |

---

## Phase 1: Foundation & Prerequisites

**Goal:** Validate the Mac environment can interact with AWS and has all required tools.

**Plans:** 2 plans

Plans:
- [x] 01-01-PLAN.md - Foundation script and config template with prerequisite validation
- [x] 01-02-PLAN.md - Config loading with interactive prompts for missing values

**Requirements Covered:**
- CLI-01: AWS credential validation via `aws sts get-caller-identity`
- CLI-02: Check session-manager-plugin is installed and in PATH
- CLI-03: Auto-install session-manager-plugin via Homebrew if missing
- CLI-05: Clear status output at each stage
- CLI-06: Actionable error messages on failure
- CONF-01: config.env.example documents all configuration options

**Success Criteria:**
1. Running `./run-devbox.sh` without AWS credentials configured exits with "AWS credentials not configured" and instructions to run `aws configure`
2. Running script without session-manager-plugin prompts user and auto-installs via Homebrew
3. Running script with valid credentials displays "Validating AWS credentials... OK" status message
4. Script validates config.env exists or copies from config.env.example with prompts

**Dependencies:** None (first phase)

---

## Phase 2: IAM & Security Setup

**Goal:** Create or reuse the minimal IAM resources and security group required for SSM access.

**Plans:** 1 plan

Plans:
- [x] 02-01-PLAN.md - IAM role, instance profile, and security group with idempotent management

**Requirements Covered:**
- PROV-01: Create or reuse IAM instance role with AmazonSSMManagedInstanceCore
- PROV-02: Create or reuse IAM instance profile attached to the role
- PROV-03: Create or reuse security group with no inbound rules

**Success Criteria:**
1. Script creates IAM role `devbox-ssm-role` with `AmazonSSMManagedInstanceCore` policy if it doesn't exist
2. Script creates instance profile `devbox-ssm-profile` linked to the role if it doesn't exist
3. Script creates security group `devbox-sg` with egress-only rules (no inbound) if it doesn't exist
4. Subsequent runs reuse existing resources without errors
5. All created resources are tagged with standard tags (Name, created-by)

**Dependencies:** Phase 1 (requires AWS credential validation)

---

## Phase 3: Instance Provisioning

**Goal:** Launch an EC2 instance with the correct configuration for SSM access.

**Plans:** 1 plan

Plans:
- [x] 03-01-PLAN.md - EC2 instance launch with Ubuntu 24.04, configurable instance type/disk, tagging

**Requirements Covered:**
- PROV-04: Configurable instance type (default t3.medium)
- PROV-05: Configurable disk size (default 50GB gp3)
- PROV-06: Ubuntu 24.04 LTS AMI via SSM parameter lookup
- PROV-07: Support "no public IP" operation
- PROV-08: Tag instance with Name, Owner, created-at

**Success Criteria:**
1. Script launches EC2 instance and outputs instance ID (i-xxxxxxxxxx)
2. Instance uses AMI resolved from SSM parameter (not hardcoded)
3. Instance is tagged with Name, Owner, created-at, and appears in EC2 console
4. Instance launches without public IP when SUBNET_ID points to private subnet
5. Instance type and disk size match config.env values

**Dependencies:** Phase 2 (requires IAM role and security group)

---

## Phase 4: SSM Connection & Lifecycle

**Goal:** Establish SSM session and manage instance lifecycle (start, stop, resume).

**Plans:** 1 plan

Plans:
- [x] 04-01-PLAN.md - SSM connection with lifecycle traps and resume workflow

**Requirements Covered:**
- CONN-01: Wait for EC2 instance to reach running state
- CONN-02: Poll SSM for agent registration with exponential backoff
- CONN-03: Start interactive session via `aws ssm start-session`
- CONN-04: Stop instance automatically when session exits normally
- CONN-05: Stop instance on Ctrl+C / SIGINT via trap handler
- CONN-06: Stop instance on errors via trap handler
- CONN-07: Resume workflow can restart stopped instance and reconnect

**Success Criteria:**
1. Script waits for running state and displays "Waiting for instance... running" progress
2. Script waits for SSM agent and displays "Waiting for SSM agent... ready (45s)" with timing
3. Exiting the shell (exit or Ctrl+D) stops the instance automatically
4. Pressing Ctrl+C during session stops the instance and exits cleanly
5. Running `./run-devbox.sh resume <instance-id>` restarts a stopped instance and connects

**Dependencies:** Phase 3 (requires running instance)

---

## Phase 5: Bootstrap & Configuration

**Goal:** Set up the instance with development tools and configuration options.

**Plans:** 2 plans

Plans:
- [x] 05-01-PLAN.md - Create bootstrap.sh and validate_config function
- [x] 05-02-PLAN.md - Wire user-data into launch and integrate config validation

**Requirements Covered:**
- BOOT-01: Bootstrap script runs via user-data on first boot
- BOOT-02: Install baseline tools (git, curl, jq, ripgrep, tmux, build-essential)
- BOOT-03: Install Claude Code using official method
- BOOT-04: Write completion marker file for verification
- CONF-02: Support AWS_REGION, INSTANCE_TYPE, DISK_GB config
- CONF-03: Support SUBNET_ID, VPC_ID for network selection
- CONF-04: Support instance tags (Name, Owner, Purpose)
- CLI-04: Load configuration from config.env with validation

**Success Criteria:**
1. After first boot, running `ls /var/lib/devbox/bootstrap-complete` shows marker file exists
2. Running `which git curl jq rg tmux` in session shows all tools installed
3. Running `claude --version` shows Claude Code is installed
4. Changing INSTANCE_TYPE in config.env and launching uses the new instance type
5. Invalid config values (e.g., empty AWS_REGION) produce validation error before launch

**Dependencies:** Phase 4 (requires SSM session to verify bootstrap)

---

## Phase 6: Documentation & Polish

**Goal:** Complete documentation and ensure production-ready user experience.

**Plans:** 1 plan

Plans:
- [x] 06-01-PLAN.md - Create comprehensive README.md with Prerequisites, Configuration, Private Subnet Setup, Usage, and Troubleshooting sections

**Requirements Covered:**
- DOCS-01: README documents prerequisites (AWS CLI, session-manager-plugin)
- DOCS-02: README documents configuration options
- DOCS-03: README documents private subnet requirements (VPC endpoints or NAT)
- DOCS-04: README includes troubleshooting checklist

**Success Criteria:**
1. README includes "Prerequisites" section with installation commands for AWS CLI and session-manager-plugin
2. README includes "Configuration" section with table of all config.env options
3. README includes "Private Subnet Setup" section explaining VPC endpoint requirements
4. README includes "Troubleshooting" section with common errors and solutions
5. Fresh user following README can provision devbox on first attempt

**Dependencies:** Phases 1-5 (documents complete functionality)

---

## Dependency Graph

```
Phase 1 (Foundation)
    │
    v
Phase 2 (IAM & Security)
    │
    v
Phase 3 (Instance Provisioning)
    │
    v
Phase 4 (SSM Connection)
    │
    v
Phase 5 (Bootstrap & Config)
    │
    v
Phase 6 (Documentation)
```

---

## Milestone Markers

- **M1 (End of Phase 4):** Core MVP — Can launch, connect, and auto-stop
- **M2 (End of Phase 6):** v1 Complete — All requirements implemented and documented

---

## Phase 7: Instance Management

**Goal:** Enable users to discover existing devbox instances, connect to or resume them, and terminate instances they no longer need.

**Plans:** 2 plans

Plans:
- [x] 07-01-PLAN.md - Instance discovery and interactive menu (list_devbox_instances, show_instance_menu, main routing)
- [x] 07-02-PLAN.md - Bootstrap completion detection and instance termination (wait_for_bootstrap, terminate_instance)

**Requirements Covered:**
- (New) List existing devbox instances by tag
- (New) Connect to running instance or resume stopped instance
- (New) Terminate/remove instances
- (New) Wait for bootstrap completion before connecting

**Success Criteria:**
1. Running `./run-devbox.sh` with existing devbox instances shows list and prompts for action
2. User can select a running instance to connect to (skips launch)
3. User can select a stopped instance to resume
4. User can terminate an instance from the list
5. Fresh launches wait for bootstrap completion before starting session

**Dependencies:** Phase 5 (requires bootstrap marker for completion detection)

---

## Phase 8: VPC Selection Menu

**Goal:** Present users with a list of VPCs that meet SSM requirements instead of requiring manual VPC_ID configuration.

**Plans:** 2 plans

Plans:
- [x] 08-01-PLAN.md - VPC discovery helpers and SSM connectivity validation functions
- [x] 08-02-PLAN.md - VPC selection menu and main() integration

**Requirements Covered:**
- (New) List VPCs with DNS support enabled
- (New) Filter VPCs that can support SSM connectivity
- (New) Interactive VPC selection menu

**Success Criteria:**
1. Script lists available VPCs with DNS settings
2. User can select a VPC from the list
3. Script validates VPC has required SSM connectivity (endpoints or NAT)
4. Selected VPC is used for instance launch

**Dependencies:** Phase 2 (requires VPC/security group setup)

---

## Phase 9: Instance Naming

**Goal:** Improve instance naming to include user identity and project context so users can identify their instances in AWS console.

**Plans:** 1 plan

Plans:
- [x] 09-01-PLAN.md - Add build_instance_name() helper and update config.env.example documentation

**Requirements Covered:**
- (New) Include username/owner in instance Name tag
- (New) Include project folder name in instance Name tag
- (New) Make instances identifiable in multi-user/multi-project environments

**Success Criteria:**
1. Instance Name tag includes owner identifier
2. Instance Name tag includes project/folder context
3. Instances from different projects are distinguishable in AWS console

**Dependencies:** Phase 3 (requires instance provisioning)

---

## Phase 10: Menu Display Formatting

**Goal:** Improve instance menu display to show options vertically instead of wrapping horizontally, making selection clearer.

**Plans:** 1 plan

Plans:
- [x] 10-01-PLAN.md - Fix menu display formatting for better readability

**Requirements Covered:**
- (New) Menu options display vertically, one per line
- (New) Consistent formatting across all menu states

**Success Criteria:**
1. Menu options display one per line (not wrapped horizontally)
2. Instance list remains readable with long instance names
3. All menu states (with instances, empty, terminate sub-menu) format consistently

**Dependencies:** Phase 7 (requires instance menu)

---
*Created: 2026-02-13*
*Last updated: 2026-02-19 (Phase 10 added)*
