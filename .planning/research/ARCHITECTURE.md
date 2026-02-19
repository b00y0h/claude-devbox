# Architecture Research: Feature Integration

**Domain:** Ephemeral EC2 Devbox CLI (Subsequent Milestone Features)
**Researched:** 2026-02-19
**Confidence:** HIGH

## Integration Overview

This architecture document focuses on how four new developer workflow features integrate with the existing 1,319 LOC Bash CLI architecture (run-devbox.sh + bootstrap.sh + config.env).

### New Features to Integrate

1. **Idle Auto-Shutdown** - Detect CPU idle time and auto-stop instances
2. **Pricing Display** - Show hourly/monthly cost estimates for instances
3. **Git Sync** - Bidirectional sync between Mac and EC2 instance
4. **SSM Port Forwarding** - Tunnel ports from EC2 to localhost

## Existing Architecture (Baseline)

```
┌──────────────────────────────────────────────────────────────┐
│                    Mac Developer Machine                      │
├──────────────────────────────────────────────────────────────┤
│  run-devbox.sh (main orchestrator)                            │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐        │
│  │ Validation   │→ │ Provisioning │→ │  Connection  │        │
│  │ - AWS CLI    │  │ - VPC select │  │ - SSM wait   │        │
│  │ - Creds      │  │ - Launch EC2 │  │ - Session    │        │
│  │ - SSM plugin │  │ - IAM/SG     │  │ - Lifecycle  │        │
│  └──────────────┘  └──────────────┘  └──────────────┘        │
│                                                                │
│  config.env (user configuration)                              │
│  - AWS_REGION, INSTANCE_TYPE, DISK_GB, VPC_ID, SUBNET_ID     │
└──────────────────────────────────────────────────────────────┘
                          ↓ SSM Session Manager
┌──────────────────────────────────────────────────────────────┐
│                    AWS EC2 Instance                           │
├──────────────────────────────────────────────────────────────┤
│  bootstrap.sh (runs on first boot via user-data)             │
│  - System updates                                             │
│  - Install: git, curl, jq, ripgrep, tmux, build-essential    │
│  - Install Claude Code                                        │
│  - Write /var/lib/devbox/bootstrap-complete marker           │
└──────────────────────────────────────────────────────────────┘
```

**Key Architecture Characteristics:**
- Single-file orchestrator (run-devbox.sh): 1,257 LOC
- Stateless: no local database or persistent config beyond config.env
- AWS-native: relies on EC2 API, SSM, CloudWatch for all operations
- Fail-fast: validation before provisioning, traps for cleanup
- Interactive menus: VPC selection, instance resume/terminate

## Feature 1: Idle Auto-Shutdown

### Integration Points

**Mac Side (run-devbox.sh):**
- New function: `check_instance_idle()` - queries CloudWatch CPUUtilization metric
- New function: `monitor_idle_and_stop()` - background polling loop during session
- Hook: `start_ssm_session()` - launch monitor in background before session starts
- Config: `IDLE_TIMEOUT_MINUTES` (default: 30), `IDLE_CPU_THRESHOLD` (default: 2.0%)

**EC2 Side (bootstrap.sh):**
- No changes required (CloudWatch agent enabled by default on EC2)

### Data Flow

```
[SSM Session Active]
    ↓ (every 5 minutes)
[monitor_idle_and_stop background process]
    ↓
[aws cloudwatch get-metric-statistics]
    ↓ (fetch CPUUtilization for last N minutes)
[Check: avg CPU < threshold?]
    ↓ YES (for consecutive checks)
[aws ec2 stop-instances]
    ↓
[Print warning to session, graceful disconnect]
```

### Implementation Details

**CloudWatch Metrics Query:**
```bash
# Get average CPU utilization for last 15 minutes (3 data points at 5-min intervals)
aws cloudwatch get-metric-statistics \
  --namespace AWS/EC2 \
  --metric-name CPUUtilization \
  --dimensions Name=InstanceId,Value="$instance_id" \
  --start-time "$(date -u -d '15 minutes ago' +%Y-%m-%dT%H:%M:%S)" \
  --end-time "$(date -u +%Y-%m-%dT%H:%M:%S)" \
  --period 300 \
  --statistics Average \
  --region "$AWS_REGION" \
  --query 'Datapoints[*].Average' \
  --output text
```

