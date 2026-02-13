# EC2 + SSM Devbox Provisioning Architecture

This document outlines the architecture for a Mac-driven CLI tool that provisions temporary EC2 instances with AWS SSM Session Manager connectivity.

## 1. Component Breakdown

### 1.1 Mac-Side Orchestrator (`run-devbox.sh`)

The orchestrator is the main entry point that coordinates all provisioning activities. Its responsibilities include:

**Pre-flight checks:**
- Verify AWS CLI is installed and configured
- Verify Session Manager plugin is installed (`session-manager-plugin`)
- Validate AWS credentials and permissions
- Check for existing instances (resume workflow)

**Configuration loading:**
- Parse `config.env` for user preferences
- Apply defaults for unspecified values
- Validate configuration completeness

**AWS resource preparation:**
- Look up or create required IAM instance profile
- Resolve AMI ID (latest Amazon Linux 2023 or specified)
- Determine VPC/subnet (default VPC or specified)
- Verify or create security group (egress-only)

**Instance provisioning:**
- Generate user-data script (inline or reference bootstrap.sh)
- Call `aws ec2 run-instances` with all parameters
- Tag instance for identification and cleanup
- Wait for instance to reach "running" state

**SSM readiness:**
- Poll SSM for instance registration (`aws ssm describe-instance-information`)
- Wait for SSM agent to become online (typically 30-90 seconds after boot)
- Verify instance is ready to accept sessions

**Session establishment:**
- Launch `aws ssm start-session --target <instance-id>`
- Handle session termination gracefully
- Optionally terminate instance on session exit

**Resume workflow:**
- Check for existing tagged instances
- Verify instance is running and SSM-ready
- Skip provisioning if resumable instance exists

### 1.2 Bootstrap Script (`bootstrap.sh`)

The bootstrap script runs inside the EC2 instance via user-data. It executes as root on first boot only.

**System preparation:**
- Update system packages (`dnf update -y`)
- Set hostname for identification
- Configure timezone if specified

**Tool installation:**
- Install development tools (git, build-essential, etc.)
- Install language runtimes (Node.js, Python, Go, Rust, etc.)
- Install container tools (Docker, Podman)
- Install CLI tools (jq, yq, curl, wget, htop)

**User setup:**
- Create non-root development user
- Configure shell environment (bash/zsh)
- Set up dotfiles if provided
- Configure git identity

**Optional services:**
- Start Docker daemon
- Configure code-server or other IDE
- Mount EFS for persistent storage

**Signal completion:**
- Write completion marker file
- Optionally notify via SSM parameter or SNS

### 1.3 Configuration File (`config.env`)

The configuration file stores user preferences in shell-sourceable format.

```bash
# Instance Configuration
INSTANCE_TYPE="t3.medium"          # EC2 instance type
AMI_ID=""                          # Empty = latest Amazon Linux 2023
ROOT_VOLUME_SIZE="50"              # GB
SPOT_INSTANCE="false"              # Use spot for cost savings

# Network Configuration
VPC_ID=""                          # Empty = default VPC
SUBNET_ID=""                       # Empty = random public subnet
SECURITY_GROUP_ID=""               # Empty = create egress-only SG

# IAM Configuration
INSTANCE_PROFILE_NAME="DevboxSSMRole"  # IAM instance profile

# Identification
INSTANCE_NAME="my-devbox"          # Name tag for instance
OWNER_TAG=""                       # Owner identification

# Bootstrap Configuration
BOOTSTRAP_SCRIPT="bootstrap.sh"    # Path to bootstrap script
INSTALL_DOCKER="true"
INSTALL_NODEJS="true"
NODE_VERSION="20"
INSTALL_PYTHON="true"
PYTHON_VERSION="3.12"

# Lifecycle
AUTO_TERMINATE_HOURS="8"           # Auto-terminate after N hours (0=never)
TERMINATE_ON_EXIT="false"          # Terminate when session ends
```

### 1.4 AWS Resource Dependencies

#### IAM Resources

