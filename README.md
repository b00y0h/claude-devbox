# Ephemeral Claude Code Devbox

Provision an ephemeral EC2 development environment with Claude Code pre-installed, accessed exclusively through AWS Systems Manager Session Manager — no SSH keys, no inbound firewall rules, no public IP address.

Run `./run-devbox.sh` from your Mac. The script checks for existing devbox instances and shows an interactive menu. If none exist, it provisions a new one: creates IAM resources, launches an Ubuntu 24.04 instance, waits for bootstrap to complete (Claude Code installed, ~3-8 minutes), and drops you into an interactive shell via SSM. When you exit the session (`exit` or `Ctrl+D`), the instance is **stopped** — data is preserved on the EBS volume and the instance resumes on your next run.

## Prerequisites

### AWS CLI v2

```bash
brew install awscli
```

Verify with `aws --version`. AWS CLI v2 is required (v1 is not supported).

### AWS Credentials

Configure credentials before running the script:

```bash
aws configure
```

This sets up `~/.aws/credentials` with your access key ID and secret access key. Alternatively, export `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` as environment variables, or use instance/role credentials if running from an EC2 instance.

Verify credentials work:

```bash
aws sts get-caller-identity
```

### Session Manager Plugin

The script auto-installs `session-manager-plugin` via Homebrew if it is not present. If you prefer to install manually:

```bash
brew install --cask session-manager-plugin
```

Homebrew is required for the auto-install path. If Homebrew is not installed, the script will offer to install it.

### IAM Permissions

The AWS credentials you configure must have permission to create the following resources (created once, reused on subsequent runs):

- `iam:CreateRole`, `iam:AttachRolePolicy` — creates `devbox-ssm-role`
- `iam:CreateInstanceProfile`, `iam:AddRoleToInstanceProfile` — creates `devbox-ssm-profile`
- `ec2:CreateSecurityGroup` — creates `devbox-sg`
- `ec2:RunInstances`, `ec2:DescribeInstances`, `ec2:StartInstances`, `ec2:StopInstances`, `ec2:TerminateInstances`
- `ssm:StartSession`, `ssm:SendCommand`, `ssm:DescribeInstanceInformation`

## Quick Start

1. **Clone the repository**

   ```bash
   git clone <repo-url> devbox && cd devbox
   ```

2. **Make the script executable**

   ```bash
   chmod +x run-devbox.sh
   ```

3. **Create your configuration file**

   ```bash
   cp config.env.example config.env
   ```

   Open `config.env` and set `AWS_REGION` at minimum:

   ```bash
   AWS_REGION=us-east-1
   ```

   If you skip this step, the script will prompt you for `AWS_REGION` on first run and save it automatically.

4. **Run the script**

   ```bash
   ./run-devbox.sh
   ```

   On the first run, the script creates IAM resources and launches an EC2 instance. Bootstrap takes 3-8 minutes. Subsequent runs connect to the existing stopped instance in seconds.

5. **Use Claude Code**

   Once connected, `claude` is available system-wide:

   ```bash
   claude --version
   claude
   ```

   Type `exit` or press `Ctrl+D` to end the session. The instance stops automatically — your work is preserved.

## Configuration

Edit `config.env` to customize the devbox. The script creates `config.env` from `config.env.example` automatically if it does not exist.

| Variable        | Required | Default                    | Description                                                                          |
| --------------- | -------- | -------------------------- | ------------------------------------------------------------------------------------ |
| `AWS_REGION`    | **Yes**  | _(prompted)_               | AWS region (e.g., `us-east-1`, `us-west-2`)                                          |
| `INSTANCE_TYPE` | No       | `t3.medium`                | EC2 instance type. Must match `family.size` format (e.g., `t3.medium`, `m5.xlarge`)  |
| `DISK_GB`       | No       | `50`                       | Root volume size in GB. Minimum 8.                                                   |
| `SUBNET_ID`     | No       | _(auto-selected from VPC)_ | Subnet ID for instance placement. Set this for private subnet deployments.           |
| `VPC_ID`        | No       | _(default VPC)_            | VPC ID for security group creation. Required if your AWS account has no default VPC. |
| `INSTANCE_NAME` | No       | `devbox`                   | EC2 Name tag shown in the AWS console and instance menu.                             |
| `OWNER`         | No       | `$USER`                    | Owner tag for cost tracking.                                                         |
| `PURPOSE`       | No       | `development`              | Purpose tag for billing categorization.                                              |