**Idle Detection Logic:**
- Threshold: CPU < 2% average (configurable)
- Window: 15 minutes (3 consecutive 5-minute checks)
- Action: Print warning to active session, wait 60s for user activity, then stop instance

**Background Monitor Pattern:**
```bash
# In start_ssm_session(), before launching session:
if [[ "${ENABLE_IDLE_MONITOR:-true}" == "true" ]]; then
  monitor_idle_and_stop "$instance_id" &
  MONITOR_PID=$!
  trap "kill $MONITOR_PID 2>/dev/null || true" EXIT
fi

# Monitoring loop runs in parallel with SSM session
while true; do
  sleep 300  # Check every 5 minutes
  check_instance_idle "$instance_id" || continue
  # If idle detected, send warning and stop
done
```

### Trade-offs

**Pros:**
- Automatic cost savings (no forgotten running instances)
- Uses existing CloudWatch metrics (no additional infrastructure)
- Configurable thresholds per use case

**Cons:**
- False positives for I/O-heavy, low-CPU workloads (downloading large files)
- 5-minute CloudWatch granularity means slight lag in detection
- Requires `cloudwatch:GetMetricStatistics` IAM permission for Mac user

### New Functions Needed

| Function | Location | Responsibility |
|----------|----------|----------------|
| `check_instance_idle()` | run-devbox.sh | Query CloudWatch, return true if idle |
| `monitor_idle_and_stop()` | run-devbox.sh | Background loop, stop on idle threshold |
| `send_session_warning()` | run-devbox.sh | Use SSM send-command to print warning in active session |

### New Config Variables

```bash
# config.env additions
ENABLE_IDLE_MONITOR=true           # Enable/disable idle monitoring
IDLE_TIMEOUT_MINUTES=30            # Minutes of idle before auto-stop
IDLE_CPU_THRESHOLD=2.0             # CPU percentage threshold (< = idle)
```

## Feature 2: Pricing Display

### Integration Points

**Mac Side (run-devbox.sh):**
- New function: `fetch_instance_pricing()` - query AWS Price List API
- Hook: `show_instance_menu()` - display pricing next to each instance in menu
- Hook: `launch_instance()` - show estimated cost before confirming launch
- Cache: `/tmp/devbox-pricing-cache.json` - cache pricing data for 24 hours

**EC2 Side (bootstrap.sh):**
- No changes required

### Data Flow

```
[User action: launch/resume instance]
    ↓
[fetch_instance_pricing "$instance_type" "$region"]
    ↓
[Check cache: /tmp/devbox-pricing-cache.json]
    ↓ (if miss or stale)
[aws pricing get-products --service-code AmazonEC2]
    ↓ (filter by instance type, region, tenancy=shared, OS=Linux)
[Parse JSON → extract OnDemand hourly price]
    ↓
[Calculate: hourly, daily (24h), monthly (730h)]
    ↓
[Display: "Est. cost: $0.0416/hr (~$30/month)"]
```

### Implementation Details

**AWS Pricing API Query:**
```bash
# Query pricing for specific instance type in region
aws pricing get-products \
  --service-code AmazonEC2 \
  --filters \
    "Type=TERM_MATCH,Field=instanceType,Value=$instance_type" \
    "Type=TERM_MATCH,Field=location,Value=$location_name" \
    "Type=TERM_MATCH,Field=operatingSystem,Value=Linux" \
    "Type=TERM_MATCH,Field=tenancy,Value=Shared" \
    "Type=TERM_MATCH,Field=preInstalledSw,Value=NA" \
  --region us-east-1 \
  --output json | jq -r '.PriceList[0] | fromjson |
    .terms.OnDemand[].priceDimensions[].pricePerUnit.USD'
```

**Region Name Mapping:**
Pricing API uses location names (e.g., "US East (N. Virginia)"), not region codes (us-east-1). Must maintain mapping:

```bash
# Map AWS region code to Pricing API location name
declare -A REGION_TO_LOCATION=(
  [us-east-1]="US East (N. Virginia)"
  [us-west-2]="US West (Oregon)"
  [eu-west-1]="EU (Ireland)"
  # ... full mapping needed
)
```

**Cache Strategy:**
- File: `/tmp/devbox-pricing-cache-${instance_type}-${region}.json`
- TTL: 24 hours (pricing rarely changes)
- Structure: `{"instance_type": "t3.medium", "region": "us-east-1", "hourly": "0.0416", "fetched_at": "1709251200"}`

