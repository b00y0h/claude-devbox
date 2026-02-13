# Phase 03: Instance Provisioning - Research

**Researched:** 2026-02-13
**Domain:** AWS EC2 instance provisioning, AMI lookup via SSM Parameter Store, EBS configuration
**Confidence:** HIGH

## Summary

Phase 3 launches an EC2 instance with SSM-ready configuration using AWS CLI. The core operation is `aws ec2 run-instances` with precise parameter configuration for network placement, IAM role attachment, storage, and tagging. Ubuntu 24.04 AMI resolution via SSM Parameter Store public parameters is the recommended approach for getting current AMIs without hardcoding.

**Primary recommendation:** Use `resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id` for AMI lookup, attach instance profile by name (not ARN), configure root volume via block-device-mappings, and use tag-specifications for instance and volume tags in a single call. Wait for instance state using `aws ec2 wait instance-running` before proceeding to SSM connection.

**Key insight:** The `resolve:ssm:` prefix in `--image-id` parameter causes AWS CLI to query SSM Parameter Store at runtime and use the returned value. This eliminates hardcoded AMI IDs and automatically uses the latest Ubuntu 24.04 LTS image for the region. Canonical publishes official Ubuntu AMI IDs to public SSM parameters at predictable paths.

## Standard Stack

### Core
| Library/Tool | Version | Purpose | Why Standard |
|--------------|---------|---------|--------------|
| AWS CLI | v2.x | EC2 instance provisioning | Official AWS tool, mature run-instances support |
| AWS EC2 API | Current | Instance launch and management | Core AWS service, stable API |
| AWS SSM Parameter Store | Current | AMI lookup via public parameters | Canonical publishes Ubuntu AMIs here, no hardcoding needed |
| Ubuntu 24.04 LTS | Noble Numbat | Base operating system | SSM agent pre-installed, 5 years support, gp3 default |

### Supporting
| Tool | Purpose | When to Use |
|------|---------|-------------|
| `aws ec2 wait` | Block until instance state achieved | Always - prevents race conditions in SSM connection |
| `aws ec2 describe-instances` | Query instance details and state | After launch to get instance ID, IP, state |
| jq | Parse AWS CLI JSON output | Extract specific fields from describe-instances |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| resolve:ssm parameter | Hardcoded AMI ID | Hardcoded breaks when AMI deprecated, requires manual updates per region |
| Block device mapping | Default AMI volumes | Can't control size, type (gp3), or DeleteOnTermination behavior |
| Instance profile by name | Instance profile by ARN | ARN requires account ID, name is cleaner and works across accounts |
| Tag-specifications at launch | create-tags after launch | Separate call creates race condition, tags might not appear immediately |

**Installation:**
```bash
# AWS CLI v2 already required from Phase 1
# No additional dependencies for Phase 3
```

## Architecture Patterns

### Recommended Script Structure
```
run-devbox.sh
├── validate_prerequisites()     # Phase 1
├── setup_iam_and_security()     # Phase 2
├── launch_instance()            # Phase 3 - NEW
│   ├── resolve_ami()
│   ├── build_run_instances_command()
│   └── wait_for_instance_running()
└── main()
```

### Pattern 1: SSM Parameter AMI Lookup with resolve:ssm
**What:** Use `resolve:ssm:` prefix to dynamically resolve AMI IDs from SSM Parameter Store
**When to use:** Always for Ubuntu and Amazon Linux - eliminates hardcoded AMI IDs

**Example:**
```bash
# Source: https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-systems-manager-parameter-to-find-AMI.html
# Ubuntu 24.04 LTS (Noble) with gp3
AMI_ID="resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"

aws ec2 run-instances \
  --image-id "$AMI_ID" \
  --instance-type t3.medium \
  ...
```

**Note:** User must have `ssm:GetParameters` permission for resolve:ssm to work. AWS CLI v2 handles the lookup transparently.