**Instance Profile/Role:**
- Trust relationship: EC2 service (`ec2.amazonaws.com`)
- Required managed policy: `AmazonSSMManagedInstanceCore`
- Optional policies based on needs:
  - `AmazonS3ReadOnlyAccess` (for artifact access)
  - `SecretsManagerReadWrite` (for secrets)
  - Custom policies for specific services

**User/Role permissions (for running the CLI tool):**
```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "ec2:RunInstances",
        "ec2:TerminateInstances",
        "ec2:DescribeInstances",
        "ec2:DescribeImages",
        "ec2:DescribeSecurityGroups",
        "ec2:DescribeSubnets",
        "ec2:DescribeVpcs",
        "ec2:CreateTags",
        "ec2:CreateSecurityGroup",
        "ec2:AuthorizeSecurityGroupEgress"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "ssm:StartSession",
        "ssm:TerminateSession",
        "ssm:DescribeInstanceInformation",
        "ssm:GetConnectionStatus"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": "arn:aws:iam::*:role/DevboxSSMRole"
    }
  ]
}
```

#### Security Group

**Egress-only security group (no inbound rules needed):**
- Outbound: Allow all (0.0.0.0/0, all ports)
- Inbound: None (SSM uses outbound connections)

This is a key security advantage of SSM - no inbound ports required.

#### VPC/Network Requirements

**For public subnets:**
- Instance gets public IP (or use NAT gateway)
- SSM agent connects outbound via internet

**For private subnets (optional):**
- Requires VPC endpoints:
  - `com.amazonaws.{region}.ssm`
  - `com.amazonaws.{region}.ssmmessages`
  - `com.amazonaws.{region}.ec2messages`
- Or NAT gateway for outbound internet access

---

## 2. Data Flow

### 2.1 Configuration Flow

```
config.env
    │
    ▼
┌───────────────────┐
│  run-devbox.sh    │
│  (source config)  │
└─────────┬─────────┘
          │
          │ Variables become shell vars
          ▼
┌───────────────────────────────────────────────────────────┐
│  AWS CLI calls with config values                         │
│  aws ec2 run-instances \                                  │
│    --instance-type $INSTANCE_TYPE \                       │
│    --image-id $AMI_ID \                                   │
│    --iam-instance-profile Name=$INSTANCE_PROFILE_NAME \   │
│    --user-data file://bootstrap.sh \                      │
│    --tag-specifications "Key=Name,Value=$INSTANCE_NAME"   │
└─────────┬─────────────────────────────────────────────────┘
          │
          │ API request with base64-encoded user-data
          ▼
┌───────────────────┐
│  EC2 Service      │
│  Launches instance│
└─────────┬─────────┘
          │
          │ Instance metadata service provides user-data
          ▼
┌───────────────────┐
│  cloud-init       │
│  Executes script  │
└───────────────────┘
```

### 2.2 Bootstrap Execution Flow

```
Instance Boot
     │
     ▼
┌─────────────────────────────────────┐
│ cloud-init retrieves user-data      │
│ from instance metadata              │
│ (http://169.254.169.254/latest/     │
│  user-data)                         │
└──────────────┬──────────────────────┘
               │
               ▼
┌─────────────────────────────────────┐
│ cloud-init executes bootstrap.sh    │
│ - Runs as root                      │
│ - Non-interactive (no prompts)      │
│ - Logs to /var/log/cloud-init*.log  │
└──────────────┬──────────────────────┘
               │
               ▼
┌─────────────────────────────────────┐
│ Bootstrap script:                   │
│ 1. Installs packages                │
│ 2. Configures system                │
│ 3. Sets up user environment         │
│ 4. Writes completion marker         │
└──────────────┬──────────────────────┘
               │
               ▼
┌─────────────────────────────────────┐
│ SSM Agent starts (pre-installed)    │
│ Registers with SSM service          │
└─────────────────────────────────────┘
```

### 2.3 SSM Session Establishment Flow

