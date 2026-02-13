# Ephemeral Claude Code Devbox

## What This Is

A Mac-driven CLI tool that provisions temporary EC2 instances for Claude Code development, connecting via AWS SSM Session Manager instead of SSH. One command launches, bootstraps, and connects; exiting automatically stops the instance to minimize costs.

## Core Value

Secure, ephemeral dev environments with zero inbound ports — if SSM connection works and instance auto-stops on exit, everything else is refinement.

## Requirements

### Validated

(None yet — ship to validate)

### Active

- [ ] No inbound SSH — access exclusively via SSM Session Manager
- [ ] One-command launch from macOS (`./run-devbox.sh`)
- [ ] AWS credential validation from ~/.aws (respects AWS_PROFILE)
- [ ] Dependency checks (aws CLI, session-manager-plugin)
- [ ] Create/reuse IAM instance role with AmazonSSMManagedInstanceCore
- [ ] Create/reuse security group with no inbound rules
- [ ] Launch EC2 with configurable type, disk, AMI, subnet
- [ ] Support "no public IP" operation (private subnet friendly)
- [ ] Wait for EC2 running + SSM agent online before connecting
- [ ] Interactive shell via `aws ssm start-session`
- [ ] Auto-stop instance on session exit
- [ ] Auto-stop on Ctrl+C / SIGINT / errors (trap handler)
- [ ] Bootstrap script installs Claude Code (official method)
- [ ] Bootstrap installs baseline tools (git, curl, jq, ripgrep, tmux, etc.)
- [ ] Optional tooling toggles (Docker, Node.js, Python)
- [ ] config.env file with documented knobs
- [ ] Resume workflow — restart stopped instance and reconnect
- [ ] Clear status output at each stage
- [ ] Actionable error messages on failure
- [ ] README with prerequisites, config, troubleshooting

### Out of Scope

- Permanent bastion host — ephemeral only
- Multi-user tenancy — single developer per instance
- SSH key management — SSM replaces this entirely
- GUI/remote desktop — CLI shell only
- Session logging setup — audit-ready design, but config is future
- Port forwarding workflows — future enhancement
- AMI baking/caching — future optimization

## Context

**Why SSM?** InfoSec concerns about SSH exposure. Session Manager provides shell access without inbound ports, supports IAM-based access control, and enables session logging for compliance.

**Target user:** Developer on macOS with AWS CLI configured (~/.aws/credentials). Has permissions to create IAM roles, EC2 instances, security groups.

**Networking modes:**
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
| SSM over SSH | InfoSec requirement, no inbound ports | — Pending |
| config.env over CLI flags | Easier to document, source, and version | — Pending |
| Ubuntu LTS default | SSM agent included, well-supported | — Pending |
| Stop (not terminate) on exit | Enables resume workflow | — Pending |

---
*Last updated: 2026-02-13 after initialization*