**Alternative syntax for version pinning:**
```bash
# Use specific parameter version (e.g., version 3)
AMI_ID="resolve:ssm:/path/to/parameter:3"
```

### Pattern 2: Idempotent Instance Provisioning
**What:** Check for existing instances before launching to avoid duplicates
**When to use:** When scripts might be run multiple times or need to support "resume" workflows

**Example:**
```bash
# Source: https://docs.aws.amazon.com/ec2/latest/devguide/ec2-api-idempotency.html
# Check for existing instance with specific Name tag
INSTANCE_ID=$(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=devbox" \
            "Name=instance-state-name,Values=running,stopped,stopping" \
  --query "Reservations[0].Instances[0].InstanceId" \
  --output text)

if [[ "$INSTANCE_ID" != "None" && -n "$INSTANCE_ID" ]]; then
  echo "Found existing instance: $INSTANCE_ID"
  # Use existing instance
else
  # Launch new instance
  INSTANCE_ID=$(aws ec2 run-instances ... --query "Instances[0].InstanceId" --output text)
fi
```

**Note:** This is application-level idempotency. AWS also supports API-level idempotency via `--client-token` parameter to prevent duplicate launches on retry.

### Pattern 3: Complete run-instances with All Configuration
**What:** Single run-instances call with network, storage, IAM, and tagging configuration
**When to use:** Always - atomic operation prevents partial configuration

**Example:**
```bash
# Source: https://docs.aws.amazon.com/cli/latest/reference/ec2/run-instances.html
INSTANCE_ID=$(aws ec2 run-instances \
  --image-id resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --instance-type "${INSTANCE_TYPE:-t3.medium}" \
  --subnet-id "$SUBNET_ID" \
  --security-group-ids "$SG_ID" \
  --iam-instance-profile Name=devbox-ssm-profile \
  --block-device-mappings "DeviceName=/dev/sda1,Ebs={VolumeSize=${DISK_GB:-50},VolumeType=gp3,DeleteOnTermination=true}" \
  --tag-specifications \
    "ResourceType=instance,Tags=[{Key=Name,Value=${INSTANCE_NAME:-devbox}},{Key=Owner,Value=${OWNER:-$USER}},{Key=created-at,Value=$(date -u +%Y-%m-%dT%H:%M:%SZ)}]" \
    "ResourceType=volume,Tags=[{Key=Name,Value=${INSTANCE_NAME:-devbox}-root},{Key=Owner,Value=${OWNER:-$USER}}]" \
  --no-associate-public-ip-address \
  --query "Instances[0].InstanceId" \
  --output text)

# Wait for instance to reach running state
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"
```

**Key parameters explained:**
- `--iam-instance-profile Name=...` - Use name, not ARN (cleaner)
- `--block-device-mappings` - Root volume (/dev/sda1 for Ubuntu) with size and type
- `--tag-specifications` - Tag both instance and volumes in one call
- `--no-associate-public-ip-address` - Explicit control (required for private subnet operation)
- `--query` and `--output text` - Extract just the instance ID for scripting

### Pattern 4: Wait for Instance State with aws ec2 wait
**What:** Use built-in AWS CLI wait commands instead of custom polling loops
**When to use:** Always after run-instances before attempting SSM connection

**Example:**
```bash
# Source: https://docs.aws.amazon.com/cli/latest/reference/ec2/wait/instance-running.html
# Wait for instance to reach running state
# Polls every 15 seconds, max 40 attempts (10 minutes)
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"

# For more detailed status (instance + system checks):
# aws ec2 wait instance-status-ok --instance-ids "$INSTANCE_ID"
# Note: instance-status-ok takes longer (waits for status checks to pass)
```

**Wait commands available:**
- `instance-running` - Instance state is "running" (fastest, use this for SSM)
- `instance-status-ok` - Instance status checks pass (slower, overkill for SSM)
- `instance-stopped` - Instance state is "stopped"
- `instance-terminated` - Instance state is "terminated"

