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
- ✓ Pre-launch cost display with hourly/monthly estimates — v1.1 (Phase 11)
- ✓ Session cost tracking with end-of-session summary — v1.1 (Phase 11)
- ✓ In-session cost command via injected shell function — v1.1 (Phase 11)
- ✓ Port forwarding configuration via config.env and --ports flag — v1.1 (Phase 12)
- ✓ Background port forwarding with automatic cleanup — v1.1 (Phase 12)
- ✓ Configurable idle timeout in config.env — v1.1 (Phase 13)
- ✓ Idle auto-shutdown with wall warnings — v1.1 (Phase 13)
- ✓ Instance self-termination via IMDSv2 — v1.1 (Phase 13)

### Active

**v1.2 — Future Enhancements (unscheduled)**

- [ ] Git-based project sync (detect remote from CWD, clone on instance)
- [ ] Optional tooling toggles (Docker, Node.js, Python)
- [ ] Spot instance support for cost savings
- [ ] Session logging to CloudWatch/S3

### Out of Scope

- Permanent bastion host — ephemeral only
- Multi-user tenancy — single developer per instance
- SSH key management — SSM replaces this entirely
- GUI/remote desktop — CLI shell only
- Full VPC provisioning — assume VPC exists; provide documentation for setup
- Multi-cloud support — AWS excellence first
- AMI baking/caching — bootstrap scripts more flexible

## Context

Shipped v1.1 with ~2,400 LOC shell scripts.
Tech stack: Bash, AWS CLI, SSM Session Manager, IMDSv2.
Core features: launch → bootstrap → connect → port-forward → idle-monitor → auto-stop lifecycle.
v1.1 adds: cost visibility, port forwarding, idle auto-shutdown.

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
| Hardcoded pricing table | Simpler than AWS API, covers common types | ✓ Good |
| awk for decimal arithmetic | More portable than bc, universally available | ✓ Good |
| Wall command for warnings | Standard Unix broadcast to all terminals | ✓ Good |
| IMDSv2 for instance ID | Required by modern AWS security policies | ✓ Good |
| TMOUT for idle detection | More reliable than PTY monitoring | ✓ Good |
| SSM session preferences | Auto-start bash shell, cleaner UX | ✓ Good |
| Non-fatal injection | Cost/idle monitor failures don't block sessions | ✓ Good |

---
*Last updated: 2026-02-23 after v1.1 milestone*