**Display Format:**
```
Instance menu:
  1) Connect: devbox (i-0abc123) [running] launched 2026-02-19
     Est. cost: $0.0416/hr (~$1.00/day, ~$30/month)

Launch confirmation:
  Launching t3.medium instance in us-east-1
  Estimated cost: $0.0416/hr (~$30/month if left running)
  Press Enter to continue or Ctrl+C to cancel...
```

### Trade-offs

**Pros:**
- Transparency: users see costs before launching
- Educational: reinforces stop-on-exit behavior
- No external dependencies (uses AWS native API)

**Cons:**
- Pricing API requires `pricing:GetProducts` IAM permission
- Pricing API only available in us-east-1 (requires additional AWS call)
- Region name mapping maintenance (AWS adds regions)
- Spot/Reserved pricing not shown (only On-Demand)

### New Functions Needed

| Function | Location | Responsibility |
|----------|----------|----------------|
| `fetch_instance_pricing()` | run-devbox.sh | Query Pricing API, cache result |
| `map_region_to_location()` | run-devbox.sh | Convert region code to location name |
| `format_pricing_display()` | run-devbox.sh | Format hourly/daily/monthly strings |
| `check_pricing_cache()` | run-devbox.sh | Check cache age, return cached data if fresh |

### New Config Variables

```bash
# config.env additions
ENABLE_PRICING_DISPLAY=true        # Show pricing estimates (requires IAM permission)
PRICING_CACHE_HOURS=24             # Hours to cache pricing data
```

## Feature 3: Git Sync

### Integration Points

**Mac Side (run-devbox.sh):**
- New function: `sync_git_to_instance()` - push local changes to instance
- New function: `sync_git_from_instance()` - pull instance changes to local
- Hook: `start_ssm_session()` - sync before connecting
- Hook: `cleanup_and_stop_instance()` - sync back before stopping
- Config: `GIT_SYNC_ENABLED`, `GIT_SYNC_DIRECTORY` (default: current dir)

**EC2 Side (bootstrap.sh):**
- New: Install git-lfs (if large file support needed)
- New: Configure /home/ssm-user/workspace as sync target

### Data Flow

```
[Mac: ./run-devbox.sh]
    ↓
[Pre-connection sync: Mac → Instance]
    ↓
[Check if $GIT_SYNC_DIRECTORY is git repo]
    ↓ YES
[Create tarball of git repo (excluding .git)]
    ↓
[aws ssm send-command: upload tarball via S3 or base64-encode]
    ↓
[EC2: extract tarball to /home/ssm-user/workspace]
    ↓
[SSM session starts]
    ↓ (user works)
[SSM session ends]
    ↓
[Post-connection sync: Instance → Mac]
    ↓
[EC2: create tarball of /home/ssm-user/workspace]
    ↓
[Download via SSM send-command → S3 → Mac]
    ↓
[Mac: extract and merge changes]
```

### Implementation Details

**Sync Method Options:**

1. **Tarball via SSM Send-Command (Recommended for MVP):**
   - Pro: No S3 dependency, uses existing SSM permissions
   - Con: Limited to 48KB per command (requires chunking for large repos)
   - Use case: Small projects (<10MB)

2. **Tarball via S3 (Recommended for Production):**
   - Pro: No size limits, faster for large repos
   - Con: Requires S3 bucket, additional IAM permissions
   - Use case: Any project size

3. **Git remote on instance (Alternative):**
   - Pro: True git workflow with history
   - Con: Requires git server setup, SSH or HTTPS auth complexity
   - Use case: Long-lived instances (not ephemeral)

**MVP Implementation: Tarball via SSM (Small Files Only):**

