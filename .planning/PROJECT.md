# Ephemeral Claude Code Devbox

## What This Is

A Mac-driven CLI tool that provisions temporary EC2 instances for Claude Code development, connecting via AWS SSM Session Manager instead of SSH. One command launches, bootstraps, and connects; exiting automatically stops the instance to minimize costs. Includes interactive VPC selection, instance discovery with resume/terminate menus, and vertical menu formatting for readability.

## Core Value

Secure, ephemeral dev environments with zero inbound ports — if SSM connection works and instance auto-stops on exit, everything else is refinement.

## Requirements

### Validated

- ✓ No inbound SSH — access exclusively via SSM Session Manager — v1.0
- ✓ One-command launch from macOS (`./run-devbox.sh`) — v1.0
- ✓ AWS credential validation from ~/.aws (respects AWS_PROFILE) — v1.0
- ✓ Dependency checks (aws CLI, session-manager-plugin) — v1.0
- ✓ Create/reuse IAM instance role with AmazonSSMManagedInstanceCore — v1.0
- ✓ Create/reuse security group with no inbound rules — v1.0
- ✓ Launch EC2 with configurable type, disk, AMI, subnet — v1.0
- ✓ Support "no public IP" operation (private subnet friendly) — v1.0
- ✓ Wait for EC2 running + SSM agent online before connecting — v1.0
- ✓ Interactive shell via `aws ssm start-session` — v1.0
- ✓ Auto-stop instance on session exit — v1.0
- ✓ Auto-stop on Ctrl+C / SIGINT / errors (trap handler) — v1.0
- ✓ Bootstrap script installs Claude Code (official method) — v1.0
- ✓ Bootstrap installs baseline tools (git, curl, jq, ripgrep, tmux, etc.) — v1.0
- ✓ config.env file with documented knobs — v1.0
- ✓ Resume workflow — restart stopped instance and reconnect — v1.0
- ✓ Clear status output at each stage — v1.0
- ✓ Actionable error messages on failure — v1.0
- ✓ README with prerequisites, config, troubleshooting — v1.0
- ✓ Instance discovery menu with connect/resume/terminate — v1.0 (Phase 7)
- ✓ Interactive VPC selection with SSM connectivity validation — v1.0 (Phase 8)
- ✓ Instance naming with owner/project identifiers — v1.0 (Phase 9)
- ✓ Vertical menu display for readability — v1.0 (Phase 10)

### Active

**v1.1 — Developer Workflow Enhancement**

- [ ] Idle detection and auto-shutdown (configurable timeout)
- [ ] Pricing display after session ends (runtime × hourly rate)
- [ ] Git-based project sync (detect remote from CWD, clone on instance)
- [ ] SSM port forwarding for local dev (web servers, MongoDB)

**Future (unscheduled)**

- [ ] Optional tooling toggles (Docker, Node.js, Python)
- [ ] Spot instance support for cost savings
- [ ] Session logging to CloudWatch/S3

## Current Milestone: v1.1 Developer Workflow

**Goal:** Enable full local development workflow on remote instance — sync code, access services, track costs, auto-manage idle resources.

**Target features:**
- Idle auto-shutdown with terminal activity detection
- Session cost display after disconnect
- Git clone from current directory's remote
- SSM port forwarding for web + database access

### Out of Scope

- Permanent bastion host — ephemeral only
- Multi-user tenancy — single developer per instance
- SSH key management — SSM replaces this entirely
- GUI/remote desktop — CLI shell only
- Full VPC provisioning — assume VPC exists; provide documentation for setup
- Multi-cloud support — AWS excellence first
- AMI baking/caching — bootstrap scripts more flexible

## Context

Shipped v1.0 with 1,319 LOC shell scripts.
Tech stack: Bash, AWS CLI, SSM Session Manager.
Core features: launch → bootstrap → connect → auto-stop lifecycle.

**Networking modes supported:**
- Mode A (preferred): Private subnet + VPC endpoints for SSM
- Mode B: Private subnet + NAT egress
- Mode C (fallback): Public subnet, no inbound rules, still SSM

## Constraints

- **Platform**: macOS only for v1 — relies on Homebrew for session-manager-plugin
- **Auth**: Must use existing ~/.aws credentials, never write secrets
- **Instance role**: Minimal — only AmazonSSMManagedInstanceCore policy
- **AMI**: Ubuntu LTS recommended (SSM agent pre-installed)

## Key Decisions

| Decision | Rationale | Outcome |
|----------|-----------|---------|
| SSM over SSH | InfoSec requirement, no inbound ports | ✓ Good |
| config.env over CLI flags | Easier to document, source, and version | ✓ Good |
| Ubuntu LTS default | SSM agent included, well-supported | ✓ Good |
| Stop (not terminate) on exit | Enables resume workflow | ✓ Good |
| Vertical menu display | Horizontal wrap was unreadable with long instance names | ✓ Good |
| Auto-select single VPC | Minimize friction for users with one qualifying VPC | ✓ Good |
| Typed ID for termination | Stronger confirmation for irreversible operations | ✓ Good |
| Bootstrap marker file | Enables wait_for_bootstrap to know when ready | ✓ Good |

---
*Last updated: 2026-02-19 after starting v1.1 milestone*
