# EC2 Devbox Provisioning Tool: Feature Analysis

## Executive Summary

This document analyzes features for an EC2 devbox provisioning tool with AWS SSM Session Manager, categorizing them into table stakes (must-haves), differentiators (competitive advantages), and anti-features (complexity traps to avoid).

**Project Context:**
- Mac-driven CLI tool provisioning temporary EC2 instances
- Connection via AWS SSM Session Manager (no SSH, no inbound ports)
- Core workflow: launch → bootstrap Claude Code → connect → auto-stop on exit
- Resume workflow for reconnecting to stopped instances
- Configuration via config.env file

---

## Table Stakes Features

These are non-negotiable features. Users will abandon the tool without them.

### 1. Credential Validation

| Aspect | Details |
|--------|---------|
| **Complexity** | Low |
| **Dependencies** | None |
| **Why Essential** | "CLI tools often spit out error messages that were 'human-unreadable'" - users need clear feedback when credentials are missing or invalid |

**Must Include:**
- AWS credential detection (environment vars, ~/.aws/credentials, IAM roles)
- Clear error messages with resolution steps ("AWS credentials not found. Run `aws configure` or set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY")
- Region validation
- Permissions check for required IAM actions (ec2:*, ssm:*, iam:PassRole)
- Session Manager plugin installation check

**Implementation Notes:**
- Fail fast with actionable errors
- Check credentials before any AWS API calls
- Validate both IAM user and assumed role scenarios

### 2. Instance Lifecycle Management

| Aspect | Details |
|--------|---------|
| **Complexity** | Medium |
| **Dependencies** | Credential validation |
| **Why Essential** | Core functionality - "boot (launch instances), destroy (terminate), start/stop instances" are expected by users |

**Must Include:**
- **Launch**: Create new EC2 instance with SSM agent
- **Stop**: Graceful shutdown preserving EBS volumes
- **Resume**: Start stopped instances
- **Terminate**: Full cleanup of instance and associated resources
- **Status**: Show current instance state

**Implementation Notes:**
- Use SSM-ready AMIs (Amazon Linux 2, Ubuntu 16.04+ have agent pre-installed)
- Attach IAM role with AmazonSSMManagedInstanceCore policy
- Wait for instance to reach "running" state AND SSM agent to register before connecting
- Handle state transitions gracefully (pending → running, stopping → stopped)

### 3. Connection Establishment

| Aspect | Details |
|--------|---------|
| **Complexity** | Medium |
| **Dependencies** | Instance lifecycle, Session Manager plugin |
| **Why Essential** | "Session Manager helps you improve your security posture by letting you close these inbound ports" - this is the core value proposition |

**Must Include:**
- SSM Session Manager connection (no SSH keys needed)
- Automatic retry on connection failure
- Connection timeout handling
- Clear status messages during connection establishment

**Prerequisites to Verify:**
- SSM Agent running on instance
- Instance IAM role has correct permissions
- Session Manager plugin installed locally
- Outbound 443 connectivity to SSM endpoints

**Implementation Notes:**
- Traffic is encrypted using TLS 1.2 with Sigv4 request signing
- Connection originates outbound from instance, so no inbound security group rules needed

### 4. Basic Error Handling

| Aspect | Details |
|--------|---------|
| **Complexity** | Low-Medium |
| **Dependencies** | All other features |
| **Why Essential** | "Error handling is a key blocker—CLIs often spit out error messages that come directly from the back-end system and provide little value" |

**Must Include:**
- Human-readable error messages (not raw AWS API errors)
- Error codes for scripting/automation
- Suggested resolution steps
- URL to documentation for complex issues

**Error Categories:**
- Credential/permission errors → "aws configure" or IAM policy guidance
- Network errors → Check VPC/subnet configuration
- Instance state errors → Current state and valid transitions
- SSM connection errors → Agent status, plugin installation

### 5. Auto-Stop on Exit

