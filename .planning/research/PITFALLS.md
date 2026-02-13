# EC2 + SSM Devbox Provisioning: Common Pitfalls

This document catalogs critical mistakes to avoid when building a Mac-driven CLI tool that provisions temporary EC2 instances with AWS SSM Session Manager connectivity.

---

## Table of Contents

1. [SSM-Specific Pitfalls](#ssm-specific-pitfalls)
2. [EC2 Provisioning Pitfalls](#ec2-provisioning-pitfalls)
3. [Shell Scripting Pitfalls](#shell-scripting-pitfalls)
4. [Cost/Cleanup Pitfalls](#costcleanup-pitfalls)
5. [Implementation Phase Mapping](#implementation-phase-mapping)

---

## SSM-Specific Pitfalls

### 1. SSM Agent Not Ready (Timing Issues)

**The Problem:**
After launching an EC2 instance, the SSM agent needs time to start and register with AWS Systems Manager. Attempting to start a session immediately will fail with `TargetNotConnected`.

**Warning Signs:**
- `TargetNotConnected` errors when calling `aws ssm start-session`
- Instance appears in EC2 console but not in `aws ssm describe-instance-information`
- Sporadic connection failures on fast machines/networks

**Prevention Strategy:**
1. **Implement polling with exponential backoff:**
   ```bash
   until aws ssm describe-instance-information \
     --filters "Key=InstanceIds,Values=${INSTANCE_ID}" \
     --query 'InstanceInformationList[0].AgentVersion' \
     --output text | grep -q '^[0-9]'; do
     sleep $((attempt * 5))
     ((attempt++))
   done
   ```

2. **Use `aws ssm wait`-style logic** (note: SSM doesn't have native waiters, so you must implement polling)

3. **Set reasonable timeouts** (typically 60-120 seconds for agent registration)

4. **Verify prerequisites before attempting connection:**
   - Instance is in `running` state
   - Instance passes status checks
   - SSM agent version is reported

**Implementation Phase:** Core provisioning logic (Phase 2-3)

---

### 2. Missing IAM Permissions

**The Problem:**
SSM requires specific IAM permissions on both the instance role and the user/role executing CLI commands. Missing permissions result in cryptic failures.

**Warning Signs:**
- `AccessDeniedException` on `ssm:StartSession`
- Instance not appearing in managed instances list
- Session starts but immediately disconnects
- KMS key permission errors if session encryption is enabled

**Prevention Strategy:**

**Instance Role must have:**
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
        "ssmmessages:OpenDataChannel",
        "ec2messages:AcknowledgeMessage",
        "ec2messages:DeleteMessage",
        "ec2messages:FailMessage",
        "ec2messages:GetEndpoint",
        "ec2messages:GetMessages",
        "ec2messages:SendReply"
      ],
      "Resource": "*"
    }
  ]
}
```

**Or use the managed policy:** `AmazonSSMManagedInstanceCore`

**User/CLI Role must have:**
- `ssm:StartSession` on the target instance
- `ssm:TerminateSession` for cleanup
- `ssm:ResumeSession` if reconnection is needed

**Validation approach:**
1. Use `aws iam simulate-principal-policy` to pre-check permissions
2. Create IAM resources with Terraform/CloudFormation for consistency
3. Document minimum required permissions clearly

**Implementation Phase:** Infrastructure setup (Phase 1)

---

### 3. Network Path Failures (VPC Endpoints / NAT)

**The Problem:**
SSM requires HTTPS (port 443) connectivity to AWS endpoints. In private subnets, this requires either NAT Gateway or VPC Endpoints.

**Warning Signs:**
- `TargetNotConnected` despite correct IAM permissions
- SSM agent logs show connection timeouts
- Works in public subnets but fails in private
- `ssm-cli get-diagnostics` shows connectivity failures

**Prevention Strategy:**

**Required VPC Endpoints for private subnets (no NAT):**
- `com.amazonaws.<region>.ssm`
- `com.amazonaws.<region>.ssmmessages`
- `com.amazonaws.<region>.ec2messages`

**Endpoint Security Group Requirements:**
```
Inbound: TCP 443 from VPC CIDR (or instance security group)
```

**DNS Requirements:**
- VPC must have `enableDnsSupport: true`
- VPC must have `enableDnsHostnames: true`
- Endpoint must have `privateDnsEnabled: true`

**Validation approach:**
1. Check VPC attributes before provisioning
2. Verify endpoint existence and configuration
3. Use VPC Reachability Analyzer for debugging
4. Test connectivity: `curl -s https://ssm.<region>.amazonaws.com`

**Implementation Phase:** Network configuration (Phase 1)

---

### 4. Session Manager Plugin Version Mismatches

**The Problem:**
The Session Manager plugin for AWS CLI must be installed and compatible with both AWS CLI and the SSM agent on the instance.

**Warning Signs:**
- `SessionManagerPlugin is not found` error
- Sessions start but exhibit strange behavior
- Port forwarding fails silently
- Plugin works in terminal but not from script (PATH issues)

**Prevention Strategy:**

**Minimum versions:**
- Session Manager plugin: 1.1.17.0 (recommended: 1.2.0.0+)
- AWS CLI: 1.16.12+

**macOS-specific issues:**
- Plugin is not Apple-notarized; users must bypass Gatekeeper
- Homebrew installation path may not be in PATH for subprocesses

**Pre-flight checks:**
```bash
# Check plugin exists
session-manager-plugin --version

# Check plugin is accessible from AWS CLI
aws ssm start-session --target i-dummy --dry-run 2>&1 | grep -v "not found"

# Verify PATH includes plugin location
which session-manager-plugin
```

**PATH considerations for scripts:**
```bash
# Explicitly add known plugin locations
export PATH="/usr/local/sessionmanagerplugin/bin:$PATH"
export PATH="/opt/homebrew/bin:$PATH"  # Apple Silicon Homebrew
```

**Implementation Phase:** Pre-flight validation (Phase 2)

---

## EC2 Provisioning Pitfalls

### 5. AMI Availability Across Regions

**The Problem:**
AMI IDs are region-specific. An AMI that works in `us-east-1` will not exist in `eu-west-1`. Public AWS AMIs have different IDs per region.

**Warning Signs:**
- `InvalidAMIID.NotFound` errors when switching regions
- Hard-coded AMI IDs in configuration
- "The AMI might no longer exist or may be specific to another account or Region"

**Prevention Strategy:**

**Use SSM Parameter Store for AMI lookup:**
```bash
# Amazon Linux 2023
aws ssm get-parameters \
  --names /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
  --query 'Parameters[0].Value' \
  --output text

# Ubuntu 22.04
aws ssm get-parameters \
  --names /aws/service/canonical/ubuntu/server/22.04/stable/current/amd64/hvm/ebs-gp2/ami-id \
  --query 'Parameters[0].Value' \
  --output text
```

**Never hard-code AMI IDs.** Always resolve at runtime or cache with region as part of the key.

**Paravirtual (PV) AMI issues:**
- Some older AMIs are PV type, not supported in all regions
- Always use HVM AMIs for modern instances

**Implementation Phase:** AMI resolution logic (Phase 2)

---

### 6. Instance Profile Attachment Timing

**The Problem:**
IAM is eventually consistent. When you create an instance profile and immediately attach it to an instance, the permissions may not be available yet.

**Warning Signs:**
- "IAM Instance Profile has no associated IAM Roles" errors
- Instance launches but SSM agent can't authenticate
- Works on retry, fails on first attempt
- Credentials appear stale after role changes

**Prevention Strategy:**

1. **Create instance profile well before instance launch:**
   ```bash
   aws iam create-instance-profile --instance-profile-name devbox-profile
   aws iam add-role-to-instance-profile \
     --instance-profile-name devbox-profile \
     --role-name devbox-role

   # Wait for propagation (minimum 10 seconds, safer: 30 seconds)
   sleep 30
   ```

2. **Use pre-existing instance profiles** when possible (create during setup, not per-launch)

3. **Implement retry logic** for instance profile operations

4. **For role changes:** Replace the instance profile rather than modifying roles:
   ```bash
   aws ec2 replace-iam-instance-profile-association \
     --iam-instance-profile Name=new-profile \
     --association-id $ASSOCIATION_ID
   ```

**Critical note:** Removing a role from an instance profile can take up to 1 hour to propagate. AWS does not recommend this approach.

**Implementation Phase:** IAM setup (Phase 1)

---

### 7. Security Group Ordering and Dependencies

**The Problem:**
Security groups have complex dependency relationships. Creating, modifying, or deleting them in the wrong order causes failures, especially with IaC tools.

**Warning Signs:**
- `DependencyViolation` errors during teardown
- Terraform plans showing unnecessary destroy/recreate
- Security groups "stuck" and can't be deleted
- Index-based rule identification causing ripple effects

**Prevention Strategy:**

1. **Use `create_before_destroy` lifecycle:**
   - Ensures new security group exists before old one is removed
   - Prevents association errors with instances/load balancers

2. **Use keyed rules, not indexed lists:**
   ```hcl
   # Bad: rules identified by list position
   ingress_rules = [rule1, rule2, rule3]

   # Good: rules identified by stable keys
   ingress_rules = {
     "ssh"   = { port = 22, ... }
     "https" = { port = 443, ... }
   }
   ```

3. **Limit each rule to single source/destination** for cleaner diffs

4. **Handle manual console changes:** Security groups modified outside IaC will cause drift and potential conflicts

5. **For CLI tools:** Create security groups with descriptive names and tags for easy identification and cleanup

**Implementation Phase:** Network security setup (Phase 1)

---

### 8. User-Data Execution Failures

**The Problem:**
User-data scripts run once at first boot but failures are silent. The instance launches successfully even if the bootstrap script fails completely.

**Warning Signs:**
- Instance runs but expected software isn't installed
- Claude Code not available after connection
- `/var/log/cloud-init-output.log` shows errors
- No indication of failure in EC2 console

**Prevention Strategy:**

1. **Always include shebang:**
   ```bash
   #!/bin/bash
   set -euxo pipefail
   ```

2. **Add comprehensive logging:**
   ```bash
   exec > >(tee /var/log/user-data.log) 2>&1
   echo "Bootstrap started at $(date)"
   ```

3. **Create completion marker:**
   ```bash
   # At end of script
   touch /var/run/bootstrap-complete
   ```

4. **Wait for completion before connecting:**
   ```bash
   # In connection script
   aws ssm send-command \
     --instance-ids $INSTANCE_ID \
     --document-name AWS-RunShellScript \
     --parameters 'commands=["test -f /var/run/bootstrap-complete"]'
   ```

5. **Handle IMDS requirements:**
   - Ensure metadata service is enabled
   - For IMDSv2, cloud-init 19.3+ is required

6. **Don't use `sudo` in user-data** (already runs as root)

7. **Note:** Errors in user-data don't stop execution; cloud-init continues to next command

**Implementation Phase:** Bootstrap script (Phase 3)

---

## Shell Scripting Pitfalls

### 9. Trap Handler Edge Cases

**The Problem:**
Signal handlers (`trap`) have subtle behaviors that can cause cleanup to fail or behave unexpectedly.

**Warning Signs:**
- Cleanup runs twice (or not at all)
- Script exits without cleaning up
- Interrupted AWS API calls leave partial state
- Cleanup runs but instance isn't terminated

**Prevention Strategy:**

1. **Use EXIT trap for cleanup (not individual signals):**
   ```bash
   cleanup() {
     # Cleanup code here
     aws ec2 terminate-instances --instance-ids "$INSTANCE_ID" 2>/dev/null || true
   }
   trap cleanup EXIT
   ```

2. **Proper SIGINT handling (for Ctrl+C):**
   ```bash
   trap 'cleanup; trap - INT; kill -s INT "$$"' INT
   ```
   This ensures the parent process sees the correct exit status.

3. **Disable signals during critical sections:**
   ```bash
   trap '' INT TERM  # Disable signals
   # Critical cleanup code
   trap - INT TERM   # Restore default handling
   ```

4. **Be aware of wait behavior:**
   - Bash won't run trap until current foreground command completes
   - Use `wait` builtin for async commands (returns immediately on signal)

5. **Handle already-cleaned-up state:**
   ```bash
   cleanup() {
     if [[ -n "${INSTANCE_ID:-}" ]]; then
       aws ec2 terminate-instances --instance-ids "$INSTANCE_ID" || true
       unset INSTANCE_ID  # Prevent double-cleanup
     fi
   }
   ```

**SIGKILL cannot be trapped** - always have external cleanup mechanisms.

**Implementation Phase:** CLI wrapper and session management (Phase 2-3)

---

### 10. Signal Handling During AWS API Calls

**The Problem:**
If a signal arrives while an AWS API call is in progress, the call may complete server-side but the client won't receive confirmation, leading to inconsistent state.

**Warning Signs:**
- Instance created but script thinks it failed
- Duplicate resources created on retry
- Cleanup terminates wrong instance
- Partial operations (instance created without tags)

**Prevention Strategy:**

1. **Make operations idempotent:**
   ```bash
   # Use client token for idempotent instance creation
   aws ec2 run-instances \
     --client-token "devbox-$(date +%s)-$$" \
     ...
   ```

2. **Record instance ID immediately:**
   ```bash
   INSTANCE_ID=$(aws ec2 run-instances ... --query 'Instances[0].InstanceId' --output text)
   echo "$INSTANCE_ID" > ~/.devbox-instance
   ```

3. **Use external state file for crash recovery:**
   ```bash
   STATE_FILE=~/.devbox-state
   save_state() {
     echo "INSTANCE_ID=$INSTANCE_ID" > "$STATE_FILE"
     echo "CREATED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$STATE_FILE"
   }
   ```

4. **Implement recovery mode:**
   ```bash
   if [[ -f "$STATE_FILE" ]]; then
     source "$STATE_FILE"
     echo "Found orphaned instance: $INSTANCE_ID - cleaning up..."
     cleanup
   fi
   ```

**Implementation Phase:** State management (Phase 2)

---

### 11. Error Propagation Issues

**The Problem:**
`set -e` has surprising edge cases where errors don't cause script exit, leading to partial execution and inconsistent state.

**Warning Signs:**
- Script continues after failed command
- Error in command substitution is ignored
- Pipeline fails silently
- Arithmetic with zero causes unexpected exit

**Prevention Strategy:**

1. **Use comprehensive error settings:**
   ```bash
   #!/bin/bash
   set -Eeuo pipefail
   shopt -s inherit_errexit  # Bash 4.4+ required
   ```

2. **Avoid `local var=$(command)`:**
   ```bash
   # Bad: exit status masked by local
   local result=$(failing_command)

   # Good: separate declaration
   local result
   result=$(failing_command)
   ```

3. **Be careful with `||` disabling errexit:**
   ```bash
   # Bad: errexit disabled in subshell
   if ( set -e; failing_cmd; another_cmd ); then ...

   # The set -e in subshell doesn't work when combined with ||
   ```

4. **Arithmetic with potential zero:**
   ```bash
   # Bad: exits if counter is 0
   ((counter++))

   # Good: always succeeds
   ((counter++)) || true
   # Or use let
   let counter+=1 || true
   ```

5. **Handle expected failures explicitly:**
   ```bash
   # Expected failure (grep not finding match)
   grep pattern file || true

   # Or capture and handle
   if ! grep pattern file; then
     echo "Pattern not found (expected)"
   fi
   ```

**Implementation Phase:** All phases (coding standard)

---

### 12. Config File Sourcing Issues

**The Problem:**
Sourcing configuration files executes arbitrary code, creating security vulnerabilities and unexpected behavior.

**Warning Signs:**
- Unexpected commands executing during config load
- Script behavior changes based on user config
- Security vulnerabilities from malicious config
- Variable values containing shell metacharacters

**Prevention Strategy:**

1. **Never source untrusted files directly:**
   ```bash
   # Dangerous
   source ~/.devbox-config

   # Safer: parse and validate
   while IFS='=' read -r key value; do
     case "$key" in
       REGION|INSTANCE_TYPE|AMI_ID)
         # Validate value contains only safe characters
         if [[ "$value" =~ ^[a-zA-Z0-9._-]+$ ]]; then
           declare "$key=$value"
         fi
         ;;
     esac
   done < ~/.devbox-config
   ```

2. **Use dedicated config formats:**
   - JSON with `jq` for parsing
   - Environment files with strict validation
   - Avoid shell-evaluated formats

3. **Whitelist allowed configuration keys:**
   ```bash
   ALLOWED_KEYS=(REGION INSTANCE_TYPE SUBNET_ID)
   ```

4. **Set restrictive permissions:**
   ```bash
   chmod 600 ~/.devbox-config
   ```

5. **Validate all values before use:**
   ```bash
   validate_region() {
     [[ "$1" =~ ^[a-z]{2}-[a-z]+-[0-9]+$ ]] || return 1
   }
   ```

**Implementation Phase:** Configuration handling (Phase 2)

---

## Cost/Cleanup Pitfalls

### 13. Orphaned Instances

**The Problem:**
Instances that aren't properly terminated continue accruing charges. This happens when cleanup fails, script crashes, or network connectivity is lost.

**Warning Signs:**
- Unexpected EC2 charges
- Instances with stale timestamps running
- Multiple instances with same naming pattern
- No correlation between launches and terminates in CloudTrail

**Prevention Strategy:**

1. **Tag instances for identification:**
   ```bash
   aws ec2 run-instances \
     --tag-specifications "ResourceType=instance,Tags=[
       {Key=devbox,Value=true},
       {Key=created-by,Value=$USER},
       {Key=created-at,Value=$(date -u +%Y-%m-%dT%H:%M:%SZ)},
       {Key=auto-terminate-after,Value=4h}
     ]" \
     ...
   ```

2. **Implement instance timeout (critical):**
   ```bash
   # In user-data
   echo "sudo shutdown -h +240" | at now  # 4 hours max
   ```

3. **Use EC2 Instance Scheduler or Lambda for enforcement:**
   - Scan for `devbox=true` tagged instances
   - Terminate if older than `auto-terminate-after`

4. **Create cleanup command:**
   ```bash
   devbox cleanup  # Finds and terminates all orphaned instances
   ```

5. **Track instances in local state:**
   ```bash
   echo "$INSTANCE_ID:$(date +%s)" >> ~/.devbox-history
   ```

6. **Set billing alerts** as final safety net

**Implementation Phase:** Safety mechanisms (Phase 3-4)

---

### 14. Incomplete Cleanup on Errors

**The Problem:**
When errors occur mid-provisioning, partial resources (security groups, key pairs, etc.) may be left behind.

**Warning Signs:**
- Accumulating security groups with devbox prefix
- Orphaned key pairs
- Network interfaces not deleted
- EBS volumes in "available" state

**Prevention Strategy:**

1. **Track all created resources:**
   ```bash
   RESOURCES_CREATED=()

   create_sg() {
     SG_ID=$(aws ec2 create-security-group ...)
     RESOURCES_CREATED+=("sg:$SG_ID")
   }

   cleanup() {
     for resource in "${RESOURCES_CREATED[@]}"; do
       type="${resource%%:*}"
       id="${resource#*:}"
       case "$type" in
         sg) aws ec2 delete-security-group --group-id "$id" || true ;;
         instance) aws ec2 terminate-instances --instance-ids "$id" || true ;;
       esac
     done
   }
   ```

2. **Use resource creation order for cleanup (reverse order):**
   ```bash
   # Created: VPC -> Subnet -> SG -> Instance
   # Cleanup: Instance -> SG -> Subnet -> VPC
   ```

3. **Handle deletion dependencies:**
   ```bash
   # Wait for instance termination before deleting SG
   aws ec2 wait instance-terminated --instance-ids "$INSTANCE_ID"
   aws ec2 delete-security-group --group-id "$SG_ID"
   ```

4. **Implement force cleanup mode:**
   ```bash
   devbox force-cleanup  # Removes all devbox resources regardless of state
   ```

5. **Check for existing resources before creating:**
   ```bash
   # Reuse existing security group if present
   SG_ID=$(aws ec2 describe-security-groups \
     --filters "Name=tag:devbox,Values=true" \
     --query 'SecurityGroups[0].GroupId' \
     --output text)

   if [[ "$SG_ID" == "None" ]]; then
     create_sg
   fi
   ```

**Implementation Phase:** Resource management (Phase 2-3)

---

### 15. Missing Auto-Stop Scenarios

**The Problem:**
Many edge cases can result in instances continuing to run when they shouldn't.

**Warning Signs:**
- Instance runs after SSH/SSM session ends
- Instance runs after laptop sleep/wake
- Instance runs after network disconnection
- Instance runs after terminal close

**Scenario Coverage:**

| Scenario | Default Behavior | Required Mitigation |
|----------|------------------|---------------------|
| User types `exit` | Handled by trap | N/A |
| Ctrl+C | Trap on SIGINT | Proper signal handling |
| Ctrl+D (EOF) | May not trigger trap | Handle in session wrapper |
| Terminal close | SIGHUP | Trap SIGHUP |
| Laptop sleep | Session may survive | Instance timeout |
| Network loss | Session hangs/dies | Instance timeout |
| Script crash | May not cleanup | External monitor |
| `kill -9` on script | Cannot be trapped | Instance timeout |
| Mac reboot | No cleanup | Instance timeout |

**Prevention Strategy:**

1. **Always set instance auto-termination:**
   ```bash
   # User-data includes:
   shutdown -h +240  # Hard limit: 4 hours
   ```

2. **Session wrapper with heartbeat:**
   ```bash
   # Monitor session, terminate instance if session dies
   while aws ssm describe-sessions --state Active \
     --filters "key=Target,value=$INSTANCE_ID" \
     --query 'Sessions[0]' --output text | grep -q .; do
     sleep 60
   done
   cleanup
   ```

3. **External safety net (Lambda/EventBridge):**
   - Run every 15 minutes
   - Check for devbox instances older than timeout
   - Terminate with notification

4. **Graceful session end detection:**
   ```bash
   # SSM session command
   aws ssm start-session --target "$INSTANCE_ID"
   EXIT_CODE=$?

   # Always cleanup after session ends (any reason)
   cleanup
   ```

5. **Handle SSH connection drops:**
   - Use `ClientAliveInterval` in sshd config
   - Implement application-level keepalive

**Implementation Phase:** Session management and safety (Phase 3-4)

---

## Implementation Phase Mapping

### Phase 1: Infrastructure Setup
- [ ] IAM roles and instance profiles (Pitfall #2, #6)
- [ ] VPC endpoint configuration (Pitfall #3)
- [ ] Security group creation (Pitfall #7)
- [ ] Validate DNS settings for VPC

### Phase 2: Core Provisioning
- [ ] Session Manager plugin validation (Pitfall #4)
- [ ] AMI resolution (Pitfall #5)
- [ ] Instance profile timing (Pitfall #6)
- [ ] SSM agent readiness polling (Pitfall #1)
- [ ] Error propagation settings (Pitfall #11)
- [ ] Config file handling (Pitfall #12)
- [ ] State management (Pitfall #10)
- [ ] Resource tracking (Pitfall #14)

### Phase 3: Session Management
- [ ] Signal handling (Pitfall #9)
- [ ] Trap handlers (Pitfall #9)
- [ ] User-data bootstrap (Pitfall #8)
- [ ] Session lifecycle management (Pitfall #15)
- [ ] Cleanup on exit (Pitfall #14)

### Phase 4: Safety Mechanisms
- [ ] Instance tagging for cleanup (Pitfall #13)
- [ ] Auto-termination timeout (Pitfall #13, #15)
- [ ] Orphan detection (Pitfall #13)
- [ ] External monitoring (Pitfall #15)
- [ ] Force cleanup command (Pitfall #14)

---

## Quick Reference: Pre-Flight Checklist

Before each provisioning run, verify:

1. **Session Manager plugin installed and accessible**
   ```bash
   session-manager-plugin --version
   ```

2. **AWS credentials valid**
   ```bash
   aws sts get-caller-identity
   ```

3. **Target region accessible**
   ```bash
   aws ec2 describe-availability-zones --region $REGION
   ```

4. **AMI available in region**
   ```bash
   aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/...
   ```

5. **No orphaned instances from previous runs**
   ```bash
   aws ec2 describe-instances --filters "Name=tag:devbox,Values=true" \
     --query 'Reservations[].Instances[?State.Name!=`terminated`]'
   ```

6. **VPC/subnet connectivity configured**
   - NAT Gateway OR VPC Endpoints for SSM

---

## References

- [AWS Session Manager Troubleshooting](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html)
- [Troubleshooting SSM Agent](https://docs.aws.amazon.com/systems-manager/latest/userguide/troubleshooting-ssm-agent.html)
- [EC2 User Data Documentation](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html)
- [VPC Endpoints for SSM](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html)
- [IAM Roles for EC2](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/iam-roles-for-amazon-ec2.html)
- [Bash Signal Handling (Greg's Wiki)](https://mywiki.wooledge.org/SignalTrap)
- [Bash Error Handling Best Practices](https://mywiki.wooledge.org/BashFAQ/105)
- [Session Manager Plugin Installation](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
