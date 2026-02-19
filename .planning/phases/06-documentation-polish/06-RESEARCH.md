# Phase 6: Documentation & Polish - Research

**Researched:** 2026-02-19
**Domain:** Technical README documentation for a Bash CLI tool that provisions EC2 devboxes via AWS SSM
**Confidence:** HIGH

## Summary

Phase 6 produces a README.md that covers four required sections: Prerequisites, Configuration, Private Subnet Setup, and Troubleshooting. The codebase is fully implemented across Phases 1-7. The README must accurately describe the actual script behavior — not planned or aspirational behavior — so research focused on auditing every implemented detail.

The tool is a two-file system: `run-devbox.sh` (the Mac-side orchestrator) and `bootstrap.sh` (the instance setup script). All AWS resources are named with fixed names (`devbox-ssm-role`, `devbox-ssm-profile`, `devbox-sg`). Instance discovery, connect/resume/terminate via interactive menu, and bootstrap wait are all implemented in Phase 7. A README written before Phase 7 was completed would be wrong; this research audits the final state.

**Primary recommendation:** Write a single README.md that a fresh user can follow linearly: install prerequisites, clone repo, copy config, run `./run-devbox.sh`, and get a working Claude Code session. Include exact error messages the script produces in the Troubleshooting section.

## What the Script Actually Does (Behavioral Audit)

This section documents the actual, implemented behavior the README must accurately describe.

### Startup Flow

1. `./run-devbox.sh` (no args) — normal mode
2. Validates: AWS CLI installed → AWS credentials valid → session-manager-plugin installed (auto-installs via Homebrew if missing)
3. Loads `config.env` — creates from `config.env.example` if missing, prompts for `AWS_REGION` if not set
4. Validates config: checks `INSTANCE_TYPE` format (`family.size` regex) and `DISK_GB` is integer >= 8
5. Queries AWS for existing instances tagged `created-by=devbox` in `running` or `stopped` state
6. If instances exist: shows interactive numbered menu (Connect / Terminate / Launch new / Quit)
7. If no instances: proceeds to launch flow

### Launch Flow

1. Creates or reuses `devbox-ssm-role` (IAM role with `AmazonSSMManagedInstanceCore`)
2. Creates or reuses `devbox-ssm-profile` (instance profile linked to role)
3. Creates or reuses `devbox-sg` (security group, no inbound rules)
4. Launches EC2 with Ubuntu 24.04 via SSM parameter `resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id`
5. No public IP by default (`--no-associate-public-ip-address`)
6. Waits for instance `running` state, then polls SSM agent (exponential backoff 1s→2s→4s→8s→16s, max 120s)
7. Polls for bootstrap completion marker `/var/lib/devbox/bootstrap-complete` via SSM Run Command (poll every 15s, max 600s)
8. Registers `trap "cleanup_and_stop_instance '$instance_id'" EXIT` to stop instance on exit
9. Starts `aws ssm start-session --target $instance_id`

### Resume/Connect to Existing

- Running instance: checks SSM readiness, sets trap, starts session (no bootstrap wait — marker already exists)
- Stopped instance: starts it, waits for `running`, polls SSM, sets trap, starts session
- Explicit resume: `./run-devbox.sh resume <instance-id>` bypasses menu

### Session Exit Behavior

- User types `exit` or `Ctrl+D`: session ends, EXIT trap fires, `aws ec2 stop-instances` called (fire-and-forget, does not wait for stopped state)
- `Ctrl+C`: SIGINT propagated, EXIT trap fires (same stop behavior)
- Instance is **stopped** (not terminated) after session ends — persists for next run

### Bootstrap (bootstrap.sh)

- Runs as root via EC2 user-data on first boot only
- `apt-get update && apt-get upgrade -y`
- Installs: `git curl jq ripgrep tmux build-essential`
- Installs Claude Code: `curl -fsSL https://claude.ai/install.sh | bash`
- Copies `claude` binary from `/root/.local/bin/` to `/usr/local/bin/` for system-wide access (needed because SSM sessions run as `ssm-user`)
- Writes marker: `/var/lib/devbox/bootstrap-complete`
- Total bootstrap time: typically 3-8 minutes