| Aspect | Details |
|--------|---------|
| **Complexity** | Low |
| **Dependencies** | Instance lifecycle |
| **Why Essential** | "48% of developers don't track and shut down idle resources" - cost optimization is expected behavior |

**Must Include:**
- Stop instance when SSH session ends
- Configurable behavior (stop vs. terminate vs. keep running)
- Clear messaging about cost implications

**Implementation Notes:**
- Default to stop (preserve data, minimize cost)
- Allow override for long-running tasks

---

## Differentiating Features

These features create competitive advantage but aren't required for basic functionality.

### 6. Private Subnet Support

| Aspect | Details |
|--------|---------|
| **Complexity** | High |
| **Dependencies** | VPC configuration knowledge |
| **Why Differentiating** | "With AWS PrivateLink, you can reduce the attack surface by using VPC endpoints instead of an internet gateway" - enterprise security requirement |

**Two Modes:**
1. **NAT Gateway Mode**: Instance in private subnet routes through NAT for SSM
2. **VPC Endpoints Mode**: No internet required, uses PrivateLink

**Required VPC Endpoints (if no NAT):**
- com.amazonaws.region.ssm
- com.amazonaws.region.ec2messages
- com.amazonaws.region.ssmmessages
- com.amazonaws.region.s3 (for agent updates)

**Implementation Notes:**
- Security group on VPC endpoint must allow port 443 from private subnet
- Higher complexity but enables zero-trust architectures
- Cost consideration: VPC endpoints have hourly charges

### 7. Multiple Networking Modes

| Aspect | Details |
|--------|---------|
| **Complexity** | Medium-High |
| **Dependencies** | Private subnet support |
| **Why Differentiating** | Flexibility for different organizational requirements |

**Modes:**
1. **Simple Mode**: Public subnet, public IP, direct SSM connection
2. **NAT Mode**: Private subnet with NAT gateway
3. **VPC Endpoint Mode**: Fully private, no internet egress

**Configuration:**
```
NETWORK_MODE=simple|nat|private
VPC_ID=vpc-xxx (optional, auto-detect or create)
SUBNET_ID=subnet-xxx (optional)
```

### 8. Extensible Bootstrap System

| Aspect | Details |
|--------|---------|
| **Complexity** | Medium |
| **Dependencies** | Instance lifecycle |
| **Why Differentiating** | "Dotfiles let you bring your personal configurations to every cloud environment" - personalization drives adoption |

**Bootstrap Stages:**
1. **Base Setup**: Install Claude Code, essential tools
2. **User Dotfiles**: Clone and apply user's dotfiles repo
3. **Project Setup**: Clone target repo, install dependencies
4. **Custom Scripts**: User-provided bootstrap scripts

**Implementation:**
```
DOTFILES_REPO=https://github.com/user/dotfiles
BOOTSTRAP_SCRIPT=./my-setup.sh
PROJECT_REPO=https://github.com/org/project
```

**Design Principles:**
- Modular stages that can be skipped
- Clear progress indicators for each stage
- Failures in optional stages don't block connection
- Cache common setup to speed subsequent boots

### 9. Instance Tagging and Discovery

| Aspect | Details |
|--------|---------|
| **Complexity** | Low |
| **Dependencies** | Instance lifecycle |
| **Why Differentiating** | "Tags enable you to categorize your AWS resources... you can quickly identify a specific resource based on the tags" |

**Default Tags:**
- `devbox:owner` = IAM user/role
- `devbox:created` = timestamp
- `devbox:tool` = tool name/version
- `devbox:project` = project name (if provided)

**Discovery Features:**
- List all instances created by this tool
- Filter by owner, project, status
- Show cost accumulation per instance

**Implementation Notes:**
- Use instance metadata service to read tags from within instance
- Enable tag propagation to EBS volumes

### 10. Instance Type Selection

| Aspect | Details |
|--------|---------|
| **Complexity** | Low |
| **Dependencies** | None |
| **Why Differentiating** | "Choosing the right instance type can reduce costs by 40% or more" |

