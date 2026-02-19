# Technology Stack Additions for v2.0 Features

**Project:** Ephemeral Claude Code Devbox
**Researched:** 2026-02-19
**Milestone:** v2.0 - Developer workflow features

## Executive Summary

**NO new runtime dependencies required.** All four new features (idle auto-shutdown, pricing display, git sync, SSM port forwarding) use existing stack components: Bash 4+, AWS CLI v2, and SSM Session Manager plugin. This preserves the project's core design principle of zero external dependencies beyond AWS tooling.

## Existing Stack (v1.0 MVP - Validated)

| Technology | Version | Purpose | Already Required |
|------------|---------|---------|------------------|
| Bash | 4.0+ | Scripting runtime, orchestration | ✅ Yes (macOS default) |
| AWS CLI | v2 | EC2/IAM/SSM API access | ✅ Yes (prerequisite) |
| SSM Session Manager plugin | Latest | Interactive sessions | ✅ Yes (prerequisite) |
| Ubuntu | 24.04 LTS | EC2 instance OS | ✅ Yes (AMI) |
| SSM Agent | Pre-installed | Instance management | ✅ Yes (Ubuntu AMI) |

## Stack Additions for v2.0 Features

**Answer: NONE.** All new capabilities use existing tools.

### Feature 1: Idle Auto-Shutdown

**Capability:** Detect terminal inactivity and auto-stop EC2 instance

| Component | What's Used | Why No Addition Needed |
|-----------|-------------|------------------------|
| Idle detection | `who -u` command | Built into Ubuntu (coreutils package, pre-installed) |
| Threshold logic | Bash arithmetic | Bash 4+ already required |
| Instance stop | `aws ec2 stop-instances` | AWS CLI v2 already required |

**Implementation approach:**
- Background monitoring script runs on EC2 via SSM
- `who -u` shows idle time for ssm-user sessions
- Parse idle column (format: `HH:MM`, `.` for active, `old` for 60+ min)
- Trigger stop via AWS CLI when threshold exceeded

**Alternative considered:** TMOUT environment variable
- **Why not:** TMOUT terminates shell session (disconnects user)
- **Why idle detection:** Allows graceful warning + stop without forced disconnect
- **TMOUT use case:** User-configured auto-logout (separate from auto-stop)

### Feature 2: EC2 Pricing Display

**Capability:** Show hourly/monthly cost estimates for running instance

| Component | What's Used | Why No Addition Needed |
|-----------|-------------|------------------------|
| Instance metadata | `aws ec2 describe-instance-types` | AWS CLI v2 already required |
| Pricing data | `aws pricing get-products` | AWS CLI v2 already required |
| Spot pricing | `aws ec2 describe-spot-price-history` | AWS CLI v2 already required |
| JSON parsing | `jq` | Already installed in bootstrap.sh |

**Implementation approach:**

```bash
# Get instance specs (vCPU, memory) - NO PRICING
aws ec2 describe-instance-types \
  --instance-types t3.medium \
  --query 'InstanceTypes[0].[VCpuInfo.DefaultVCpus, MemoryInfo.SizeInMiB]'

# Get on-demand pricing via Pricing API
aws pricing get-products \
  --service-code AmazonEC2 \
  --filters Type=TERM_MATCH,Field=instanceType,Value=t3.medium \
            Type=TERM_MATCH,Field=location,Value="US East (N. Virginia)" \
            Type=TERM_MATCH,Field=tenancy,Value=Shared \
            Type=TERM_MATCH,Field=operatingSystem,Value=Linux \
  --format-version aws_v1 \
  --region us-east-1 \
  | jq -r '.PriceList[0] | fromjson | .terms.OnDemand[].priceDimensions[].pricePerUnit.USD'

# Get current spot price
aws ec2 describe-spot-price-history \
  --instance-types t3.medium \
  --product-descriptions "Linux/UNIX" \
  --start-time $(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S) \
  --query 'SpotPriceHistory[0].SpotPrice' \
  --output text
```

**Key requirements:**
- Pricing API region must be `us-east-1` (pricing service endpoint)
- Price List API requires `--format-version aws_v1`
- Nested JSON requires `jq` for parsing (already installed)
- Spot price history available for last 90 days only

**Confidence:** HIGH - AWS CLI v2 includes pricing commands, verified in official docs

