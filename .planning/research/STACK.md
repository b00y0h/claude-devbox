# EC2 + SSM Devbox Provisioning Stack (2025)

Research for macOS-driven CLI tool that provisions temporary EC2 instances with AWS SSM Session Manager.

---

## 1. Shell Scripting Approach

### Recommendation: Bash 4.x+

**Why Bash:**
- Universal portability across macOS, Linux servers, and CI/CD systems
- POSIX-compliant, ensuring scripts work consistently without modification
- Pre-installed on virtually all target systems (macOS ships with Bash 3.2, but Homebrew provides 5.x)
- De facto standard for infrastructure automation and AWS CLI scripting

**Version Considerations:**
- macOS ships with Bash 3.2 (due to GPLv3 licensing)
- Install Bash 5.x via Homebrew for modern features: `brew install bash`
- Use `#!/usr/bin/env bash` shebang for portability
- Target Bash 4.0+ minimum for associative arrays if needed

**What NOT to use:**
- **Zsh** for the main script: Not pre-installed on remote servers or CI systems; array indexing differences (1-based vs 0-based) cause subtle bugs
- **Fish**: Incompatible syntax, not available by default anywhere
- **Python/Node**: Adds dependency management complexity; overkill for orchestration scripts
- **sh/POSIX**: Too limited for modern features like proper error handling

**Best Practice:**
```bash
#!/usr/bin/env bash
set -Eeuo pipefail
```