**Options:**
- Preset profiles: small (t3.medium), medium (t3.large), large (t3.xlarge), gpu (g4dn.xlarge)
- Custom instance type override
- Spot instance support for significant savings (up to 90% discount)

**Spot Instance Considerations:**
- 2-minute interruption warning
- Best for stateless/fault-tolerant workloads
- Mix with on-demand for reliability

**Configuration:**
```
INSTANCE_TYPE=t3.large
USE_SPOT=true
SPOT_MAX_PRICE=0.10
```

### 11. Idle Detection and Auto-Shutdown

| Aspect | Details |
|--------|---------|
| **Complexity** | Medium |
| **Dependencies** | Instance lifecycle |
| **Why Differentiating** | "Implementing automated shutdown policies can reduce non-production costs by 70%" |

**Approaches:**
1. **Session-based**: Stop when last SSH session ends
2. **Time-based**: Stop after N hours regardless of activity
3. **Activity-based**: Monitor CPU/keyboard activity

**Configuration:**
```
AUTO_STOP_MINUTES=60
AUTO_STOP_TRIGGER=session|time|idle
```

### 12. Data Persistence Strategy

| Aspect | Details |
|--------|---------|
| **Complexity** | Medium-High |
| **Dependencies** | Instance lifecycle |
| **Why Differentiating** | "Any state not saved externally will be lost" - data loss is unacceptable |

**Options:**
1. **EBS Root Volume**: Preserved on stop, lost on terminate
2. **Separate Data Volume**: Survives instance termination
3. **EBS Snapshots**: Point-in-time backups before termination

**Best Practices:**
- Git push regularly (primary persistence mechanism)
- Home directory on persistent volume
- Snapshot before terminate
- Clear warnings about data loss scenarios

---

## Anti-Features

Features to deliberately NOT build to avoid complexity without value.

### 1. SSH Key Management

| Why NOT | Details |
|---------|---------|
| **Adds Complexity** | Key generation, distribution, rotation |
| **Similar Tools Get Wrong** | "Force users to manually edit configuration files or put keys/certificates in the right place" |
| **Better Alternative** | SSM Session Manager eliminates need for SSH keys entirely |

**Decision**: SSM-only connection. No SSH support.

### 2. Custom AMI Building

| Why NOT | Details |
|---------|---------|
| **Adds Complexity** | AMI build pipelines, cross-region replication, version management |
| **Slow Iteration** | AMI builds take 10-20 minutes |
| **Better Alternative** | Bootstrap scripts that run on standard AMIs |

**Decision**: Use standard AWS AMIs with bootstrap scripts. Allow AMI override for edge cases but don't build AMI management.

### 3. Multi-User Instance Sharing

| Why NOT | Details |
|---------|---------|
| **Adds Complexity** | User isolation, resource allocation, session management |
| **Security Concerns** | Shared instance means shared attack surface |
| **Unclear Value** | Dev workstations are personal by nature |

**Decision**: One instance per user. No sharing support.

### 4. Full VPC/Networking Provisioning

| Why NOT | Details |
|---------|---------|
| **Adds Complexity** | VPC, subnets, route tables, NAT gateways, internet gateways |
| **Org-Specific** | Every org has different networking requirements |
| **Better Alternative** | Work with existing VPCs or provide CloudFormation templates |

**Decision**: Assume VPC exists. Provide optional CloudFormation for reference setup.

### 5. IDE/Editor Integration

| Why NOT | Details |
|---------|---------|
| **Adds Complexity** | VS Code extensions, JetBrains plugins, editor-specific APIs |
| **Maintenance Burden** | IDE APIs change frequently |
| **Better Alternative** | CLI-first design works with any SSH-capable editor |

**Decision**: CLI-first. SSM port forwarding enables VS Code Remote SSH without custom integration.

### 6. Kubernetes/Container Orchestration

| Why NOT | Details |
|---------|---------|
| **Overkill** | Single-instance dev environment doesn't need orchestration |
| **Adds Complexity** | Cluster management, networking, storage classes |
| **Better Alternative** | Simple EC2 instance with Docker installed |