```bash
# Mac → Instance sync
sync_git_to_instance() {
  local instance_id="$1"
  local local_dir="${GIT_SYNC_DIRECTORY:-.}"

  # Check if git repo
  if [[ ! -d "$local_dir/.git" ]]; then
    warning "Not a git repo, skipping sync"
    return 0
  fi

  echo "Syncing local changes to instance..."

  # Create tarball (exclude .git to save space)
  tar czf /tmp/devbox-sync.tar.gz -C "$local_dir" \
    --exclude='.git' --exclude='node_modules' --exclude='.venv' .

  # Encode as base64 (for SSM send-command)
  local encoded
  encoded=$(base64 -i /tmp/devbox-sync.tar.gz)

  # Send to instance via SSM
  aws ssm send-command \
    --instance-ids "$instance_id" \
    --document-name "AWS-RunShellScript" \
    --parameters "commands=[
      'mkdir -p /home/ssm-user/workspace',
      'echo \"$encoded\" | base64 -d > /tmp/sync.tar.gz',
      'tar xzf /tmp/sync.tar.gz -C /home/ssm-user/workspace',
      'chown -R ssm-user:ssm-user /home/ssm-user/workspace'
    ]" \
    --region "$AWS_REGION" \
    >/dev/null

  success "Synced to instance"
}

# Instance → Mac sync
sync_git_from_instance() {
  local instance_id="$1"
  local local_dir="${GIT_SYNC_DIRECTORY:-.}"

  echo "Syncing instance changes back to Mac..."

  # Create tarball on instance and encode
  local command_id
  command_id=$(aws ssm send-command \
    --instance-ids "$instance_id" \
    --document-name "AWS-RunShellScript" \
    --parameters "commands=[
      'cd /home/ssm-user/workspace',
      'tar czf /tmp/sync-back.tar.gz .',
      'base64 -w 0 /tmp/sync-back.tar.gz'
    ]" \
    --query "Command.CommandId" \
    --output text \
    --region "$AWS_REGION")

  # Wait for command completion
  aws ssm wait command-executed \
    --command-id "$command_id" \
    --instance-id "$instance_id" \
    --region "$AWS_REGION"

  # Get output (base64-encoded tarball)
  local encoded
  encoded=$(aws ssm get-command-invocation \
    --command-id "$command_id" \
    --instance-id "$instance_id" \
    --query "StandardOutputContent" \
    --output text \
    --region "$AWS_REGION")

  # Decode and extract
  echo "$encoded" | base64 -d > /tmp/devbox-sync-back.tar.gz
  tar xzf /tmp/devbox-sync-back.tar.gz -C "$local_dir"

  success "Synced from instance"
}
```

**Conflict Resolution:**
- MVP: Last write wins (no merge logic)
- Production: Use rsync with checksums, show conflicts to user

**Size Limits:**
- SSM send-command output: 48KB max
- For larger repos, must chunk or use S3
- Size check before sync:

```bash
# Check tarball size before base64 encoding
tarball_size=$(stat -f%z /tmp/devbox-sync.tar.gz)
if [[ $tarball_size -gt 40000 ]]; then
  error_exit "Repo too large for direct sync ($tarball_size bytes). Use GIT_SYNC_METHOD=s3 or reduce files."
fi
```

### Trade-offs