### Pattern 5: Handle Public vs Private Subnet with Conditional Flag
**What:** Conditionally set `--associate-public-ip-address` based on subnet type
**When to use:** When supporting both public and private subnet deployment

**Example:**
```bash
# Build arguments array for cleaner conditional logic
RUN_INSTANCE_ARGS=(
  --image-id "$AMI_ID"
  --instance-type "$INSTANCE_TYPE"
  --subnet-id "$SUBNET_ID"
  --security-group-ids "$SG_ID"
  --iam-instance-profile Name=devbox-ssm-profile
)

# Conditionally add public IP flag
if [[ "${PUBLIC_IP:-false}" == "true" ]]; then
  RUN_INSTANCE_ARGS+=(--associate-public-ip-address)
else
  RUN_INSTANCE_ARGS+=(--no-associate-public-ip-address)
fi

# Launch instance
aws ec2 run-instances "${RUN_INSTANCE_ARGS[@]}" ...
```

**Note:** Per PROV-07, script should support "no public IP" operation. Default should be `--no-associate-public-ip-address` unless explicitly configured otherwise.

### Anti-Patterns to Avoid

- **Using hardcoded AMI IDs** - AMIs are region-specific and deprecated over time. Always use SSM parameter lookup.
- **Tagging after instance creation** - Race condition where tags might not appear before next operation. Use `--tag-specifications` at launch.
- **Polling instance state manually** - Use `aws ec2 wait` commands which handle retries, timeouts, and backoff correctly.
- **Omitting DeleteOnTermination for volumes** - Creates orphaned EBS volumes on instance termination, increasing costs.
- **Using ARN for instance profile** - Requires account ID in script, breaks portability. Use Name parameter.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| AMI ID lookup by region | Custom SSM query logic | `resolve:ssm:` prefix in --image-id | AWS CLI handles resolution, caching, and errors automatically |
| Instance state polling | Custom while loop with describe-instances | `aws ec2 wait instance-running` | Built-in retry logic, exponential backoff, proper timeout handling |
| JSON parsing for instance ID | grep/sed/awk on JSON | `--query` with `--output text` | JMESPath query is AWS CLI native, handles edge cases (no results, malformed JSON) |
| Tag creation timing | Separate create-tags calls | `--tag-specifications` at launch | Atomic operation, no race conditions, tags both instance and volumes |

**Key insight:** AWS CLI has mature, battle-tested functionality for common operations. Custom solutions miss edge cases like eventual consistency delays, API throttling, and regional differences.

## Common Pitfalls

### Pitfall 1: Missing ssm:GetParameters Permission
**What goes wrong:** Using `resolve:ssm:` in --image-id fails with permission error
**Why it happens:** User/role lacks permission to query SSM Parameter Store
**How to avoid:** Document that user needs `ssm:GetParameters` permission for AMI lookup
**Warning signs:** Error message: "User: arn:aws:iam::... is not authorized to perform: ssm:GetParameters"

**Fix:**
```bash
# Add to user/role policy:
{
  "Effect": "Allow",
  "Action": "ssm:GetParameters",
  "Resource": "arn:aws:ssm:*:*:parameter/aws/service/canonical/ubuntu/*"
}
```

### Pitfall 2: Wrong Device Name for Root Volume
**What goes wrong:** Block device mapping doesn't override root volume size
**Why it happens:** Ubuntu 24.04 uses /dev/sda1, not /dev/xvda or /dev/sda
**How to avoid:** Check AMI's default device name with describe-images before hardcoding
**Warning signs:** Instance launches with default 8GB root volume despite --block-device-mappings

**Correct device names by OS:**
- Ubuntu 24.04 (HVM): `/dev/sda1`
- Amazon Linux 2: `/dev/xvda`
- Older Ubuntu: `/dev/sda`

**Verification:**
```bash
# Query AMI to find root device name
aws ec2 describe-images \
  --image-ids resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --query "Images[0].RootDeviceName" \
  --output text
```