**Sources:**
- [Bash vs Zsh: Choosing Your Shell in 2025](https://medium.com/@awaleedpk/bash-vs-zsh-choosing-your-shell-in-2025-d6b9ed9d4354)
- [Zsh vs Bash | Better Stack Community](https://betterstack.com/community/guides/linux/zsh-vs-bash/)

---

## 2. AWS CLI Usage

### Recommendation: AWS CLI v2 (latest)

**Current Status:**
- AWS CLI v1 is in maintenance mode; AWS recommends migrating to v2
- v2 includes embedded Python, eliminating dependency issues
- v2 supports SSM parameter resolution directly in `run-instances` via `resolve:ssm:` prefix

**Installation (macOS):**
```bash
# Homebrew (recommended)
brew install awscli

# Or official installer
curl "https://awscli.amazonaws.com/AWSCLIV2.pkg" -o "AWSCLIV2.pkg"
sudo installer -pkg AWSCLIV2.pkg -target /
```

**Key Modern Patterns:**

1. **Direct SSM Parameter Resolution for AMI:**
```bash
aws ec2 run-instances \
  --image-id resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --instance-type t3.medium
```

2. **JSON Output Processing with `--query`:**
```bash
INSTANCE_ID=$(aws ec2 run-instances ... --query 'Instances[0].InstanceId' --output text)
```

3. **Waiters for State Changes:**
```bash
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"
aws ssm wait command-executed --command-id "$CMD_ID" --instance-id "$INSTANCE_ID"
```

**What NOT to use:**
- **AWS CLI v1**: Missing features, entering maintenance mode
- **External JSON parsers (jq)**: Use `--query` for simple extractions; reserve jq for complex transformations
- **Polling loops**: Use built-in waiters when available

**Sources:**
- [AWS CLI v2 Migration Guide](https://docs.aws.amazon.com/cli/latest/userguide/cliv2-migration.html)
- [CLI v1 Maintenance Mode Announcement](https://aws.amazon.com/blogs/developer/cli-v1-maintenance-mode-announcement/)

---

## 3. Session Manager Plugin

### Recommendation: session-manager-plugin 1.2.764.0 (latest)

**Current Version (as of 2025-11):** 1.2.764.0
- Minimum supported version: 1.1.17.0
- Requires AWS CLI 1.16.12+ (use v2 for best experience)

**Installation (macOS):**
```bash
# Homebrew (recommended - handles both Intel and Apple Silicon)
brew install --cask session-manager-plugin

# Verify installation
session-manager-plugin --version
```

**Alternative Installation (manual):**
```bash
curl "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/mac/sessionmanager-bundle.zip" -o "sessionmanager-bundle.zip"
unzip sessionmanager-bundle.zip
sudo ./sessionmanager-bundle/install -i /usr/local/sessionmanagerplugin -b /usr/local/bin/session-manager-plugin
```

**Usage Pattern:**
```bash
# Basic session start
aws ssm start-session --target "$INSTANCE_ID"

# With document for shell selection
aws ssm start-session --target "$INSTANCE_ID" \
  --document-name AWS-StartInteractiveCommand \
  --parameters command="bash -l"
```

**Installation Verification:**
```bash
# Plugin must be in PATH for AWS CLI to discover it
which session-manager-plugin
session-manager-plugin --version
```

**What NOT to use:**
- **Outdated plugin versions**: Features may fail silently
- **Manual downloads for CI**: Use Homebrew or package managers for reproducibility

**Sources:**
- [Session Manager Plugin Version History](https://docs.aws.amazon.com/systems-manager/latest/userguide/plugin-version-history.html)
- [Install Session Manager Plugin - macOS](https://docs.aws.amazon.com/systems-manager/latest/userguide/install-plugin-macos-overview.html)
- [Homebrew session-manager-plugin](https://formulae.brew.sh/cask/session-manager-plugin)

---

## 4. Bootstrap Delivery

### Recommendation: User-Data for Initial Setup, SSM Run Command for Post-Boot

**Strategy: Hybrid Approach**

| Phase | Method | Use Case |
|-------|--------|----------|
| Boot-time | user-data | SSM Agent config, essential packages, IAM setup |
| Post-boot | SSM Run Command | Claude Code installation, user-specific config |

**Why Hybrid:**
- User-data runs only on first boot (by default) - perfect for one-time setup
- SSM Run Command provides visibility, logging, and re-runability
- SSM Run Command can be triggered after instance is confirmed ready
- User-data has size limits (16KB); SSM documents have no practical limit

**User-Data Pattern:**
```bash
#!/bin/bash
set -ex

# Essential boot-time setup only
apt-get update
apt-get install -y curl unzip

# Signal readiness (optional: use SSM inventory or tags)
echo "Bootstrap phase 1 complete" > /var/log/bootstrap-complete
```

**SSM Run Command Pattern:**
```bash
# Wait for instance to be SSM-managed
aws ssm wait command-executed \
  --command-id "$(aws ssm send-command \
    --instance-ids "$INSTANCE_ID" \
    --document-name "AWS-RunShellScript" \
    --parameters 'commands=["echo ready"]' \
    --query 'Command.CommandId' --output text)" \
  --instance-id "$INSTANCE_ID"

# Run full bootstrap
aws ssm send-command \
  --instance-ids "$INSTANCE_ID" \
  --document-name "AWS-RunShellScript" \
  --parameters commands='["curl -fsSL https://example.com/bootstrap.sh | bash"]' \
  --timeout-seconds 600
```

**What NOT to use:**
- **User-data alone for everything**: No visibility, hard to debug, runs before SSM agent ready
- **SSM alone for everything**: Race condition - SSM agent might not be ready immediately
- **cloud-init phone-home**: Overly complex for simple bootstrapping

**Sources:**
- [EC2 User Data Documentation](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html)
- [How to Bootstrap EC2 with SSM](https://medium.com/@sajohnstone/how-to-bootstrap-ec2-with-ssm-2439c657d170)

---

## 5. AMI Selection

### Recommendation: SSM Public Parameters (Canonical Path)

**Why SSM Parameters:**
- Always returns the latest official AMI for the specified Ubuntu version
- No manual AMI ID updates needed
- Works across all regions automatically
- Canonical maintains these parameters officially

**Ubuntu AMI Parameter Paths:**

| Ubuntu Version | SSM Parameter Path |
|----------------|-------------------|
| 24.04 LTS (Noble) | `/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id` |
| 22.04 LTS (Jammy) | `/aws/service/canonical/ubuntu/server/22.04/stable/current/amd64/hvm/ebs-gp3/ami-id` |
| Ubuntu Pro 24.04 | `/aws/service/canonical/ubuntu/pro-server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id` |

**Usage - Direct Resolution (Recommended):**
```bash
# AWS CLI v2 resolves SSM parameter at launch time
aws ec2 run-instances \
  --image-id resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --instance-type t3.medium
```

**Usage - Pre-fetch AMI ID:**
```bash
# If you need the AMI ID before launch
AMI_ID=$(aws ssm get-parameter \
  --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --query 'Parameter.Value' --output text)
```

**Architecture Support:**
- AMD64: `.../amd64/hvm/ebs-gp3/ami-id`
- ARM64: `.../arm64/hvm/ebs-gp3/ami-id`

**SSM Agent Pre-installed:**
Ubuntu Server 18.04, 20.04, 22.04, and 24.04 LTS AMIs come with SSM Agent pre-installed.

**What NOT to use:**
- **`describe-images` with filters**: Slower, requires sorting by date, error-prone
- **Hardcoded AMI IDs**: Become stale, region-specific
- **Third-party AMI lookup services**: Unnecessary dependency

**Sources:**
- [Finding Ubuntu Images with SSM Parameter Store](https://discourse.ubuntu.com/t/finding-ubuntu-images-with-the-aws-ssm-parameter-store/15507)
- [Ubuntu AWS Documentation - Find Images](https://documentation.ubuntu.com/aws/aws-how-to/instances/find-ubuntu-images/)
- [AWS EC2 AMI SSM Parameters](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/finding-an-ami-parameter-store.html)

---

## 6. Config File Handling

### Recommendation: Validated Source with Security Checks

**Best Practice Pattern:**
```bash
#!/usr/bin/env bash
set -Eeuo pipefail

CONFIG_FILE="${CONFIG_FILE:-./config.env}"

load_config() {
    local config_path="$1"

    # Verify file exists
    if [[ ! -f "$config_path" ]]; then
        echo "Error: Config file not found: $config_path" >&2
        exit 1
    fi

    # Security: Check file permissions (should not be world-readable if contains secrets)
    local perms
    perms=$(stat -f "%Lp" "$config_path" 2>/dev/null || stat -c "%a" "$config_path")
    if [[ "${perms: -1}" != "0" ]]; then
        echo "Warning: Config file is world-readable. Consider: chmod 600 $config_path" >&2
    fi

    # Source with set -a to export all variables
    set -a
    # shellcheck source=/dev/null
    source "$config_path"
    set +a
}

validate_required_vars() {
    local required_vars=("AWS_REGION" "INSTANCE_TYPE" "DEVBOX_NAME")
    for var in "${required_vars[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            echo "Error: Required variable $var is not set in config" >&2
            exit 1
        fi
    done
}

load_config "$CONFIG_FILE"
validate_required_vars
```

**Config File Format (config.env):**
```bash
# Required
AWS_REGION=us-west-2
INSTANCE_TYPE=t3.medium
DEVBOX_NAME=my-devbox

# Optional with defaults
UBUNTU_VERSION=24.04
ROOT_VOLUME_SIZE=50
AUTO_STOP_MINUTES=60
```

**Security Considerations:**
- Add `config.env` to `.gitignore`
- Use `chmod 600 config.env` for files with sensitive data
- Never store AWS credentials in config files (use AWS CLI profiles)
- Validate all required variables before proceeding

**What NOT to use:**
- **`export $(cat .env)`**: Breaks on special characters, spaces in values
- **Unsanitized source**: Sourcing untrusted files executes arbitrary code
- **Environment variables for secrets**: Visible in process listings; use AWS Secrets Manager or Parameter Store

**Sources:**
- [Safely Loading .env Files in Bash](https://slhck.info/bash/2025/11/28/safe-env-file-loading-bash.html)
- [Managing Environment Variables Securely](https://www.linuxbash.sh/post/managing-environment-variables-securely)

---

## 7. Error Handling

### Recommendation: Comprehensive Trap Pattern

**Standard Error Handling Header:**
```bash
#!/usr/bin/env bash
set -Eeuo pipefail

# Cleanup function
cleanup() {
    local exit_code=$?

    # Perform cleanup (e.g., terminate instance on failure)
    if [[ -n "${INSTANCE_ID:-}" ]] && [[ $exit_code -ne 0 ]]; then
        echo "Cleaning up: terminating instance $INSTANCE_ID" >&2
        aws ec2 terminate-instances --instance-ids "$INSTANCE_ID" 2>/dev/null || true
    fi

    exit $exit_code
}

# Error handler with line number
on_error() {
    local exit_code=$?
    local line_no=$1
    local command="${BASH_COMMAND}"
    echo "Error on line $line_no: command '$command' exited with status $exit_code" >&2
}

# Register traps
trap cleanup EXIT
trap 'on_error $LINENO' ERR
```

**Shell Options Explained:**
| Option | Effect |
|--------|--------|
| `set -e` | Exit on any command failure |
| `set -E` | Inherit ERR trap in functions and subshells |
| `set -u` | Exit on undefined variable |
| `set -o pipefail` | Pipe fails if any command fails, not just last |

**Important Caveats:**

1. **Local Variable Assignment:**
```bash
# BAD: Exit status of failing_command is masked
f() { local var=$(failing_command); }

# GOOD: Separate declaration and assignment
g() { local var; var=$(failing_command); }
```

2. **Conditional Execution:**
```bash
# Commands in if/while conditions don't trigger ERR trap
if some_command; then  # Won't exit on failure - expected
    echo "success"
fi

# Use || true for intentional error suppression
risky_command || true
```

3. **Subshell Behavior:**
```bash
# ERR trap not inherited in command substitution without -E
result=$(some_command)  # -E ensures trap fires here too
```

**What NOT to use:**
- **No error handling**: Script continues after failures, causing cascading issues
- **`set -e` alone**: Need `-E` for function/subshell inheritance
- **Overcomplex try/catch patterns**: Bash isn't designed for this; keep it simple

**Sources:**
- [Bash Error Handling Patterns](https://www.howtogeek.com/bash-error-handling-patterns-i-use-in-every-script/)
- [Bash Error Handling with Trap](https://citizen428.net/blog/bash-error-handling-with-trap/)
- [BashFAQ/105 - set -e](https://mywiki.wooledge.org/BashFAQ/105)

---

## 8. IAM Permissions

### Instance Role (EC2 Side)

**Minimum Policy for SSM Session Manager:**
```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "ssm:UpdateInstanceInformation",
                "ssmmessages:CreateControlChannel",
                "ssmmessages:CreateDataChannel",
                "ssmmessages:OpenControlChannel",
                "ssmmessages:OpenDataChannel"
            ],
            "Resource": "*"
        }
    ]
}
```

**Recommended: Use AWS Managed Policy**
- `AmazonSSMManagedInstanceCore` - includes all needed permissions
- Attach to IAM instance profile for the EC2 instance

### User Permissions (Local CLI Side)

**Minimum for session start:**
```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "ssm:StartSession",
                "ssm:TerminateSession",
                "ssm:ResumeSession"
            ],
            "Resource": [
                "arn:aws:ec2:*:*:instance/*",
                "arn:aws:ssm:*:*:document/AWS-StartInteractiveCommand"
            ]
        }
    ]
}
```

**Sources:**
- [Configure Instance Permissions for SSM](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-instance-permissions.html)
- [Minimal IAM Permissions for SSM](https://www.nebulaworks.com/insights/posts/aws-ssm-session-manager/)

---

## Summary: Recommended Stack

| Component | Choice | Version/Notes |
|-----------|--------|---------------|
| Shell | Bash | 4.0+ (5.x via Homebrew) |
| AWS CLI | v2 | Latest via Homebrew |
| Session Plugin | session-manager-plugin | 1.2.764.0+ |
| AMI Discovery | SSM Parameters | Canonical paths |
| Bootstrap | User-data + SSM Run Command | Hybrid approach |
| Config | Sourced .env | With validation |
| Error Handling | `set -Eeuo pipefail` + traps | Cleanup on failure |
| Instance Access | SSM Session Manager | No SSH, no inbound ports |

---

## Quick Reference: Key Commands

```bash
# Check prerequisites
aws --version
session-manager-plugin --version
aws sts get-caller-identity

# Get latest Ubuntu 24.04 AMI
aws ssm get-parameter \
  --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --query 'Parameter.Value' --output text

# Launch with SSM parameter resolution
aws ec2 run-instances \
  --image-id resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --instance-type t3.medium \
  --iam-instance-profile Name=SSMInstanceProfile

# Connect via Session Manager
aws ssm start-session --target i-1234567890abcdef0
```