**Pros:**
- Seamless workflow: work on Mac, test on EC2, changes sync automatically
- No manual git push/pull to remote
- Works with any git repo (doesn't require GitHub/GitLab access from EC2)

**Cons:**
- Not true git sync (tarball copy, loses git history)
- Size-limited without S3 (48KB via SSM)
- Potential conflicts if user manually edits both sides
- Slower for large repos vs native git

### New Functions Needed

| Function | Location | Responsibility |
|----------|----------|----------------|
| `sync_git_to_instance()` | run-devbox.sh | Upload local changes via SSM |
| `sync_git_from_instance()` | run-devbox.sh | Download instance changes |
| `check_sync_size()` | run-devbox.sh | Validate tarball size before sync |
| `create_sync_tarball()` | run-devbox.sh | Create tarball with exclusions |

### New Config Variables

```bash
# config.env additions
GIT_SYNC_ENABLED=false             # Enable bidirectional git sync
GIT_SYNC_DIRECTORY="."             # Local directory to sync (default: current dir)
GIT_SYNC_METHOD="ssm"              # ssm (48KB limit) or s3 (requires bucket)
GIT_SYNC_S3_BUCKET=""              # S3 bucket for large repo sync (if method=s3)
GIT_SYNC_EXCLUDE="node_modules .venv .git __pycache__"  # Paths to exclude
```

## Feature 4: SSM Port Forwarding

### Integration Points

**Mac Side (run-devbox.sh):**
- New function: `start_port_forward()` - launch port forwarding session
- New menu option: "Connect with port forwarding" in instance menu
- Config: `PORT_FORWARD_MAPPINGS` - space-delimited list of local:remote pairs

**EC2 Side (bootstrap.sh):**
- No changes required (SSM agent 2.3.672.0+ already present on Ubuntu 24.04)

### Data Flow

```
[User selects "Connect with port forwarding"]
    ↓
[Parse PORT_FORWARD_MAPPINGS: "8080:80 5432:5432"]
    ↓
[For each mapping:]
  ↓
  [aws ssm start-session --document-name AWS-StartPortForwardingSession]
  ↓ (background process)
  [localhost:8080 ←→ SSM Session Manager ←→ EC2:80]
    ↓
[Print: "Forwarding localhost:8080 → EC2:80"]
    ↓
[Launch interactive shell session in foreground]
    ↓
[On exit: kill port forwarding background processes]
```

### Implementation Details

**Port Forwarding Command:**
```bash
# Start port forwarding session (runs in background)
start_port_forward() {
  local instance_id="$1"
  local local_port="$2"
  local remote_port="$3"

  echo "Forwarding localhost:$local_port → instance:$remote_port"

  aws ssm start-session \
    --target "$instance_id" \
    --document-name AWS-StartPortForwardingSession \
    --parameters "{\"portNumber\":[\"$remote_port\"],\"localPortNumber\":[\"$local_port\"]}" \
    --region "$AWS_REGION" &

  local pid=$!
  echo $pid >> /tmp/devbox-port-forwards.pids
}

# Setup multiple port forwards from config
setup_port_forwards() {
  local instance_id="$1"
  local mappings="${PORT_FORWARD_MAPPINGS:-}"

  [[ -z "$mappings" ]] && return 0

  # Clear old PID file
  > /tmp/devbox-port-forwards.pids

  # Parse space-delimited mappings: "8080:80 5432:5432"
  for mapping in $mappings; do
    local local_port="${mapping%%:*}"
    local remote_port="${mapping##*:}"
    start_port_forward "$instance_id" "$local_port" "$remote_port"
    sleep 1  # Slight delay to ensure session starts
  done

  # Setup cleanup trap
  trap "cleanup_port_forwards" EXIT
}

# Cleanup port forwarding sessions
cleanup_port_forwards() {
  if [[ -f /tmp/devbox-port-forwards.pids ]]; then
    while read -r pid; do
      kill "$pid" 2>/dev/null || true
    done < /tmp/devbox-port-forwards.pids
    rm -f /tmp/devbox-port-forwards.pids
  fi
}
```

**Integration with Instance Menu:**
```bash
# Modified show_instance_menu() to add port forwarding option
show_instance_menu() {
  # ... existing instance listing ...

  local -a options=()
  for label in "${instance_labels[@]}"; do
    options+=("Connect: $label")
    options+=("Connect with port forwarding: $label")  # NEW OPTION
  done
  options+=("Terminate instance...")
  options+=("Launch new instance")
  options+=("Quit")

  # ... menu selection logic ...

  # If user selects port forwarding option:
  if [[ "$REPLY" == *"with port forwarding"* ]]; then
    setup_port_forwards "$SELECTED_INSTANCE_ID"
  fi

  start_ssm_session "$SELECTED_INSTANCE_ID"
}
```

**Configuration Format:**
```bash
# config.env
# Format: "local_port:remote_port local_port:remote_port ..."
PORT_FORWARD_MAPPINGS="8080:80 5432:5432 3000:3000"
```

**Validation:**
```bash
# Validate port mappings format
validate_port_mappings() {
  local mappings="${PORT_FORWARD_MAPPINGS:-}"
  [[ -z "$mappings" ]] && return 0

  for mapping in $mappings; do
    if [[ ! "$mapping" =~ ^[0-9]+:[0-9]+$ ]]; then
      error_exit "Invalid PORT_FORWARD_MAPPINGS format: '$mapping'. Expected: 'local:remote'"
    fi

    local local_port="${mapping%%:*}"
    local remote_port="${mapping##*:}"

    if [[ $local_port -lt 1024 ]] || [[ $local_port -gt 65535 ]]; then
      error_exit "Invalid local port: $local_port (must be 1024-65535)"
    fi
  done
}
```

**Port Conflict Detection:**
```bash
# Check if local port already in use
check_port_available() {
  local port="$1"
  if lsof -Pi ":$port" -sTCP:LISTEN -t >/dev/null 2>&1; then
    error_exit "Port $port already in use. Close existing process or choose different port."
  fi
}
```

### Trade-offs

**Pros:**
- Access services on EC2 without public exposure (databases, web servers)
- No inbound security group rules needed
- Encrypted via SSM Session Manager TLS 1.2
- Multiple simultaneous port forwards supported

**Cons:**
- Requires SSM agent 2.3.672.0+ (Ubuntu 24.04 has this)
- Each port forward is a separate background process (resource overhead)
- No automatic port conflict resolution (must manually configure)
- Port forwards terminate when main session ends

### New Functions Needed

| Function | Location | Responsibility |
|----------|----------|----------------|
| `start_port_forward()` | run-devbox.sh | Launch single port forwarding session |
| `setup_port_forwards()` | run-devbox.sh | Parse config and start all mappings |
| `cleanup_port_forwards()` | run-devbox.sh | Kill background port forward processes |
| `validate_port_mappings()` | run-devbox.sh | Validate config format |
| `check_port_available()` | run-devbox.sh | Check if local port in use |

### New Config Variables

```bash
# config.env additions
PORT_FORWARD_MAPPINGS=""           # Space-delimited "local:remote" pairs
ENABLE_PORT_FORWARDING=false       # Auto-enable forwarding on connect
```

## Cross-Feature Dependencies

### Build Order Recommendation

Based on dependencies and complexity:

1. **Pricing Display** (lowest complexity, no dependencies)
   - Pure query feature, no side effects
   - Adds value immediately without changing workflow
   - Estimated effort: 1-2 plans

2. **SSM Port Forwarding** (low complexity, no dependencies)
   - Well-documented AWS feature with clear CLI syntax
   - Self-contained: doesn't modify existing workflows
   - Estimated effort: 1-2 plans

3. **Idle Auto-Shutdown** (medium complexity, depends on pricing for display)
   - Requires background process management
   - Benefits from pricing display ("Saved $X by auto-stopping")
   - Estimated effort: 2-3 plans

4. **Git Sync** (highest complexity, optional dependency on S3)
   - Most complex feature (bidirectional sync, conflict handling)
   - MVP (SSM-only) could come before S3-backed version
   - Estimated effort: 3-4 plans (MVP: 2 plans, S3: 1-2 plans)

### Shared Components

**Caching Strategy:**
- Pricing display uses `/tmp/devbox-pricing-cache-*.json`
- Could extend to cache CloudWatch metrics for idle detection
- Shared function: `check_cache_age()`, `write_cache()`, `read_cache()`

**Background Process Management:**
- Idle monitoring uses background process + trap
- Port forwarding uses background processes + PID tracking
- Shared pattern: PID file management, trap-based cleanup

**SSM Command Execution:**
- Git sync uses `send-command` for file transfer
- Idle monitoring uses `send-command` for in-session warnings
- Could extract common `send_ssm_command()` wrapper function

## Modified Architecture (With All Features)

```
┌───────────────────────────────────────────────────────────────┐
│                    Mac Developer Machine                       │
├───────────────────────────────────────────────────────────────┤
│  run-devbox.sh (enhanced orchestrator)                         │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐         │
│  │ Validation   │→ │ Provisioning │→ │  Connection  │         │
│  │ - AWS CLI    │  │ - VPC select │  │ - SSM wait   │         │
│  │ - Creds      │  │ - Pricing ←──┼──│ - Git sync → │         │
│  │ - SSM plugin │  │ - Launch EC2 │  │ - Port fwd → │         │
│  │ - Port check │  │ - IAM/SG     │  │ - Session    │         │
│  └──────────────┘  └──────────────┘  └──────┬───────┘         │
│                                              ↓                  │
│  Background Processes:                 [Active Session]        │
│  - Idle monitor (CloudWatch polling)                           │
│  - Port forwards (SSM tunnels)                                 │
│                                              ↓                  │
│  ┌─────────────────────────────────────────────────────┐       │
│  │ Lifecycle Management (enhanced)                      │       │
│  │ - Git sync back ← Instance                           │       │
│  │ - Stop idle instances (auto or manual)               │       │
│  │ - Cleanup port forwards                              │       │
│  └─────────────────────────────────────────────────────┘       │
│                                                                 │
│  config.env (enhanced)                                         │
│  - [Existing vars...]                                          │
│  - ENABLE_IDLE_MONITOR, IDLE_TIMEOUT_MINUTES                   │
│  - ENABLE_PRICING_DISPLAY, PRICING_CACHE_HOURS                 │
│  - GIT_SYNC_ENABLED, GIT_SYNC_DIRECTORY, GIT_SYNC_METHOD       │
│  - PORT_FORWARD_MAPPINGS, ENABLE_PORT_FORWARDING               │
│                                                                 │
│  Caches:                                                        │
│  - /tmp/devbox-pricing-cache-*.json (pricing data)             │
│  - /tmp/devbox-sync.tar.gz (git sync temp)                     │
│  - /tmp/devbox-port-forwards.pids (port forward tracking)      │
└───────────────────────────────────────────────────────────────┘
                  ↓ SSM Session + Port Forwards + Git Sync
┌───────────────────────────────────────────────────────────────┐
│                    AWS EC2 Instance                            │
├───────────────────────────────────────────────────────────────┤
│  bootstrap.sh (minimal changes)                                │
│  - System updates                                              │
│  - Install: git, curl, jq, ripgrep, tmux, build-essential     │
│  - Install Claude Code                                         │
│  - Create /home/ssm-user/workspace (git sync target)           │
│  - Write /var/lib/devbox/bootstrap-complete marker            │
│                                                                 │
│  Runtime:                                                       │
│  - CloudWatch agent publishes CPUUtilization (default)         │
│  - SSM agent handles port forwarding sessions                  │
│  - /home/ssm-user/workspace syncs with Mac                     │
└───────────────────────────────────────────────────────────────┘
                            ↓
┌───────────────────────────────────────────────────────────────┐
│                      AWS Services                              │
├───────────────────────────────────────────────────────────────┤
│  CloudWatch: CPUUtilization metrics (5-min granularity)        │
│  Pricing API: OnDemand pricing (us-east-1 endpoint)            │
│  SSM: Session Manager, send-command, port forwarding           │
│  S3 (optional): Large file sync for git repos >40KB            │
└───────────────────────────────────────────────────────────────┘
```

## IAM Permission Changes

### New Permissions Required (Mac User)

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ExistingPermissions",
      "Effect": "Allow",
      "Action": [
        "ec2:*",
        "iam:*",
        "ssm:StartSession",
        "ssm:DescribeInstanceInformation"
      ],
      "Resource": "*"
    },
    {
      "Sid": "IdleMonitoring",
      "Effect": "Allow",
      "Action": [
        "cloudwatch:GetMetricStatistics"
      ],
      "Resource": "*"
    },
    {
      "Sid": "PricingDisplay",
      "Effect": "Allow",
      "Action": [
        "pricing:GetProducts"
      ],
      "Resource": "*"
    },
    {
      "Sid": "GitSyncViaSendCommand",
      "Effect": "Allow",
      "Action": [
        "ssm:SendCommand",
        "ssm:GetCommandInvocation",
        "ssm:ListCommands"
      ],
      "Resource": "*"
    },
    {
      "Sid": "GitSyncViaS3Optional",
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:GetObject",
        "s3:DeleteObject"
      ],
      "Resource": "arn:aws:s3:::devbox-sync-*/*"
    }
  ]
}
```

### EC2 Instance Profile Changes

No additional permissions needed (SSM agent already has required access).

## Anti-Patterns to Avoid

### Anti-Pattern 1: Polling CloudWatch Too Frequently

**What people might do:** Poll CloudWatch every 30 seconds for idle detection to reduce stop lag.

**Why it's wrong:**
- CloudWatch metrics have 5-minute granularity by default (1-minute for detailed monitoring)
- Polling faster doesn't get newer data, just wastes API calls
- Cost: CloudWatch API calls are free for metrics, but rate limits apply

**Do this instead:** Poll every 5 minutes, aligned with CloudWatch data point intervals.

### Anti-Pattern 2: Syncing Entire .git Directory

**What people might do:** Include `.git` in sync tarball for "complete" sync.

**Why it's wrong:**
- `.git` can be very large (full history, objects, refs)
- SSM has 48KB output limit (tarball would exceed immediately)
- Git objects are binary and don't compress well
- Not needed: working tree is sufficient for editing

**Do this instead:** Exclude `.git`, `node_modules`, `.venv`, and other generated files. Sync only source files.

### Anti-Pattern 3: Hard-Coding Region in Pricing Queries

**What people might do:** Always query `us-east-1` pricing regardless of instance region.

**Why it's wrong:**
- EC2 pricing varies by region (us-east-1 ≠ us-west-2)
- Displays incorrect cost estimates to users
- Users make decisions based on wrong information

**Do this instead:** Query pricing for the same region as the instance, using region-to-location mapping.

### Anti-Pattern 4: Blocking Session Start for Sync

**What people might do:** Wait for git sync completion before allowing SSM session to start.

**Why it's wrong:**
- Sync failures block entire workflow (bad UX)
- Large repos = long wait times before user can connect
- Sync should be optional/background operation

**Do this instead:** Make sync asynchronous (background) or prompt user to skip on failure. Session should always be accessible.

## Integration Testing Strategy

### Test Scenarios

1. **Idle Monitoring:**
   - Launch instance, verify monitor starts in background
   - Simulate low CPU (<2% for 15 min), verify auto-stop
   - Verify monitor stops when session ends manually

2. **Pricing Display:**
   - Launch instance, verify pricing shows in menu
   - Verify cache reuse (subsequent launches don't re-query API)
   - Test with different instance types and regions

3. **Git Sync:**
   - Create git repo locally, verify sync to instance
   - Modify files on instance, verify sync back on stop
   - Test size limits (fail gracefully at 48KB)

4. **Port Forwarding:**
   - Configure multiple port mappings, verify all tunnels start
   - Verify localhost:port connects to EC2 service
   - Verify cleanup (tunnels close when session ends)

5. **Cross-Feature:**
   - Enable all features simultaneously, verify no conflicts
   - Verify background processes don't interfere with each other
   - Verify trap cleanup handles all processes correctly

## File Structure Changes

```
/workspace/
├── run-devbox.sh          # +300 LOC for new features
├── bootstrap.sh           # +10 LOC (workspace dir setup)
├── config.env             # +10 config variables
├── config.env.example     # Mirror of config.env
└── /tmp/                  # Runtime caches (gitignored)
    ├── devbox-pricing-cache-*.json
    ├── devbox-sync.tar.gz
    └── devbox-port-forwards.pids