### Feature 3: Git Sync from macOS

**Capability:** Detect local git remote URL and sync to EC2 instance

| Component | What's Used | Why No Addition Needed |
|-----------|-------------|------------------------|
| Remote detection | `git remote get-url origin` | git already on macOS |
| Alternative method | `git config --get remote.origin.url` | git config built-in |
| Remote sync | `aws ssm send-command` | AWS CLI v2 already required |
| Git clone on EC2 | `git clone <url>` | git installed in bootstrap.sh |

**Implementation approach (macOS side):**

```bash
# Detect git remote from current directory
if git rev-parse --git-dir > /dev/null 2>&1; then
  REMOTE_URL=$(git remote get-url origin 2>/dev/null || \
               git config --get remote.origin.url)

  if [[ -n "$REMOTE_URL" ]]; then
    # Send clone command to EC2 via SSM
    aws ssm send-command \
      --instance-ids "$INSTANCE_ID" \
      --document-name "AWS-RunShellScript" \
      --parameters "commands=[\"git clone $REMOTE_URL /home/ssm-user/project\"]"
  fi
fi
```

**Fallback behaviors:**
- If not in git repo: skip sync (no error)
- If no remote configured: skip sync
- If remote requires auth: user handles via SSH keys or tokens on EC2

**Confidence:** HIGH - git commands are standard across macOS/Linux

### Feature 4: SSM Port Forwarding

**Capability:** Forward ports from EC2 to localhost for service access

| Component | What's Used | Why No Addition Needed |
|-----------|-------------|------------------------|
| Port forwarding | `aws ssm start-session` with document | SSM plugin already required |
| Document name | `AWS-StartPortForwardingSession` | Built-in SSM document |
| Remote host forwarding | `AWS-StartPortForwardingSessionToRemoteHost` | Built-in SSM document |

**Implementation approach:**

```bash
# Forward port from EC2 to localhost
aws ssm start-session \
  --target "$INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["8080"], "localPortNumber":["8080"]}'

# Forward remote host through EC2 (e.g., RDS)
aws ssm start-session \
  --target "$INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters '{"host":["db.internal.com"],"portNumber":["5432"],"localPortNumber":["5432"]}'
```

**Requirements:**
- SSM Agent 2.3.672.0+ for basic port forwarding (Ubuntu 24.04 includes 3.x)
- SSM Agent 3.1.1374.0+ for remote host forwarding (Ubuntu 24.04 includes 3.x)
- Session Manager plugin on macOS (already required for interactive sessions)

**Limitations:**
- Port forwarding sessions don't support CloudWatch logging (AWS design)
- Requires managed instance already online (SSM agent registered)

**Confidence:** HIGH - Verified in AWS official documentation, part of SSM core features

## Stack Changes Summary

| Category | v1.0 MVP | v2.0 Additions | Change |
|----------|----------|----------------|--------|
| Runtime dependencies | Bash, AWS CLI v2, SSM plugin | (none) | **No change** |
| EC2 installed packages | git, curl, jq, ripgrep, tmux | (none) | **No change** |
| AWS services used | EC2, IAM, SSM | + Pricing API | **API addition only** |
| macOS prerequisites | AWS CLI, SSM plugin, Homebrew (optional) | (none) | **No change** |

## Why This Stack Works

### 1. Bash Arithmetic for Idle Detection
```bash
# Parse "who -u" idle time without external tools
idle_str=$(who -u | grep ssm-user | awk '{print $5}')
if [[ "$idle_str" =~ ^([0-9]+):([0-9]+)$ ]]; then
  hours=${BASH_REMATCH[1]}
  minutes=${BASH_REMATCH[2]}
  total_minutes=$((hours * 60 + minutes))
fi
```

### 2. AWS CLI Pricing API
- `aws pricing` commands available in AWS CLI v2 (no separate tool)
- Region-agnostic (pricing service in us-east-1, works for all regions)
- JSON output parsed with jq (already installed)

### 3. Git Standard Commands
- `git remote get-url` supported since Git 2.7.0 (2015)
- macOS ships Git 2.x+ (High Sierra onwards)
- Ubuntu 24.04 includes Git 2.43+

### 4. SSM Built-in Documents
- `AWS-StartPortForwardingSession` is managed by AWS (no local setup)
- SSM plugin handles protocol automatically
- Same tool used for interactive sessions (no new dependency)