### Configuration Variables (config.env.example)

| Variable | Required | Default | Notes |
|----------|----------|---------|-------|
| `AWS_REGION` | Yes | (prompted if missing) | e.g., `us-east-1` |
| `INSTANCE_TYPE` | No | `t3.medium` | Must match `family.size` pattern |
| `DISK_GB` | No | `50` | Integer >= 8 |
| `SUBNET_ID` | No | Auto-selected from VPC | Set for private subnet |
| `VPC_ID` | No | Default VPC | Required if no default VPC |
| `INSTANCE_NAME` | No | `devbox` | EC2 Name tag |
| `OWNER` | No | `$USER` | Owner tag |
| `PURPOSE` | No | `development` | Purpose tag |

Note: `AWS_PROFILE` is mentioned in PRD but **not in config.env.example** — the script respects it as an environment variable if already exported, but does not configure it. The `created-by=devbox` tag is hardcoded (not configurable).

### IAM Resources Created

Fixed names, created once, reused on subsequent runs:

- IAM Role: `devbox-ssm-role` — trust policy for `ec2.amazonaws.com`, policy `AmazonSSMManagedInstanceCore`
- Instance Profile: `devbox-ssm-profile` — linked to `devbox-ssm-role`
- Security Group: `devbox-sg` — no inbound rules, created in VPC

### Error Messages (Exact)

These are the actual error messages the script produces. The Troubleshooting section should list these:

- `AWS CLI not found. Install: brew install awscli`
- `AWS credentials not configured. Run: aws configure`
- `session-manager-plugin not found` (then auto-installs)
- `config.env.example not found. Cannot create configuration.`
- `Required config variable 'AWS_REGION' is not set. Edit config.env and set AWS_REGION.`
- `Invalid INSTANCE_TYPE '...'. Expected format: t3.medium, m5.xlarge, etc.`
- `Invalid DISK_GB '...'. Must be a positive integer >= 8.`
- `No default VPC found and VPC_ID not set in config.env. Please set VPC_ID in config.env.`
- `Security group devbox-sg has N inbound rule(s). Manual cleanup required: delete security group or remove inbound rules.`
- `SSM agent failed to register after 120s. Check VPC endpoints for SSM or ensure NAT gateway is configured.`
- `Bootstrap did not complete after 600s. Check /var/log/cloud-init-output.log on the instance.`
- `Failed to create IAM role devbox-ssm-role. Check IAM permissions.`

## Standard Stack

### Core
| Tool | Version | Purpose | Why Standard |
|------|---------|---------|--------------|
| Markdown | GitHub Flavored | README format | Universal — renders in GitHub, VS Code, terminals |
| Bash heredoc | n/a | Code block format | Standard for shell command documentation |

### Documentation Structure Pattern

For CLI tools that interact with AWS, the effective README structure is:

```
1. Overview (what it does, one sentence)
2. Prerequisites (exact install commands)
3. Quick Start (copy config → edit → run)
4. Configuration Reference (table of all options)
5. Advanced Usage (private subnets, resume, etc.)
6. Troubleshooting (error → cause → fix)
```

The "fresh user can succeed on first attempt" success criterion requires the README be ordered so a user can follow it top-to-bottom without jumping around.

## Architecture Patterns

### Pattern 1: Prerequisites Section Design

**What:** List every Mac-side dependency with its install command. Do not assume "they already have Homebrew" for the Homebrew install command.

**What to include:**
- AWS CLI v2 (`brew install awscli`)
- AWS credentials configured (`aws configure` or explain `~/.aws/`)
- session-manager-plugin — note that the script auto-installs this via Homebrew, but user still needs `aws` and credentials first
- Homebrew (for auto-install path) — note it's optional since script handles it, but mention it