**Decision**: EC2-only. Docker available for container workflows.

### 7. Built-in Cost Tracking Dashboard

| Why NOT | Details |
|---------|---------|
| **Reinventing Wheel** | AWS Cost Explorer exists |
| **Maintenance Burden** | Pricing API integration, currency handling |
| **Limited Value** | Users can check AWS console |

**Decision**: Provide instance run-time estimates. Link to AWS Cost Explorer for details.

### 8. Multi-Cloud Support

| Why NOT | Details |
|---------|---------|
| **Massive Complexity** | Different APIs, authentication, networking models |
| **Diluted Focus** | Better to excel at AWS than be mediocre at multiple clouds |
| **Unclear Demand** | Most users are AWS-committed |

**Decision**: AWS-only. Consider GCP/Azure as separate tools if demand exists.

### 9. Complex Interactive Configuration Wizard

| Why NOT | Details |
|---------|---------|
| **Annoying UX** | "Worse is when tasks can be tweaked in myriad ways, leading to a combinatorial explosion" |
| **Slow** | Interactive prompts slow down experienced users |
| **Better Alternative** | Sensible defaults + config file + CLI overrides |

**Decision**: Smart defaults. Config file for persistence. CLI flags for one-off changes. No wizard.

### 10. Automatic Git Operations

| Why NOT | Details |
|---------|---------|
| **Risky** | Auto-commit/push can cause data loss or conflicts |
| **Opinionated** | Different users have different git workflows |
| **Better Alternative** | Remind users to push; don't automate |

**Decision**: Warn about uncommitted changes. Never auto-push.

---

## Feature Dependency Graph

```
Credential Validation
        │
        ▼
Instance Lifecycle ─────────────────┐
        │                           │
        ├── Auto-Stop on Exit       │
        │                           │
        ├── Instance Tagging ───────┼── Discovery
        │                           │
        ├── Instance Type Selection │
        │                           │
        └── Bootstrap System ◄──────┘
                │
                ▼
        Connection (SSM)
                │
                ▼
        ┌───────┴───────┐
        │               │
Private Subnet    Idle Detection
Support
        │
        ▼
Multiple Network
Modes
```

---

## Implementation Priority

### Phase 1: MVP (Table Stakes)
1. Credential Validation
2. Instance Lifecycle (launch, stop, terminate)
3. Connection Establishment
4. Basic Error Handling
5. Auto-Stop on Exit

### Phase 2: Usability
6. Instance Tagging and Discovery
7. Instance Type Selection
8. Extensible Bootstrap System

### Phase 3: Enterprise
9. Private Subnet Support
10. Multiple Networking Modes
11. Idle Detection
12. Data Persistence Strategy

---

## References

- [AWS SSM Session Manager Documentation](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager.html)
- [AWS SSM Security Best Practices](https://docs.aws.amazon.com/systems-manager/latest/userguide/security-best-practices.html)
- [AWS Tagging Best Practices](https://docs.aws.amazon.com/whitepapers/latest/tagging-best-practices/automated-infrastructure-activities.html)
- [VPC Endpoints for Systems Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html)
- [Managing Private EC2 Instances](https://repost.aws/knowledge-center/ec2-systems-manager-vpc-endpoints)
- [EC2 Spot Instances Guide](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-spot-instances.html)
- [DevPod AWS Provider](https://github.com/loft-sh/devpod-provider-aws)
- [jesperfj/devbox](https://github.com/jesperfj/devbox) - Similar EC2 devbox tool
- [CLI UX Patterns](https://lucasfcosta.com/2022/06/01/ux-patterns-cli-tools.html)
- [Command Line Interface Guidelines](https://clig.dev/)
- [Dotbot Bootstrap Tool](https://github.com/anishathalye/dotbot)
- [Coder - Self-hosted Codespaces Alternative](https://coder.com/blog/coder-the-github-codespaces-alternative)