```
Mac (Client)                          AWS Cloud                              EC2 Instance
     │                                    │                                       │
     │ aws ssm start-session              │                                       │
     │ --target i-xxxxx                   │                                       │
     ├───────────────────────────────────►│                                       │
     │                                    │                                       │
     │    IAM authenticates request       │                                       │
     │    Validates StartSession perms    │                                       │
     │                                    │                                       │
     │◄───────────────────────────────────┤                                       │
     │   Returns WebSocket URL + token    │                                       │
     │                                    │                                       │
     │   Session Manager Plugin opens     │                                       │
     │   WebSocket connection             │                                       │
     ├───────────────────────────────────►│                                       │
     │                                    │  SSM service signals SSM Agent        │
     │                                    ├──────────────────────────────────────►│
     │                                    │                                       │
     │                                    │  Agent opens bidirectional channel    │
     │                                    │◄──────────────────────────────────────┤
     │                                    │                                       │
     │◄═══════════════════════════════════╪═══════════════════════════════════════╡
     │         Encrypted bidirectional session (TLS 1.2)                          │
     │═══════════════════════════════════►╪═══════════════════════════════════════╡
     │                                    │                                       │
```

**Key points:**
- SSM Agent initiates outbound HTTPS (443) connections
- No inbound ports needed on the instance
- All traffic is encrypted with TLS 1.2
- Session can optionally use KMS for additional encryption
- All commands logged to CloudWatch Logs or S3 (if configured)

---

## 3. Build Order Implications

### 3.1 Dependency Graph

```
                    ┌─────────────────┐
                    │  IAM Role       │
                    │  (SSM perms)    │
                    └────────┬────────┘
                             │
                             ▼
                    ┌─────────────────┐
                    │ Instance Profile│
                    └────────┬────────┘
                             │
    ┌────────────────────────┼────────────────────────┐
    │                        │                        │
    ▼                        ▼                        ▼
┌─────────┐          ┌─────────────┐          ┌─────────────┐
│ VPC     │          │ Security    │          │ Bootstrap   │
│ Subnet  │          │ Group       │          │ Script      │
└────┬────┘          └──────┬──────┘          └──────┬──────┘
     │                      │                        │
     └──────────────────────┼────────────────────────┘
                            │
                            ▼
                    ┌─────────────────┐
                    │  EC2 Instance   │
                    └────────┬────────┘
                             │
                             ▼
                    ┌─────────────────┐
                    │  SSM Session    │
                    └─────────────────┘
```

### 3.2 What Must Exist Before What

**Pre-requisites (before any provisioning):**
1. AWS account with appropriate permissions
2. AWS CLI installed and configured on Mac
3. Session Manager plugin installed on Mac

**Before instance launch:**
1. IAM role with SSM permissions must exist
2. Instance profile attached to the role must exist
3. Security group must exist (or be created)
4. VPC/subnet must exist (default VPC works)
5. Bootstrap script must be ready

**Before session start:**
1. Instance must be in "running" state
2. SSM agent must be registered and online
3. Instance profile must be attached and functional

### 3.3 Independent Components

These can be developed/tested in parallel:

- **Bootstrap script** - Can be tested independently using any EC2 instance
- **Configuration parsing** - Pure shell logic, no AWS dependencies
- **IAM setup** - Can be done via AWS Console or separate IaC
- **Security group creation** - Can be done ahead of time

### 3.4 Suggested Implementation Sequence

**Phase 1: Foundation (can be parallel)**
1. Create IAM role and instance profile (one-time setup)
2. Write and test bootstrap script on any EC2 instance
3. Define config.env structure and defaults

**Phase 2: Core Orchestrator**
1. Config loading and validation
2. Pre-flight checks (AWS CLI, SSM plugin, credentials)
3. AMI lookup (latest Amazon Linux 2023)
4. Basic `run-instances` call with hardcoded values

**Phase 3: Full Provisioning**
1. Security group creation/lookup
2. User-data integration
3. Instance tagging
4. Wait for instance running state

**Phase 4: SSM Integration**
1. Poll for SSM agent registration
2. Launch SSM session
3. Handle session termination