**What NOT to include:**
- Docker (not required)
- Node.js (not required for running the script)
- jq on Mac (not required — the script uses AWS CLI's `--output text` and `--query` throughout, not jq on the Mac side)

### Pattern 2: Configuration Table

**Standard format for CLI tool config docs:**

```markdown
| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `AWS_REGION` | **Yes** | — | AWS region (e.g., `us-east-1`, `us-west-2`) |
| `INSTANCE_TYPE` | No | `t3.medium` | EC2 instance type |
```

**Key principle:** Bold "Yes" for required fields so they stand out. Include an example value for region fields. Note validation constraints (e.g., "must be `family.size` format").

### Pattern 3: Private Subnet Section Design

**The three networking modes** (from PRD and ARCHITECTURE.md):

- **Mode A (recommended):** Private subnet + VPC Interface Endpoints for SSM
- **Mode B:** Private subnet + NAT Gateway for outbound internet
- **Mode C (simplest):** Default/public subnet — SSM still works without public IP because the instance connects outbound

**Required VPC endpoints for Mode A** (three endpoints needed):
- `com.amazonaws.{region}.ssm`
- `com.amazonaws.{region}.ssmmessages`
- `com.amazonaws.{region}.ec2messages`

Each endpoint needs:
- Type: Interface
- Private DNS: enabled
- Security group inbound: TCP 443 from VPC CIDR (or instance SG)
- VPC DNS settings: `enableDnsSupport=true` AND `enableDnsHostnames=true`

**SUBNET_ID configuration:** Set `SUBNET_ID` in config.env to a specific private subnet. If omitted, the script auto-selects the first subnet from the VPC, which may be a public subnet.

### Pattern 4: Troubleshooting Checklist Design

**Effective troubleshooting section structure:**

```markdown
### Error: [exact error message from script]
**Cause:** [why it happens]
**Fix:** [specific command or action]
```

The actual script error messages are exact strings — document them verbatim so users can `Ctrl+F` to find their specific error.

**Top troubleshooting scenarios to cover:**

1. AWS CLI not installed / not found
2. Credentials not configured
3. No default VPC (must set `VPC_ID`)
4. SSM agent not registering after 120s (networking issue — VPC endpoints or NAT)
5. Bootstrap timeout after 600s (check `/var/log/cloud-init-output.log`)
6. Security group has inbound rules (manual cleanup required)
7. IAM permission denied creating role (need IAM permissions)
8. `session-manager-plugin` install fails (Homebrew path, Gatekeeper on macOS)
9. Instance visible in menu but session won't start (SSM agent offline)
10. `claude` command not found in session (bootstrap failed — check marker file)

### Anti-Patterns to Avoid

- **Out-of-order content:** Don't put Configuration before Prerequisites — users must have tools before they can configure anything
- **Generic troubleshooting:** "Check your IAM permissions" without saying which permissions. Be specific.
- **Stale error messages:** Copy the exact string from the script source, don't paraphrase
- **Undocumented behavior:** The script auto-creates config.env, prompts for AWS_REGION, and auto-installs the SSM plugin — these are UX features that belong in the README
- **Missing operational guidance:** Users need to know the instance is **stopped** not **terminated** after session exit — they can resume it
- **No IAM pre-req guidance:** Users without IAM permissions to create roles will hit `Failed to create IAM role`. The README should note what IAM permissions the operator needs

## Don't Hand-Roll

| Problem | Don't Build | Use Instead |
|---------|-------------|-------------|
| Networking mode detection | Logic to detect VPC type | Just document the three modes and how to configure SUBNET_ID |
| Troubleshooting wizard | Interactive diagnostic | Static checklist with specific error strings |
| Animated/generated docs | Doc generation from code | Write README manually — it's a one-file tool |

## Common Pitfalls

### Pitfall 1: Documenting What Was Planned, Not What Was Built

**What goes wrong:** Phase 5 in ARCHITECTURE.md mentioned tool toggles (`INSTALL_DOCKER`, `INSTALL_NODE`). These were v2 requirements, not implemented. bootstrap.sh only installs fixed baseline tools.

**How to avoid:** The README must only document what's in `config.env.example`. Do not document `INSTALL_DOCKER`, `INSTALL_NODE`, `AWS_PROFILE` in config.env, or any v2 feature.

**What IS in config.env.example:** `AWS_REGION`, `INSTANCE_TYPE`, `DISK_GB`, `SUBNET_ID`, `VPC_ID`, `INSTANCE_NAME`, `OWNER`, `PURPOSE`.

### Pitfall 2: Wrong Instance Behavior on Exit

**What goes wrong:** Documenting that the instance "terminates" on exit. The script **stops** the instance (preserves EBS volume, allows resume). `terminate_instance()` is only available via menu selection with confirmation.

**How to avoid:** Use "stop" not "terminate" when describing session exit behavior.

### Pitfall 3: Missing the "created-by" Tag

**What goes wrong:** Not explaining how the script discovers existing instances. Users who manually launch EC2 instances won't see them in the menu — only instances tagged `created-by=devbox`.

**How to avoid:** Briefly document that the menu shows only instances tagged `created-by=devbox` (set automatically by the script).

### Pitfall 4: Ignoring the Session User

**What goes wrong:** Documenting that Claude Code is installed at `/root/.local/bin/claude`. SSM sessions run as `ssm-user`, not root. The bootstrap copies `claude` to `/usr/local/bin/claude` for this reason.

**How to avoid:** README should note that Claude Code is available as `claude` in the session (system-wide install), not mention the `/root/.local/bin` detail.

### Pitfall 5: Missing VPC Default Requirement

**What goes wrong:** Not flagging that `VPC_ID` must be set if the AWS account has no default VPC. Many AWS accounts (especially org member accounts with service control policies) have default VPC disabled.

**How to avoid:** Flag `VPC_ID` as "Required if no default VPC" in the configuration table and include the specific error message in troubleshooting.

## Code Examples

### Quick Start Commands (from script behavior)

```bash
# 1. Clone and enter directory
git clone <repo> devbox && cd devbox

# 2. Make executable
chmod +x run-devbox.sh

# 3. Configure
cp config.env.example config.env
# Edit config.env to set AWS_REGION at minimum

# 4. Run
./run-devbox.sh
```

### Resume Explicit Mode

```bash
# Resume a specific instance directly (bypasses menu)
./run-devbox.sh resume i-0123456789abcdef0
```

### Checking Bootstrap Logs (troubleshooting)

```bash
# From within the SSM session:
cat /var/log/cloud-init-output.log

# Check if bootstrap completed:
cat /var/lib/devbox/bootstrap-complete
```

### AWS CLI Prerequisites Check

```bash
# Verify AWS CLI installed
aws --version

# Verify credentials configured
aws sts get-caller-identity

# Verify session-manager-plugin installed
session-manager-plugin --version
```

### VPC Endpoints for Private Subnet (Mode A)

```bash
# Create the three required VPC endpoints
for service in ssm ssmmessages ec2messages; do
  aws ec2 create-vpc-endpoint \
    --vpc-id <your-vpc-id> \
    --service-name com.amazonaws.<region>.$service \
    --vpc-endpoint-type Interface \
    --subnet-ids <private-subnet-id> \
    --security-group-ids <sg-id> \
    --private-dns-enabled
done
```

## State of the Art

| Old Approach | Current Approach | Impact |
|--------------|------------------|--------|
| Hard-coded AMI IDs | `resolve:ssm:` prefix in `--image-id` | No maintenance needed, always latest Ubuntu 24.04 |
| npm install for Claude Code | `curl -fsSL https://claude.ai/install.sh \| bash` | Official native installer (npm deprecated) |
| SSH for remote access | SSM Session Manager | No inbound ports, no key management |

## Open Questions

1. **Does a "no default VPC" account work end-to-end?**
   - What we know: The error message says "set VPC_ID in config.env"
   - What's unclear: Whether SUBNET_ID auto-selection works correctly if VPC_ID is set but SUBNET_ID is not
   - Recommendation: Document that when VPC_ID is set, SUBNET_ID should also be set for predictability

2. **What IAM permissions does the operator need?**
   - What we know: The script creates IAM roles, instance profiles, security groups, and EC2 instances
   - What's unclear: The minimum IAM policy for the human running the script was not formalized
   - Recommendation: Document the needed actions (`iam:CreateRole`, `iam:AttachRolePolicy`, `iam:CreateInstanceProfile`, `iam:AddRoleToInstanceProfile`, `ec2:RunInstances`, `ec2:CreateSecurityGroup`, `ssm:StartSession`, `ssm:SendCommand`, `ssm:DescribeInstanceInformation`)

3. **Is the created-by=devbox tag immutable?**
   - What we know: It's hardcoded in `launch_instance()`, not configurable
   - What's unclear: Whether users with multiple projects need to differentiate
   - Recommendation: Document it as fixed — it's the discovery key. Do not suggest it's configurable.

## Sources

### Primary (HIGH confidence)
- `/workspace/run-devbox.sh` — complete behavioral audit of all functions
- `/workspace/bootstrap.sh` — bootstrap behavior and installed tools
- `/workspace/config.env.example` — authoritative list of configuration variables
- `/workspace/.planning/REQUIREMENTS.md` — DOCS-01 through DOCS-04 definitions
- `/workspace/.planning/research/ARCHITECTURE.md` — VPC endpoint requirements (three endpoints named)
- `/workspace/.planning/research/PITFALLS.md` — Networking modes, common errors, troubleshooting scenarios

### Secondary (MEDIUM confidence)
- `/workspace/PRD.md` — original product requirements; some features (tool toggles) are v2 deferred
- `/workspace/.planning/research/SUMMARY.md` — stack decisions and anti-features

## Phase Planning Recommendations

### Structure

Phase 6 needs **one plan file** that produces one artifact: `README.md`. The README has four required sections (DOCS-01 through DOCS-04), but also needs a Quick Start and an overview to orient a fresh user.

**Recommended README outline:**

```
# Ephemeral Claude Code Devbox
[one-paragraph overview]

## Prerequisites
- AWS CLI v2
- AWS credentials
- Homebrew (for auto-install of session-manager-plugin)
- Appropriate AWS IAM permissions

## Quick Start
1. Clone repo
2. chmod +x run-devbox.sh
3. Copy config.env.example → config.env, set AWS_REGION
4. ./run-devbox.sh

## Configuration
[table of all config.env variables]

## Private Subnet Setup
[three modes, VPC endpoint instructions]

## Usage
[menu workflow, resume mode, terminate]

## Troubleshooting
[error-by-error checklist]
```

### Success Criteria Mapping

| Success Criterion | README Section | Notes |
|-------------------|----------------|-------|
| DOCS-01: Prerequisites with install commands | Prerequisites | Include `brew install awscli` and note plugin auto-installs |
| DOCS-02: Config options table | Configuration | All 8 variables from config.env.example |
| DOCS-03: Private subnet section | Private Subnet Setup | Three modes, VPC endpoint list |
| DOCS-04: Troubleshooting checklist | Troubleshooting | Map exact error strings to fixes |
| Fresh user succeeds on first attempt | All sections | Linear order, no forward references |

### Scope Boundaries

**In scope:**
- README.md with all four DOCS-0x sections
- Any minor polish fixes discovered during README writing (typos, missing newlines in script output) — these should be tiny

**Out of scope:**
- Adding new features (Docker toggles, Python installs) — those are v2
- Restructuring the script
- Adding tests or CI

## Metadata

**Confidence breakdown:**
- Script behavior: HIGH — read every function in run-devbox.sh and bootstrap.sh
- Configuration variables: HIGH — read config.env.example directly
- VPC endpoint names: HIGH — from ARCHITECTURE.md (three services: ssm, ssmmessages, ec2messages)
- IAM permissions for operator: LOW — not formalized anywhere in codebase, documented as open question

**Research date:** 2026-02-19
**Valid until:** This research is tied to the exact code state at time of writing. Valid until any changes to run-devbox.sh, bootstrap.sh, or config.env.example.