### Pitfall 3: Instance Running ≠ SSM Ready
**What goes wrong:** Connecting to SSM immediately after `instance-running` wait fails
**Why it happens:** Instance state is "running" but SSM agent hasn't registered with service yet
**How to avoid:** Add separate SSM agent polling (Phase 4 concern, not Phase 3)
**Warning signs:** `aws ssm start-session` fails with "TargetNotConnected" error

**Timeline:**
1. Instance state: pending → running (2-30 seconds)
2. SSM agent starts (10-60 seconds after running)
3. SSM agent registers with service (5-30 seconds after start)
4. Instance appears in SSM managed instances (eventual consistency, 0-10 seconds)

**Phase 3 responsibility:** Wait for instance-running only. Phase 4 handles SSM readiness.

### Pitfall 4: Subnet Without SSM Endpoints or NAT
**What goes wrong:** Instance launches successfully but SSM agent never registers
**Why it happens:** Private subnet has no route to SSM service endpoints
**How to avoid:** Validate subnet has either VPC endpoints (ssm, ssmmessages, ec2messages) or NAT gateway
**Warning signs:** Instance shows "running" but never appears in SSM managed instances list

**Requirements for SSM connectivity:**
- **Option A (preferred):** VPC endpoints for ssm, ssmmessages, ec2messages in subnet
- **Option B:** NAT gateway in public subnet + route table entry for 0.0.0.0/0 → NAT
- **Option C (fallback):** Public subnet with public IP (still no inbound rules needed)

**Detection (add to Phase 4, not Phase 3):**
```bash
# Check if subnet has VPC endpoints
aws ec2 describe-vpc-endpoints \
  --filters "Name=vpc-id,Values=$VPC_ID" \
            "Name=service-name,Values=com.amazonaws.$AWS_REGION.ssm" \
  --query "VpcEndpoints[0].VpcEndpointId"
```

### Pitfall 5: Instance Profile Not Ready Due to IAM Eventual Consistency
**What goes wrong:** run-instances fails with "Invalid IAM Instance Profile name" despite profile existing
**Why it happens:** Instance profile created in Phase 2 but IAM eventual consistency hasn't propagated
**How to avoid:** Phase 2 already includes 5-second sleep after instance profile creation (per prior decisions)
**Warning signs:** Error: "Value (...) for parameter iamInstanceProfile.name is invalid. Invalid IAM Instance Profile name"

**Already handled in Phase 2:**
```bash
# From Phase 2 patterns
aws iam create-instance-profile ...
sleep 5  # Allow IAM propagation
```

**Additional safety:** Check if instance profile exists before run-instances:
```bash
aws iam get-instance-profile --instance-profile-name devbox-ssm-profile >/dev/null 2>&1 || \
  error_exit "Instance profile devbox-ssm-profile not found. Run Phase 2 setup first."
```

### Pitfall 6: Forgetting to Tag Volumes
**What goes wrong:** EC2 volumes have no tags, making cost tracking difficult
**Why it happens:** Only tagged instance in --tag-specifications, not volumes
**How to avoid:** Include both ResourceType=instance and ResourceType=volume in tag-specifications
**Warning signs:** Instance has Name tag, but EBS volume shows as "unnamed" in AWS Console

**Correct approach:**
```bash
--tag-specifications \
  "ResourceType=instance,Tags=[{Key=Name,Value=devbox}]" \
  "ResourceType=volume,Tags=[{Key=Name,Value=devbox-root}]"
```

## Code Examples

Verified patterns from official sources:

### Complete Instance Launch Function
```bash
# Source: Combined from official AWS CLI docs and Ubuntu SSM parameter docs
launch_instance() {
  local instance_name="${INSTANCE_NAME:-devbox}"
  local instance_type="${INSTANCE_TYPE:-t3.medium}"
  local disk_gb="${DISK_GB:-50}"
  local owner="${OWNER:-$USER}"
  local created_at
  created_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  echo "Launching EC2 instance..."

  # Use SSM parameter for AMI lookup
  local ami_id="resolve:ssm:/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"

  # Launch instance with full configuration
  local instance_id
  instance_id=$(aws ec2 run-instances \
    --image-id "$ami_id" \
    --instance-type "$instance_type" \
    --subnet-id "$SUBNET_ID" \
    --security-group-ids "$SG_ID" \
    --iam-instance-profile Name=devbox-ssm-profile \
    --block-device-mappings "DeviceName=/dev/sda1,Ebs={VolumeSize=${disk_gb},VolumeType=gp3,DeleteOnTermination=true}" \
    --tag-specifications \
      "ResourceType=instance,Tags=[{Key=Name,Value=${instance_name}},{Key=Owner,Value=${owner}},{Key=created-at,Value=${created_at}}]" \
      "ResourceType=volume,Tags=[{Key=Name,Value=${instance_name}-root},{Key=Owner,Value=${owner}}]" \
    --no-associate-public-ip-address \
    --query "Instances[0].InstanceId" \
    --output text)

  if [[ -z "$instance_id" || "$instance_id" == "None" ]]; then
    error_exit "Failed to launch instance"
  fi

  success "Instance launched: $instance_id"

  # Wait for instance to reach running state
  echo "Waiting for instance to reach running state..."
  aws ec2 wait instance-running --instance-ids "$instance_id"

  success "Instance is running"
  echo "$instance_id"
}
```

### Query Instance Details After Launch
```bash
# Source: https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-instances.html
get_instance_details() {
  local instance_id=$1

  # Get instance details in one query
  aws ec2 describe-instances \
    --instance-ids "$instance_id" \
    --query "Reservations[0].Instances[0].{
      State:State.Name,
      PrivateIP:PrivateIpAddress,
      PublicIP:PublicIpAddress,
      Type:InstanceType,
      LaunchTime:LaunchTime
    }" \
    --output json
}
```

### Idempotent Launch with Check
```bash
# Source: Application-level idempotency pattern
provision_instance() {
  local instance_name="${INSTANCE_NAME:-devbox}"

  # Check for existing instance
  local existing_id
  existing_id=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=${instance_name}" \
              "Name=instance-state-name,Values=running,stopped,stopping" \
    --query "Reservations[0].Instances[0].InstanceId" \
    --output text)

  if [[ "$existing_id" != "None" && -n "$existing_id" ]]; then
    echo "Found existing instance: $existing_id"
    echo "$existing_id"
  else
    # Launch new instance
    launch_instance
  fi
}
```

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| Hardcoded AMI IDs per region | SSM Parameter Store with resolve:ssm | ~2018 | Eliminates AMI ID maintenance, auto-updates to latest |
| gp2 volumes | gp3 volumes (Ubuntu 24.04 default) | 2024 (Ubuntu 24.04) | 20% cheaper, better baseline performance (3000 IOPS, 125 MB/s) |
| Instance profile by ARN | Instance profile by Name | Always supported | Simpler, more portable scripts |
| Separate create-tags calls | tag-specifications at launch | ~2016 | Atomic operation, no race conditions |
| Custom polling loops | aws ec2 wait commands | AWS CLI v1 era | Built-in retry, backoff, timeout handling |

**Deprecated/outdated:**
- **Hardcoded AMI IDs:** Canonical publishes to SSM Parameter Store, use those
- **gp2 for new volumes:** gp3 is cheaper with same/better performance
- **ec2messages endpoint:** Not required for regions launched 2024+ (ssmmessages sufficient)

## Open Questions

1. **What happens if subnet has no internet connectivity (no endpoints, no NAT)?**
   - What we know: Instance launches successfully, appears in EC2 console
   - What's unclear: How long until SSM agent registration times out? Does it retry?
   - Recommendation: Document as prerequisite in README (Phase 6). Add troubleshooting guide to check VPC endpoints or NAT configuration. Phase 4 SSM polling should timeout gracefully.