## Integration Points

### Existing Scripts

| Script | v2.0 Integration |
|--------|------------------|
| `run-devbox.sh` | Add pricing display after instance launch, git sync before connect, port forwarding menu option |
| `bootstrap.sh` | No changes needed (git/jq already installed) |
| `config.env` | Add `IDLE_TIMEOUT_MINUTES`, `FORWARD_PORTS` (optional) |

### New Files (Bash only)

| File | Purpose | Dependencies |
|------|---------|--------------|
| `monitor-idle.sh` | Background idle detection on EC2 | who, aws cli (on EC2) |
| `show-pricing.sh` | Display cost estimates | aws pricing, jq |
| `sync-git.sh` | Sync git repo to EC2 | git, aws ssm |
| `forward-ports.sh` | Start port forwarding sessions | aws ssm |

## What NOT to Add

### Explicitly Rejected

| Technology | Why Not Needed |
|------------|----------------|
| Python/Node runtime | Bash handles all logic, AWS CLI does heavy lifting |
| CloudWatch Agent | SSM commands sufficient for idle monitoring |
| Custom SSM documents | Built-in documents cover all needs |
| Third-party pricing tools | AWS Pricing API is authoritative source |
| External idle detection daemons | `who -u` is lightweight and standard |
| Git credential managers | User responsibility (SSH keys, tokens) |

### Future Considerations (Out of Scope)

| Feature | Stack Requirement | Why Deferred |
|---------|------------------|--------------|
| Session logging to S3 | CloudWatch Logs, S3 bucket | PRD explicit future enhancement |
| GUI pricing dashboard | Web framework | CLI-first design principle |
| Automated git credential setup | GitHub CLI, secrets management | Security complexity |

## Verification Commands

```bash
# Verify stack components on macOS
aws --version              # Should show v2.x
session-manager-plugin     # Should show version
git --version              # Should show 2.7+
bash --version             # Should show 4.x+

# Verify stack components on EC2 (after bootstrap)
git --version              # Installed by bootstrap.sh
jq --version               # Installed by bootstrap.sh
who -u                     # Standard coreutils
aws --version              # Not installed on EC2 (not needed)
```

## Confidence Assessment

| Feature | Confidence | Source Verification |
|---------|------------|---------------------|
| Idle detection | HIGH | Ubuntu coreutils documentation, tested `who -u` output |
| Pricing API | HIGH | AWS official CLI reference, pricing service docs |
| Git sync | HIGH | Git documentation, standard commands |
| Port forwarding | HIGH | AWS SSM official documentation, verified requirements |

**Overall confidence:** HIGH - All capabilities use documented, stable features of required tools.

## Sources

### AWS Official Documentation
- [describe-spot-price-history — AWS CLI Reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-spot-price-history.html)
- [describe-instance-types — AWS CLI Reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-instance-types.html)
- [get-products — AWS CLI Pricing Reference](https://docs.aws.amazon.com/cli/latest/reference/pricing/get-products.html)
- [Start a session - AWS Systems Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)
- [Use port forwarding in AWS Systems Manager Session Manager](https://aws.amazon.com/blogs/mt/use-port-forwarding-in-aws-systems-manager-session-manager-to-connect-to-remote-hosts/)
- [New – Port Forwarding Using AWS System Manager Session Manager](https://aws.amazon.com/blogs/aws/new-port-forwarding-using-aws-system-manager-sessions-manager/)

### Linux/Git Documentation
- [Linux: TMOUT To Automatically Log Users Out - nixCraft](https://www.cyberciti.biz/faq/linux-tmout-shell-autologout-variable/)
- [User Idle Time - Unix Linux Community](https://www.unix.com/shell-programming-and-scripting/60003-user-idle-time.html)
- [Git - git-remote Documentation](https://git-scm.com/docs/git-remote)
- [Managing remote repositories - GitHub Docs](https://docs.github.com/en/get-started/getting-started-with-git/managing-remote-repositories)

### Community Resources
- [How to Use the AWS Price List API with Examples](https://pilotcore.io/blog/how-to-use-aws-price-list-api-examples)
- [How to Check Remote Origin URL of a Local Git Repository - GeeksforGeeks](https://www.geeksforgeeks.org/git/how-to-check-remote-origin-url-of-a-local-git-repository/)