The script also sets a `created-by=devbox` tag automatically on all instances. This tag is how the script discovers your existing instances — instances without this tag will not appear in the menu.

Note: `AWS_PROFILE` is not a `config.env` variable. If you need to use a named AWS profile, export it in your shell before running the script: `export AWS_PROFILE=my-profile`.

## Usage

### Interactive Menu

On each run, the script queries AWS for existing instances tagged `created-by=devbox` in `running` or `stopped` state. If any exist, it shows a numbered menu:

```
Found 1 existing devbox instance(s):

1) Connect: devbox (i-0abc123def456) [stopped] launched 2026-02-19
2) Terminate instance...
3) Launch new instance
4) Quit

Select action:
```

**Connect to a running instance:** Verifies SSM agent readiness and starts a session immediately.

**Connect to a stopped instance:** Starts the instance, waits for it to reach running state, then starts the session.

**Terminate instance:** Shows a sub-menu to select which instance. Requires typing the full instance ID to confirm — this is permanent and irreversible.

**Launch new instance:** Bypasses the menu and starts the provisioning flow.

### Session Exit Behavior

Ending a session with `exit` or `Ctrl+D` **stops** the instance (not terminates). The EBS volume and all data are preserved. The next run will show the stopped instance in the menu and can resume it.

### Explicit Resume Mode

Skip the menu and connect directly to a specific instance:

```bash
./run-devbox.sh resume i-0abc123def456
```

This starts the instance if stopped, waits for SSM readiness, and connects.

## Private Subnet Setup

The devbox connects to AWS services (SSM) outbound — it does not accept inbound connections. This means it can run in a private subnet with no public IP, but the instance must be able to reach AWS API endpoints.

### Mode C (Simplest): Default or Public Subnet

Leave `SUBNET_ID` unset in `config.env`. The script auto-selects the first available subnet from your VPC. The instance launches with no public IP (`--no-associate-public-ip-address`) but can reach AWS APIs if the subnet has internet access via an internet gateway or NAT.

No additional configuration required.

### Mode B: Private Subnet with NAT Gateway

Set `SUBNET_ID` to a private subnet that has a route to a NAT Gateway. The SSM agent connects outbound to AWS APIs through NAT. Simpler to configure than VPC endpoints but adds NAT Gateway cost (~$0.045/hour plus data transfer).

```bash
SUBNET_ID=subnet-0123456789abcdef0
VPC_ID=vpc-0123456789abcdef0
```

### Mode A (Recommended for Air-Gapped Private Subnets): VPC Interface Endpoints

Set `SUBNET_ID` to a fully private subnet (no NAT, no internet gateway route). Create three VPC Interface Endpoints so the SSM agent can reach AWS APIs without internet access:

| Service      | Endpoint Name                        |
| ------------ | ------------------------------------ |
| SSM          | `com.amazonaws.{region}.ssm`         |
| SSM Messages | `com.amazonaws.{region}.ssmmessages` |
| EC2 Messages | `com.amazonaws.{region}.ec2messages` |

Each endpoint requires:

- **Type:** Interface
- **Private DNS:** enabled (`--private-dns-enabled`)
- **Security group:** allows TCP 443 inbound from the VPC CIDR (or from the instance security group)

The VPC must have DNS settings enabled:

```bash
aws ec2 modify-vpc-attribute --vpc-id <vpc-id> --enable-dns-support
aws ec2 modify-vpc-attribute --vpc-id <vpc-id> --enable-dns-hostnames
```

Create the endpoints with the AWS CLI (replace `<region>`, `<vpc-id>`, `<subnet-id>`, `<sg-id>`):

```bash
for service in ssm ssmmessages ec2messages; do
  aws ec2 create-vpc-endpoint \
    --vpc-id <vpc-id> \
    --service-name com.amazonaws.<region>.$service \
    --vpc-endpoint-type Interface \
    --subnet-ids <subnet-id> \
    --security-group-ids <sg-id> \
    --private-dns-enabled
done
```

After creating endpoints, set in `config.env`:

```bash
SUBNET_ID=<your-private-subnet-id>
VPC_ID=<your-vpc-id>
```

## Troubleshooting

### Error: AWS CLI not found. Install: brew install awscli

**Cause:** AWS CLI is not installed or not in `PATH`.

**Fix:** Install AWS CLI v2 with Homebrew:

```bash
brew install awscli
```