2. **Should we verify AMI exists before run-instances?**
   - What we know: `resolve:ssm:` fails immediately if parameter doesn't exist
   - What's unclear: Is the error message clear enough for troubleshooting?
   - Recommendation: Trust AWS CLI error handling. resolve:ssm failure is self-explanatory. Don't add extra verification step.

3. **Should Phase 3 create or require SUBNET_ID from config?**
   - What we know: REQUIREMENTS.md lists SUBNET_ID as optional config. Phase 2 auto-detects default VPC.
   - What's unclear: Can we safely auto-select a subnet from default VPC? Which AZ?
   - Recommendation: If SUBNET_ID not in config, query default VPC's first subnet with `describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" --query "Subnets[0].SubnetId"`. Document that explicit SUBNET_ID is recommended for production.

## Sources

### Primary (HIGH confidence)
- [AWS CLI ec2 run-instances Reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/run-instances.html) - Official command documentation
- [Reference AMIs using Systems Manager Parameters](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-systems-manager-parameter-to-find-AMI.html) - resolve:ssm usage
- [Finding Ubuntu Images with SSM Parameter Store](https://discourse.ubuntu.com/t/finding-ubuntu-images-with-the-aws-ssm-parameter-store/15507) - Canonical's official parameter paths
- [Ubuntu on AWS: Find Ubuntu images](https://documentation.ubuntu.com/aws/aws-how-to/instances/find-ubuntu-images/) - Official Ubuntu documentation
- [IAM roles for Amazon EC2](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/iam-roles-for-amazon-ec2.html) - Instance profile attachment
- [Block device mappings for volumes](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/block-device-mapping-concepts.html) - EBS configuration
- [instance-running wait command](https://docs.aws.amazon.com/cli/latest/reference/ec2/wait/instance-running.html) - Wait pattern documentation
- [Amazon EC2 instance IP addressing](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-instance-addressing.html) - Public vs private IP configuration

### Secondary (MEDIUM confidence)
- [Using System Manager Parameter as an alias for AMI ID](https://aws.amazon.com/blogs/compute/using-system-manager-parameter-as-an-alias-for-ami-id/) - AWS blog post with examples
- [Ensuring idempotency in Amazon EC2 API requests](https://docs.aws.amazon.com/ec2/latest/devguide/ec2-api-idempotency.html) - API-level idempotency
- [Troubleshooting SSM Agent](https://docs.aws.amazon.com/systems-manager/latest/userguide/troubleshooting-ssm-agent.html) - SSM connectivity requirements
- [Status checks for Amazon EC2 instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/monitoring-system-instance-status-check.html) - Instance state lifecycle

### Tertiary (LOW confidence)
- None - all findings verified with official AWS and Ubuntu documentation

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH - AWS CLI and EC2 API are mature, stable, official tools
- Architecture patterns: HIGH - All patterns verified with official AWS CLI documentation and examples
- Pitfalls: HIGH - Common issues documented in AWS troubleshooting guides and community discussions
- Ubuntu SSM parameters: HIGH - Canonical publishes these officially to AWS SSM Parameter Store

**Research date:** 2026-02-13
**Valid until:** ~60 days (March 2026) - AWS CLI syntax and SSM parameter paths are stable; Ubuntu 24.04 LTS AMI paths will remain valid until EOL (2029)

**Phase 2 dependencies verified:**
- IAM role "devbox-ssm-role" created with AmazonSSMManagedInstanceCore policy
- Instance profile "devbox-ssm-profile" created and contains devbox-ssm-role
- Security group "devbox-sg" created with no inbound rules
- 5-second wait after instance profile creation for IAM eventual consistency

**Configuration from config.env (expected):**
- AWS_REGION - Required, already validated in Phase 1
- INSTANCE_TYPE - Optional, default t3.medium
- DISK_GB - Optional, default 50
- SUBNET_ID - Optional (Phase 3 will auto-detect if missing)
- INSTANCE_NAME - Optional, default "devbox"
- OWNER - Optional, default $USER