```

**Estimated LOC Growth:**
- Idle monitoring: ~100 LOC
- Pricing display: ~80 LOC
- Git sync (SSM method): ~120 LOC
- Port forwarding: ~60 LOC
- Shared utilities: ~40 LOC
- **Total: ~400 LOC** (30% growth on existing 1,319 LOC)

**File count:** No new files (all features integrate into existing scripts)

## Sources

### AWS SSM Port Forwarding
- [AWS Blog: New Port Forwarding Using AWS System Manager Session Manager](https://aws.amazon.com/blogs/aws/new-port-forwarding-using-aws-system-manager-sessions-manager/)
- [AWS Docs: Start a session - SSM](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)
- [AWS re:Post: Creating port forwarding using Session Manager](https://repost.aws/knowledge-center/systems-manager-ssm-port-forwarding)

### AWS Pricing API
- [AWS Docs: Finding services and products using Price List Query API](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/using-price-list-query-api.html)
- [PilotCore: How to Use the AWS Price List API with Examples](https://pilotcore.io/blog/how-to-use-aws-price-list-api-examples)
- [EC2 On-Demand Instance Pricing](https://aws.amazon.com/ec2/pricing/on-demand/)

### CloudWatch Metrics for Idle Detection
- [AWS Docs: CloudWatch metrics available for EC2 instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/viewing_metrics_with_cloudwatch.html)
- [Medium: Save AWS EC2 Cost by Automatically Stopping Idle Instance Using Lambda and CloudWatch](https://medium.com/@Hironsan/save-aws-ec2-cost-by-automatically-stopping-idle-instance-using-lambda-and-cloudwatch-759edd62b27d)
- [Usage.ai: How to Identify Idle & Underutilized AWS Resources (2026)](https://www.usage.ai/blog/identify-idle-underutilized-aws-resources)

### Git Sync Automation
- [Medium: Synchronize Two Git Repositories with a Bash Script](https://medium.com/@sagarjgb/synchronize-two-git-repositories-with-a-bash-script-a-simple-solution-for-repo-sync-ca35e01897be)
- [Medium: Git Automation Using Shell Scripts](https://jishnun789.medium.com/git-automation-using-shell-scripts-e420767df36f)
- [Linux Bash: Using Git from Bash scripts for automation](https://www.linuxbash.sh/post/using-git-from-bash-scripts-for-automation)

---
*Architecture research for: Ephemeral EC2 Devbox CLI Feature Integration*
*Researched: 2026-02-19*