**Phase 5: Resume Workflow**
1. Check for existing instances by tag
2. Verify instance state
3. Connect to existing instance

**Phase 6: Polish**
1. Auto-termination scheduling
2. Cleanup on script exit
3. Better error handling
4. Logging and debugging

---

## 4. File Structure Recommendation

```
devbox/
├── run-devbox.sh              # Main orchestrator script (entry point)
├── resume-devbox.sh           # Resume/reconnect to existing instance
│                              # (or: run-devbox.sh --resume)
├── terminate-devbox.sh        # Explicitly terminate instance
│                              # (or: run-devbox.sh --terminate)
│
├── config.env                 # User configuration (gitignored)
├── config.env.example         # Example configuration template
│
├── lib/                       # Modular script functions
│   ├── aws.sh                 # AWS CLI wrapper functions
│   ├── ssm.sh                 # SSM-specific functions
│   ├── config.sh              # Config loading and validation
│   ├── preflight.sh           # Pre-flight checks
│   └── utils.sh               # Logging, error handling, colors
│
├── bootstrap/                 # Bootstrap scripts for EC2
│   ├── base.sh                # Core setup (packages, user)
│   ├── docker.sh              # Docker installation
│   ├── nodejs.sh              # Node.js installation
│   ├── python.sh              # Python installation
│   └── compose.sh             # Compose all bootstrap pieces
│
├── iam/                       # IAM setup (run once)
│   ├── setup-iam.sh           # Create role and instance profile
│   ├── trust-policy.json      # EC2 trust relationship
│   └── README.md              # IAM setup instructions
│
├── .planning/                 # Project planning docs
│   └── research/
│       └── ARCHITECTURE.md    # This document
│
├── .gitignore                 # Ignore config.env, *.log, etc.
└── README.md                  # Usage documentation
```

### 4.1 Separation of Concerns

| File/Directory | Responsibility |
|----------------|----------------|
| `run-devbox.sh` | Main entry point, orchestration flow |
| `lib/aws.sh` | AWS CLI calls, instance lifecycle |
| `lib/ssm.sh` | SSM polling, session management |
| `lib/config.sh` | Parse config.env, validate, apply defaults |
| `lib/preflight.sh` | Check dependencies (aws cli, ssm plugin) |
| `lib/utils.sh` | Logging, error handling, terminal colors |
| `bootstrap/` | Modular instance setup scripts |
| `iam/` | One-time IAM setup (separate workflow) |

### 4.2 Alternative: Single-File Approach

For simplicity, everything can be in one file:

```
devbox/
├── run-devbox.sh              # All logic in one script
├── bootstrap.sh               # Instance bootstrap
├── config.env                 # User configuration
├── config.env.example         # Template
└── README.md
```

This is easier to start with and can be refactored later.

### 4.3 Key Design Decisions

**Bootstrap script delivery:**
- **Option A**: Inline in user-data (simpler, self-contained)
- **Option B**: Upload to S3, download in user-data (for large scripts)
- **Recommendation**: Start with inline, refactor if needed

**Resume workflow:**
- **Option A**: Separate script (`resume-devbox.sh`)
- **Option B**: Flag on main script (`run-devbox.sh --resume`)
- **Recommendation**: Flag approach is more maintainable

**Instance lifecycle:**
- Store instance ID in local file (`.devbox-instance`)
- Use tags for identification across sessions
- Consider state file for multi-instance support

---

## References

- [AWS Systems Manager Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager.html)
- [EC2 User Data](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html)
- [Session Manager Instance Permissions](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-getting-started-instance-profile.html)
- [Start a Session](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)
- [Securing EC2 Access with SSM](https://thehiddenport.dev/posts/aws-securing-ec2-access-with-ssm/)
- [AWS SSM Session Manager Minimal IAM](https://www.nebulaworks.com/insights/posts/aws-ssm-session-manager/)
- [Example: jesperfj/devbox](https://github.com/jesperfj/devbox)
- [Example: tkglaser/aws-devbox](https://github.com/tkglaser/aws-devbox)