Then open a new terminal window and retry.

---

### Error: AWS credentials not configured. Run: aws configure

**Cause:** No AWS credentials found in `~/.aws/credentials` or environment variables.

**Fix:** Run `aws configure` and provide your access key ID, secret access key, and default region. Alternatively, set environment variables:

```bash
export AWS_ACCESS_KEY_ID=AKIA...
export AWS_SECRET_ACCESS_KEY=...
```

Verify with: `aws sts get-caller-identity`

---

### Error: No default VPC found and VPC_ID not set in config.env. Please set VPC_ID in config.env.

**Cause:** Your AWS account has no default VPC (common in organizations with Service Control Policies that disable default VPCs).

**Fix:** Set `VPC_ID` and `SUBNET_ID` in `config.env`:

```bash
VPC_ID=vpc-0123456789abcdef0
SUBNET_ID=subnet-0123456789abcdef0
```

---

### Error: SSM agent failed to register after 120s. Check VPC endpoints for SSM or ensure NAT gateway is configured.

**Cause:** The instance launched successfully but the SSM agent cannot reach AWS Systems Manager APIs. This is a networking issue — the instance has no path to the AWS endpoints.

**Fix:** See [Private Subnet Setup](#private-subnet-setup) above. Choose:

- Mode A: Create VPC Interface Endpoints for SSM
- Mode B: Ensure the subnet has a route to a NAT Gateway
- Mode C: Use a subnet with internet access (default VPC subnet)

---

### Error: Bootstrap did not complete after 600s. Check /var/log/cloud-init-output.log on the instance.

**Cause:** The bootstrap script (`bootstrap.sh`) stalled or failed during first-boot setup.

**Fix:** Start an SSM session to the instance and inspect the logs:

```bash
# The instance will still be running — start a session:
./run-devbox.sh resume <instance-id>

# Inside the session:
cat /var/log/cloud-init-output.log
cat /var/lib/devbox/bootstrap-complete   # exists only if bootstrap succeeded
```

Common causes: package download failures, network instability, or `claude.ai/install.sh` unreachable.

---

### Error: Security group devbox-sg has N inbound rule(s). Manual cleanup required: delete security group or remove inbound rules.

**Cause:** The `devbox-sg` security group exists but has inbound rules that were added manually. The script refuses to reuse a security group with inbound rules (devbox requires no inbound access).

**Fix:** Remove all inbound rules from `devbox-sg`, or delete the security group so the script recreates it:

```bash
# Get security group ID
aws ec2 describe-security-groups \
  --filters "Name=group-name,Values=devbox-sg" \
  --query "SecurityGroups[0].GroupId" --output text

# Delete all inbound rules (or delete the SG entirely)
aws ec2 delete-security-group --group-id <sg-id>
```

---

### Error: Failed to create IAM role devbox-ssm-role. Check IAM permissions.

**Cause:** The AWS credentials being used do not have permission to create IAM roles.

**Fix:** Ensure your IAM user or assumed role has these permissions:

```
iam:CreateRole
iam:AttachRolePolicy
iam:CreateInstanceProfile
iam:AddRoleToInstanceProfile
```

Ask your AWS administrator to attach an appropriate policy, or use credentials with broader IAM permissions.

---

### Session connects but `claude` command not found

**Cause:** Bootstrap did not complete. The `claude` binary is installed during bootstrap and copied to `/usr/local/bin/claude`. If bootstrap failed, it will not be present.

**Fix:** Check whether bootstrap completed:

```bash
# Inside the SSM session:
cat /var/lib/devbox/bootstrap-complete

# If file is missing, check bootstrap logs:
cat /var/log/cloud-init-output.log
```

If bootstrap failed partway through, terminate the instance and launch a new one:

```bash
# From the menu, select "Terminate instance..." then "Launch new instance"
./run-devbox.sh
```

---

### Instance visible in menu but session fails to start

**Cause:** The SSM agent is not online. This can happen if the instance was just started and the agent has not registered yet, or if the networking configuration changed.

**Fix:** Wait 30-60 seconds and try again. If the issue persists, check VPC endpoint configuration (see [Private Subnet Setup](#private-subnet-setup)).

Verify SSM agent status:

```bash
aws ssm describe-instance-information \
  --filters "Key=InstanceIds,Values=<instance-id>" \
  --query "InstanceInformationList[0].PingStatus" \
  --output text
```

Expected output: `Online`
