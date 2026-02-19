# Domain Pitfalls: Developer Workflow Features for EC2 Devbox CLI

**Domain:** Adding idle auto-shutdown, pricing display, git sync, and SSM port forwarding to existing Bash-based EC2 management tool
**Researched:** 2026-02-19
**Confidence:** MEDIUM-HIGH (verified with official docs + web research)

---

## Table of Contents

1. [Critical Pitfalls](#critical-pitfalls)
2. [Moderate Pitfalls](#moderate-pitfalls)
3. [Minor Pitfalls](#minor-pitfalls)
4. [Phase-Specific Warnings](#phase-specific-warnings)
5. [Integration Pitfalls](#integration-pitfalls)

---

## Critical Pitfalls

These mistakes cause rewrites, data loss, or significant cost overruns.

### Pitfall 1: Idle Detection Doesn't Track Actual SSM Activity

**What goes wrong:**
Using `TMOUT`, `who -u`, or similar shell-level idle detection fails for SSM sessions because:
1. SSM sessions maintain keepalive traffic that prevents shell timeout
2. `who -u` doesn't accurately track SSM session activity (shows terminal idle, not user idle)
3. Users can trivially bypass `TMOUT` with `unset TMOUT` or by opening SFTP windows
4. Idle detection in remote sessions via SSM can't access GUI/input device information (xprintidle, HIDIdleTime)

**Why it happens:**
Developers assume shell-level idle detection works the same for local terminals and SSM sessions. [SSM sessions use multiplexed channels](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager.html) that maintain constant communication for session management.

**Consequences:**
- Instances stay running with active users despite idle timeout configuration
- False positives: shutting down instances with active work because shell appears idle
- Users frustrated by unexpected shutdowns during long-running builds/downloads
- Wasted development time implementing ineffective detection mechanisms

**Prevention:**

1. **Track SSM session state via AWS API, not shell-level idle detection:**
   ```bash
   # Check if SSM session is active on the instance
   aws ssm describe-sessions \
     --state Active \
     --filters "Key=Target,Value=$INSTANCE_ID" \
     --query 'Sessions[0].SessionId' \
     --output text
   ```

2. **Use last command execution timestamp from CloudWatch Logs:**
   - Configure Session Manager to send session logs to CloudWatch
   - Parse logs for last command timestamp
   - Compare with current time to determine idle duration
   - Note: [Logging isn't available for port forwarding or SSH sessions](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html) due to encryption

3. **Implement application-level keepalive from user side:**
   ```bash
   # In Mac client wrapper script
   while aws ssm describe-sessions --state Active \
     --filters "Key=SessionId,Value=$SESSION_ID" \
     --query 'Sessions[0]' --output text | grep -q .; do
     # Update timestamp file on Mac
     date +%s > ~/.devbox-last-activity
     sleep 60
   done
   ```

4. **Combine multiple signals:**
   - SSM session state (is session active?)
   - CloudWatch Logs last command timestamp (when was last command?)
   - User-side keepalive heartbeat (is Mac client still running?)
   - Instance CPU/network metrics (is work being done?)

5. **Don't rely on `TMOUT`** - [users can easily bypass it](https://www.cyberciti.biz/faq/linux-unix-login-bash-shell-force-time-outs/), and SFTP sessions prevent it from working entirely.

**Detection:**
- Instances shut down during active sessions
- Idle timeout never triggers despite configuration
- Users report `TMOUT` variable mysteriously unset
- Timeout behavior differs between direct sessions and sessions with port forwarding

**Phase Impact:** Phase 1 (Idle Auto-Shutdown) - requires fundamental architecture decision upfront

---

### Pitfall 2: SSM Port Forwarding Conflicts with Multiple Concurrent Sessions

**What goes wrong:**
Opening multiple SSM sessions (regular terminal + port forwarding) to the same instance causes:
1. [Race condition creating `ssm-user` on first parallel session](https://github.com/aws/amazon-ssm-agent/issues/573) - home directory permissions get corrupted
2. [Too many Session Manager worker processes](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html) exceeding OS file notification limits (default 128 `max_user_instances`)
3. Port forwarding sessions fail with cryptic `document worker timed out` errors
4. Long-running sessions cause [managed node to become unresponsive or crash](https://repost.aws/questions/QUg8ZbWfDES8qKlZl-pxSDWg/ssm-session-hangs)

**Why it happens:**
SSM Session Manager wasn't designed for high-concurrency scenarios. Each session spawns worker processes that consume OS-level resources. The instance-side SSM agent has limitations around parallel session initialization.

**Consequences:**
- Port forwarding silently fails when terminal session is active
- User experience degrades: "why can't I forward a port while connected?"
- Instance becomes unresponsive requiring forced termination
- Difficult to debug: logs show "document worker timed out" without clear cause
- Race conditions are intermittent and hard to reproduce

**Prevention:**

1. **Increase OS file notification limits in user-data:**
   ```bash
   # In bootstrap script
   echo 'fs.inotify.max_user_instances = 8192' | sudo tee -a /etc/sysctl.conf
   sudo sysctl -p
   ```
   This raises the limit from [default 128 to 8192](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html).

2. **Use single multiplexed SSM session for both terminal + port forwarding:**
   ```bash
   # Start port forwarding in background before terminal session
   aws ssm start-session \
     --target "$INSTANCE_ID" \
     --document-name AWS-StartPortForwardingSession \
     --parameters "portNumber=8080,localPortNumber=8080" &

   PORT_FWD_PID=$!

   # Then start terminal session
   aws ssm start-session --target "$INSTANCE_ID"

   # Cleanup port forwarding on exit
   kill $PORT_FWD_PID
   ```

3. **Serialize session creation with delays:**
   ```bash
   # Wait 5 seconds between session starts to avoid race condition
   start_session_1
   sleep 5
   start_session_2
   ```

4. **Monitor and terminate unused sessions:**
   ```bash
   # Cleanup old sessions before starting new ones
   aws ssm describe-sessions --state Active \
     --filters "Key=Target,Value=$INSTANCE_ID" \
     --query 'Sessions[].SessionId' --output text | \
   while read -r session_id; do
     aws ssm terminate-session --session-id "$session_id"
   done
   ```

5. **Decrease SSM Agent log retention** to prevent long-running session issues:
   ```bash
   # In user-data
   cat > /etc/amazon/ssm/seelog.xml <<'EOF'
   <seelog type="adaptive" mininterval="2000000" maxinterval="100000000"
       critmsgcount="500" minlevel="info">
       <outputs formatid="fmtinfo">
           <rollingfile type="size" filename="/var/log/amazon/ssm/amazon-ssm-agent.log"
               maxsize="30000000" maxrolls="5"/>
       </outputs>
   </seelog>
   EOF
   ```

**Detection:**
- Error messages containing "document worker timed out"
- Port forwarding fails when terminal session exists
- `inotify_add_watch` errors in system logs
- Instance becoming unresponsive after 2-3 concurrent sessions
- SSM agent logs showing duplicate `ssm-user` creation attempts

**Phase Impact:** Phase 4 (Port Forwarding) - must address before releasing feature

---

### Pitfall 3: IAM Permissions Missing for Port Forwarding Document

**What goes wrong:**
Standard SSM session permissions don't include the port forwarding document. Users get [`AccessDeniedException` with message "no session policy allows the ssm:StartSession"](https://repost.aws/knowledge-center/systems-manager-ssm-port-forwarding) even though they can start regular sessions.

**Why it happens:**
Port forwarding requires explicit permission to the [`AWS-StartPortForwardingSession` document ARN](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html). Many IAM policies only grant `ssm:StartSession` on instance resources, not document resources.

**Consequences:**
- Port forwarding silently fails with unhelpful error message
- Users can connect to terminal but not forward ports
- Difficult to diagnose: looks like network issue, not IAM issue
- Frustration: "it worked yesterday, why not today?"

**Prevention:**

1. **Include document ARN in IAM policy:**
   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Effect": "Allow",
         "Action": ["ssm:StartSession"],
         "Resource": [
           "arn:aws:ec2:*:*:instance/*",
           "arn:aws:ssm:*::document/AWS-StartPortForwardingSession"
         ]
       }
     ]
   }
   ```

2. **Verify permissions before attempting port forwarding:**
   ```bash
   # Pre-flight check
   aws iam simulate-principal-policy \
     --policy-source-arn "$USER_ROLE_ARN" \
     --action-names ssm:StartSession \
     --resource-arns "arn:aws:ssm:$REGION::document/AWS-StartPortForwardingSession"
   ```

3. **Use least-privilege with conditions:**
   ```json
   {
     "Effect": "Allow",
     "Action": ["ssm:StartSession"],
     "Resource": ["arn:aws:ssm:*::document/AWS-StartPortForwardingSession"],
     "Condition": {
       "StringLike": {
         "ssm:resourceTag/devbox": "true"
       }
     }
   }
   ```

4. **Document IAM requirements clearly** in project README and error messages

**Detection:**
- Error: "User is not authorized to perform: ssm:StartSession"
- Regular sessions work but port forwarding fails
- Works for admin users but not regular users

**Phase Impact:** Phase 4 (Port Forwarding) - infrastructure prerequisite

---

### Pitfall 4: Git Sync Uses Wrong Remote or Branch

**What goes wrong:**
Automatically detecting git remote from Mac CWD and cloning on EC2 can fail when:
1. Local repo has multiple remotes (origin, upstream, fork) - which one to use?
2. Current branch is feature branch not pushed to remote yet
3. Remote URL uses SSH but EC2 doesn't have SSH keys configured
4. [GitHub token expires](https://www.datacamp.com/tutorial/git-clone-command) breaking clone mid-workflow
5. Remote repo is private and EC2 has no authentication

**Why it happens:**
Git remote detection has many edge cases. Developers work with complex git workflows (forks, multiple remotes, unpushed branches) that simple `git remote get-url origin` doesn't handle.

**Consequences:**
- EC2 clones wrong repository (fork instead of upstream)
- Clone fails because branch doesn't exist on remote
- Authentication failures with cryptic git errors
- EC2 gets stale code from wrong branch
- Data loss if user expects uncommitted changes to sync

**Prevention:**

1. **Verify remote exists and is accessible before cloning:**
   ```bash
   # On Mac, validate remote URL
   REMOTE_URL=$(git remote get-url origin 2>/dev/null)
   if [[ -z "$REMOTE_URL" ]]; then
     echo "Error: No git remote 'origin' found in current directory"
     exit 1
   fi

   # Check if current branch is pushed
   BRANCH=$(git rev-parse --abbrev-ref HEAD)
   if ! git ls-remote --exit-code --heads origin "$BRANCH" &>/dev/null; then
     echo "Warning: Current branch '$BRANCH' not pushed to origin"
     echo "Will clone default branch instead"
   fi
   ```

2. **Convert SSH URLs to HTTPS for EC2:**
   ```bash
   # Transform git@github.com:user/repo.git -> https://github.com/user/repo.git
   REMOTE_URL=$(echo "$REMOTE_URL" | sed 's|git@github.com:|https://github.com/|')
   ```

3. **Use GitHub CLI for authentication:**
   ```bash
   # In EC2 user-data, install gh CLI
   curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | \
     sudo dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg

   # Mac client sends GITHUB_TOKEN as SSM parameter
   aws ssm send-command \
     --instance-ids "$INSTANCE_ID" \
     --document-name AWS-RunShellScript \
     --parameters commands=["export GITHUB_TOKEN=xxx && gh auth login --with-token"]
   ```

4. **Clone specific commit SHA instead of branch:**
   ```bash
   # On Mac, get current commit
   COMMIT_SHA=$(git rev-parse HEAD)

   # On EC2, clone and checkout specific commit
   git clone "$REMOTE_URL" repo
   cd repo
   git checkout "$COMMIT_SHA"
   ```
   This ensures exact code match regardless of branch state.

5. **Provide override mechanism:**
   ```bash
   # Allow user to specify exact remote and branch
   devbox up --git-remote upstream --git-branch main
   ```

6. **Handle uncommitted changes:**
   ```bash
   # Warn user if there are uncommitted changes
   if ! git diff-index --quiet HEAD --; then
     echo "Warning: You have uncommitted changes that won't be synced to EC2"
     read -p "Continue anyway? (y/n) " -n 1 -r
     [[ ! $REPLY =~ ^[Yy]$ ]] && exit 1
   fi
   ```

**Detection:**
- EC2 has different code than Mac
- Clone fails with "repository not found"
- Clone fails with "branch not found"
- Authentication errors during clone
- Wrong repository cloned (fork instead of upstream)

**Phase Impact:** Phase 3 (Git Sync) - core functionality must work reliably

---

### Pitfall 5: Pricing Calculation Missing Hidden Costs

**What goes wrong:**
[Real-world costs often differ from estimates](https://costgoat.com/compare/aws-pricing-calculator) because:
1. Data transfer costs aren't tracked (SSM data, git clone bandwidth, CloudWatch logs)
2. [NAT Gateway fees ($32/month minimum + $0.045/GB)](https://bminfotrade.com/blog/cloud-computing/aws-pricing-in-2026) if using private subnets
3. [CloudWatch custom metrics and API calls](https://www.wiz.io/academy/cloud-cost/cloudwatch-costs) for idle monitoring
4. EBS volume charges continue even when instance is stopped
5. [Enhanced monitoring adds $0.25/month per resource](https://costgoat.com/pricing/aws-compute-optimizer)

**Why it happens:**
EC2 instance pricing is just one component. [AWS bills for many associated resources](https://cloudburn.io/blog/amazon-ec2-pricing) that aren't obvious. Data transfer between AZs, to internet, and through NAT Gateways all incur charges.

**Consequences:**
- Pricing display shows $0.05/hour, actual bill is $0.12/hour
- Users surprised by unexpectedly high bills
- Loss of trust in pricing estimates
- Can't track ROI of idle shutdown feature

**Prevention:**

1. **Include all cost components in calculation:**
   ```bash
   # Instance cost (per second billing)
   INSTANCE_COST=$(aws pricing get-products \
     --service-code AmazonEC2 \
     --filters "Type=TERM_MATCH,Field=instanceType,Value=$INSTANCE_TYPE" \
     --query 'PriceList[0]' --output text | \
     jq -r '.terms.OnDemand[].priceDimensions[].pricePerUnit.USD')

   # EBS cost (per GB-month, pro-rated)
   EBS_GB=20
   EBS_MONTHLY=0.08  # gp3 pricing
   EBS_HOURLY=$(echo "$EBS_GB * $EBS_MONTHLY / 730" | bc -l)

   # Data transfer estimate (first 100GB/month free)
   DATA_TRANSFER_GB=5  # Estimate for SSM + git clone
   DATA_TRANSFER_COST=$(echo "$DATA_TRANSFER_GB * 0.09" | bc -l)

   # NAT Gateway (if applicable)
   NAT_HOURLY=0.045
   NAT_DATA_HOURLY=$(echo "$DATA_TRANSFER_GB * 0.045 / 24" | bc -l)

   TOTAL_HOURLY=$(echo "$INSTANCE_COST + $EBS_HOURLY + $NAT_HOURLY + $NAT_DATA_HOURLY" | bc -l)
   ```

2. **Track actual costs via Cost Explorer API:**
   ```bash
   # Get actual cost for the running instance (1 hour delay)
   aws ce get-cost-and-usage \
     --time-period Start=$(date -u -d '2 hours ago' +%Y-%m-%d),End=$(date -u +%Y-%m-%d) \
     --granularity HOURLY \
     --metrics BlendedCost \
     --filter file://filter.json

   # filter.json filters by instance ID tag
   ```
   Note: [Cost Explorer data has 1-2 hour delay](https://docs.aws.amazon.com/cost-management/latest/userguide/ce-what-is.html), can't show real-time costs.

3. **Show cost estimate with disclaimer:**
   ```bash
   echo "Estimated cost: \$${TOTAL_HOURLY}/hour"
   echo "Note: Actual costs may vary due to data transfer, NAT Gateway, and CloudWatch charges"
   echo "Check AWS Cost Explorer for precise billing"
   ```

4. **Provide cost breakdown:**
   ```bash
   echo "Cost Breakdown:"
   echo "  Instance (${INSTANCE_TYPE}): \$${INSTANCE_COST}/hour"
   echo "  EBS (${EBS_GB}GB gp3):        \$${EBS_HOURLY}/hour"
   echo "  NAT Gateway:                 \$${NAT_HOURLY}/hour (if private subnet)"
   echo "  Data transfer:               ~\$${DATA_TRANSFER_COST} (session total)"
   echo "  ----------------------------------------"
   echo "  Total estimate:              \$${TOTAL_HOURLY}/hour"
   ```

5. **Track session duration accurately:**
   ```bash
   # Record start time on instance launch
   START_TIME=$(date +%s)
   echo "$START_TIME" | aws ssm put-parameter \
     --name "/devbox/$INSTANCE_ID/start-time" \
     --value - \
     --overwrite

   # Calculate actual runtime on shutdown
   END_TIME=$(date +%s)
   DURATION_HOURS=$(echo "($END_TIME - $START_TIME) / 3600" | bc -l)
   TOTAL_COST=$(echo "$DURATION_HOURS * $TOTAL_HOURLY" | bc -l)
   ```

6. **Note pricing API limitations:**
   - [AWS Pricing API](https://calculator.aws/) returns list prices, not your negotiated rates
   - Spot instance pricing requires different API calls
   - Some costs (like NAT Gateway data processing) aren't predictable upfront

**Detection:**
- Displayed cost doesn't match CloudWatch billing metrics
- Users report "cost is higher than estimate"
- Cost breakdown missing key components
- Estimate shows $0.00 for stopped instances (should show EBS cost)

**Phase Impact:** Phase 2 (Pricing Display) - core feature accuracy

---

### Pitfall 6: Background Idle Monitor Causes Zombie Processes

**What goes wrong:**
Running idle detection as a background job leads to:
1. [Orphaned processes](https://www.baeldung.com/linux/bash-background-jobs-loop) when parent script exits unexpectedly
2. Multiple idle monitors running simultaneously due to [lack of concurrency control](https://medium.com/cloud-life/parallel-processing-bash-with-limited-concurrency-e5d32c70269f)
3. Zombie processes accumulating over time
4. [Process explosion](https://labex.io/tutorials/linux-how-to-run-parallel-processes-in-bash-437966) from runaway background jobs overwhelming system resources

**Why it happens:**
Background jobs in Bash are easy to start but hard to manage. Without proper cleanup and concurrency limits, background processes leak.

**Consequences:**
- Idle monitor keeps running after instance should have shut down
- Multiple monitors interfere with each other (race conditions)
- System resource exhaustion from zombie processes
- Instance shutdown triggered multiple times simultaneously
- Difficult to debug: background processes aren't visible to users

**Prevention:**

1. **Use trap to cleanup background jobs:**
   ```bash
   cleanup() {
     # Kill all background jobs started by this script
     jobs -p | xargs -r kill 2>/dev/null || true
     # Or kill specific PID
     [[ -n "${IDLE_MONITOR_PID:-}" ]] && kill "$IDLE_MONITOR_PID" 2>/dev/null || true
   }
   trap cleanup EXIT INT TERM
   ```
   [Source: Bash background jobs management](https://www.baeldung.com/linux/bash-background-jobs-loop)

2. **Use lock file to prevent multiple monitors:**
   ```bash
   LOCK_FILE="/var/run/devbox-idle-monitor.lock"

   # Atomic lock creation with noclobber
   set -C
   if ! echo $$ > "$LOCK_FILE" 2>/dev/null; then
     echo "Idle monitor already running (PID: $(cat "$LOCK_FILE"))"
     exit 1
   fi
   set +C

   # Remove lock on exit
   trap "rm -f $LOCK_FILE" EXIT
   ```
   [Source: Safe locking mechanism in bash](http://wresch.github.io/2013/06/12/bash-safe-locking-mechanism.html)

3. **Use flock for robust file locking:**
   ```bash
   # Acquire exclusive lock, exit if can't
   exec 200>/var/lock/devbox-idle-monitor
   flock -n 200 || { echo "Idle monitor already running"; exit 1; }

   # Lock automatically released on script exit
   ```
   [Source: File locking in Linux](https://www.baeldung.com/linux/file-locking)

4. **Track background job PID and wait:**
   ```bash
   idle_monitor() {
     while true; do
       check_idle
       sleep 60
     done
   }

   # Start background monitor
   idle_monitor &
   IDLE_MONITOR_PID=$!

   # Wait for it to complete or be interrupted
   wait "$IDLE_MONITOR_PID"
   ```

5. **Use systemd service instead of background script:**
   ```bash
   # Create /etc/systemd/system/devbox-idle-monitor.service
   [Unit]
   Description=Devbox Idle Monitor

   [Service]
   Type=simple
   ExecStart=/usr/local/bin/devbox-idle-monitor
   Restart=on-failure

   [Install]
   WantedBy=multi-user.target
   ```
   Systemd handles process lifecycle, restart on crash, logging, etc.

6. **Be aware of signal handling limitations:**
   - [`kill -9` cannot be trapped](https://www.ludovicocaldara.net/dba/bash-tips-7-cleanup-on-exit/) - external monitoring still needed
   - [Bash waits for foreground command to complete before running trap](https://linuxvox.com/blog/bash-how-do-i-make-sub-processes-of-a-script-be-terminated-when-the-script-is-terminated/)
   - [Traps reset in subprocesses/pipelines](https://mywiki.wooledge.org/SignalTrap)

**Detection:**
- Multiple "idle monitor" processes visible in `ps aux`
- Log files show duplicate idle check messages
- Instance shuts down multiple times in rapid succession
- Background jobs still running after parent script exits
- Lock file exists but no process running

**Phase Impact:** Phase 1 (Idle Auto-Shutdown) - reliability critical

---

## Moderate Pitfalls

These cause user frustration or intermittent failures but can be worked around.

### Pitfall 7: Port Forwarding Session Terminates Terminal Session

**What goes wrong:**
[SSM port forwarding sessions can't be logged](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html) because SSH encrypts all data. When CloudWatch logging is enabled for Session Manager, port forwarding sessions may fail or interfere with terminal sessions.

**Why it happens:**
Session Manager logging configuration applies to all session types, but port forwarding uses SSH tunneling which is incompatible with logging.

**Consequences:**
- Port forwarding fails when logging is enabled
- Terminal session disconnects when port forwarding starts
- Inconsistent behavior between sessions

**Prevention:**

1. **Disable logging for port forwarding sessions** in Session Manager preferences
2. **Use separate session for port forwarding** (don't multiplex with terminal)
3. **Document limitation** that port forwarding sessions can't be logged

**Detection:**
- Port forwarding fails with logging enabled
- Terminal session drops when port forwarding starts

**Phase Impact:** Phase 4 (Port Forwarding) - feature limitation

---

### Pitfall 8: Idle Timeout Fires During Long-Running Build

**What goes wrong:**
Build/compilation/download running in background appears as "idle" because:
1. No interactive shell commands being executed
2. CPU/network activity not considered by naive idle detection
3. User opens new terminal tab, old tab appears idle

**Why it happens:**
Simple idle detection only tracks shell command execution, not actual work being done on the instance.

**Consequences:**
- Instance shuts down mid-build, losing progress
- User frustration: "I was using that!"
- Data loss if build artifacts not saved
- Wasted money re-running interrupted builds

**Prevention:**

1. **Check CPU/network utilization before shutdown:**
   ```bash
   # Get average CPU over last 5 minutes
   CPU_UTIL=$(top -bn2 -d 1 | grep "Cpu(s)" | tail -1 | awk '{print $2}' | cut -d'%' -f1)

   if (( $(echo "$CPU_UTIL > 10" | bc -l) )); then
     echo "CPU utilization ${CPU_UTIL}% - not idle"
     return
   fi

   # Check network traffic
   RX_BYTES_1=$(cat /sys/class/net/eth0/statistics/rx_bytes)
   sleep 60
   RX_BYTES_2=$(cat /sys/class/net/eth0/statistics/rx_bytes)
   RX_RATE=$(( (RX_BYTES_2 - RX_BYTES_1) / 60 ))

   if (( RX_RATE > 1024 )); then  # More than 1KB/s
     echo "Network activity detected - not idle"
     return
   fi
   ```

2. **Allow user to disable idle timeout:**
   ```bash
   # Create flag file to prevent shutdown
   touch /var/run/devbox-no-auto-shutdown

   # In idle monitor, check flag
   [[ -f /var/run/devbox-no-auto-shutdown ]] && return
   ```

3. **Send warning before shutdown:**
   ```bash
   # 5 minutes before shutdown
   wall "Idle timeout in 5 minutes. Create /var/run/devbox-no-auto-shutdown to prevent."
   sleep 300

   # Final check before shutdown
   [[ -f /var/run/devbox-no-auto-shutdown ]] || sudo shutdown -h now
   ```

4. **Track background jobs:**
   ```bash
   # Don't shutdown if background jobs exist
   BACKGROUND_JOBS=$(jobs -r | wc -l)
   if (( BACKGROUND_JOBS > 0 )); then
     echo "Background jobs running - not idle"
     return
   fi
   ```

**Detection:**
- Users complain about unexpected shutdowns
- Build logs show incomplete builds
- CloudWatch metrics show high CPU before shutdown

**Phase Impact:** Phase 1 (Idle Auto-Shutdown) - user experience

---

### Pitfall 9: Git Clone Fails Due to Large Repository Size

**What goes wrong:**
Cloning large repositories (>1GB) on ephemeral instances with limited EBS volumes causes:
1. Disk space exhaustion
2. Slow clone times (5+ minutes)
3. Network timeout during clone
4. Memory pressure on small instance types

**Why it happens:**
Git clones entire history by default. Large monorepos or repos with binary assets can be multi-gigabyte downloads.

**Consequences:**
- Instance provisioning takes too long (poor UX)
- Clone fails partway through with "no space left on device"
- Users frustrated by slow startup time
- Small instance types run out of memory during clone

**Prevention:**

1. **Use shallow clone with depth limit:**
   ```bash
   # Clone only last commit
   git clone --depth 1 "$REMOTE_URL" repo

   # Or last 10 commits
   git clone --depth 10 "$REMOTE_URL" repo
   ```
   [Source: Git clone performance optimization](https://www.datacamp.com/tutorial/git-clone-command)

2. **Use sparse checkout for large repos:**
   ```bash
   git clone --filter=blob:none --sparse "$REMOTE_URL" repo
   cd repo
   git sparse-checkout init --cone
   git sparse-checkout set src/  # Only checkout src/ directory
   ```

3. **Check available disk space before clone:**
   ```bash
   # Get repo size from GitHub API
   REPO_SIZE=$(curl -s "https://api.github.com/repos/$OWNER/$REPO" | jq -r '.size')
   AVAILABLE=$(df /home/ec2-user | tail -1 | awk '{print $4}')

   if (( REPO_SIZE * 2 > AVAILABLE )); then
     echo "Error: Not enough disk space. Repo: ${REPO_SIZE}KB, Available: ${AVAILABLE}KB"
     exit 1
   fi
   ```

4. **Clone asynchronously, don't block connection:**
   ```bash
   # In user-data, clone in background
   nohup git clone "$REMOTE_URL" /workspace/repo &> /var/log/git-clone.log &

   # Mark bootstrap complete immediately
   touch /var/run/bootstrap-complete

   # User connects, clone still in progress
   # Show progress: tail -f /var/log/git-clone.log
   ```

5. **Provide override for clone parameters:**
   ```bash
   devbox up --git-depth 1 --git-sparse "src/"
   ```

**Detection:**
- Instance provisioning takes >5 minutes
- Clone fails with "no space left on device"
- Instance becomes unresponsive during clone
- Error: "early EOF" or "RPC failed"

**Phase Impact:** Phase 3 (Git Sync) - performance optimization

---

### Pitfall 10: Pricing Display Doesn't Account for Stop vs Terminate

**What goes wrong:**
[When instances are stopped (not terminated)](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html):
- [Instance charges stop](https://repost.aws/questions/QUonMeCW1WSe6zYKIz_neqCw/do-i-get-charged-for-stopped-instances), but [EBS volume charges continue](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/how-ec2-instance-stop-start-works.html)
- [Elastic IP charges start](https://docs.rightscale.com/faq/clouds/aws/Whats_the_difference_between_Terminating_and_Stopping_an_EC2_Instance.html) ($0.005/hour) if IP is attached to stopped instance
- Users think stopped instance is free

**Why it happens:**
Confusion between stop (preserves instance for restart) and terminate (deletes instance completely).

**Consequences:**
- Unexpected charges for stopped instances
- EBS volumes accumulating costs
- Elastic IPs charging hourly fees
- User confusion: "I stopped it, why am I being charged?"

**Prevention:**

1. **Always terminate, never stop** for ephemeral devbox use case:
   ```bash
   # WRONG: Stopping leaves EBS charges
   aws ec2 stop-instances --instance-ids "$INSTANCE_ID"

   # CORRECT: Terminating deletes everything
   aws ec2 terminate-instances --instance-ids "$INSTANCE_ID"
   ```

2. **If using stop, show EBS cost clearly:**
   ```bash
   echo "Instance stopped - no compute charges"
   echo "EBS volume (${EBS_GB}GB) still charging: \$${EBS_COST}/hour"
   echo "Elastic IP (if attached) charging: \$0.005/hour"
   echo ""
   echo "Run 'devbox terminate' to stop all charges"
   ```

3. **Configure EBS volumes to delete on termination:**
   ```bash
   aws ec2 run-instances \
     --block-device-mappings '[
       {
         "DeviceName": "/dev/xvda",
         "Ebs": {
           "VolumeSize": 20,
           "DeleteOnTermination": true,
           "VolumeType": "gp3"
         }
       }
     ]' \
     ...
   ```

4. **Don't allocate Elastic IPs** for ephemeral instances - use default public IPs that are released on termination

**Detection:**
- AWS bill shows EBS charges for "terminated" instances
- Instance listed as "stopped" instead of "terminated"
- Elastic IP charges appear for idle periods

**Phase Impact:** Phase 2 (Pricing Display) - user education

---

### Pitfall 11: CloudWatch Logs Costs Accumulate from Verbose Session Logging

**What goes wrong:**
[CloudWatch Logs ingestion costs $0.50/GB](https://www.wiz.io/academy/cloud-cost/cloudwatch-costs). [Verbose Lambda/session logs can generate $20-50/month](https://bminfotrade.com/blog/cloud-computing/aws-pricing-in-2026). For idle detection monitoring sessions:
1. Every command logged to CloudWatch
2. Idle checks running every 60 seconds generate log spam
3. Debug-level logging left enabled in production
4. Log retention set to "never expire"

**Why it happens:**
CloudWatch logging is enabled by default in Session Manager preferences. Developers enable verbose logging for debugging and forget to disable it.

**Consequences:**
- Unexpected CloudWatch Logs charges
- Storage costs for retained logs
- [Log ingestion can exceed compute costs](https://cloudchipr.com/blog/cloudwatch-pricing) for short sessions
- Budget overruns

**Prevention:**

1. **Disable Session Manager logging if not needed:**
   ```bash
   # In Session Manager preferences
   aws ssm update-document \
     --name "SSM-SessionManagerRunShell" \
     --content '{"schemaVersion":"1.0","inputs":{"cloudWatchLogGroupName":"","cloudWatchEncryptionEnabled":false}}'
   ```

2. **Set aggressive log retention:**
   ```bash
   # 1 day retention for devbox logs
   aws logs put-retention-policy \
     --log-group-name /aws/ssm/devbox \
     --retention-in-days 1
   ```

3. **Use CloudWatch Logs Insights query limits:**
   ```bash
   # Query only last hour, not all history
   aws logs filter-log-events \
     --log-group-name /aws/ssm/devbox \
     --start-time $(date -d '1 hour ago' +%s)000
   ```

4. **Filter logs before sending to CloudWatch:**
   ```bash
   # In rsyslog config, only send ERROR level
   if $syslogseverity <= 3 then {
     action(type="omcloudwatch" ...)
   }
   ```

5. **Monitor CloudWatch Logs costs:**
   ```bash
   # Get ingestion volume
   aws logs describe-log-groups \
     --log-group-name-prefix /aws/ssm \
     --query 'logGroups[*].[logGroupName,storedBytes]' \
     --output table
   ```

6. **Alternative: Use S3 for log storage** (much cheaper):
   ```bash
   # Session Manager can send logs to S3
   # S3 storage: $0.023/GB vs CloudWatch: $0.50/GB
   ```

**Detection:**
- CloudWatch Logs charges higher than expected
- Log group size growing rapidly
- [Billing alert for CloudWatch Logs](https://www.economize.cloud/guides/aws-cloudwatch)

**Phase Impact:** Phase 1 (Idle Auto-Shutdown) if using CloudWatch for idle detection

---

## Minor Pitfalls

These cause inconvenience but are easy to work around.

### Pitfall 12: Port Forwarding Requires SSM Agent 3.1.1374.0+

**What goes wrong:**
[Port forwarding to remote hosts requires SSM Agent 3.1.1374.0+](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html). [Basic port forwarding requires 2.3.672.0+](https://repost.aws/knowledge-center/systems-manager-ssm-port-forwarding). Older AMIs have outdated SSM agent.

**Why it happens:**
AMIs aren't always updated with latest SSM agent versions. Amazon Linux 2023 usually has latest, but Ubuntu/Debian may lag.

**Consequences:**
- Port forwarding fails with "unsupported document" error
- Works on some AMIs, fails on others
- Difficult to diagnose version issue

**Prevention:**

1. **Update SSM agent in user-data:**
   ```bash
   #!/bin/bash
   # For Amazon Linux 2023
   sudo yum update -y amazon-ssm-agent

   # For Ubuntu
   sudo snap refresh amazon-ssm-agent

   # Verify version
   snap list amazon-ssm-agent
   ```

2. **Check version before attempting port forwarding:**
   ```bash
   AGENT_VERSION=$(aws ssm describe-instance-information \
     --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
     --query 'InstanceInformationList[0].AgentVersion' \
     --output text)

   REQUIRED_VERSION="2.3.672.0"
   if [[ "$(printf '%s\n' "$REQUIRED_VERSION" "$AGENT_VERSION" | sort -V | head -n1)" != "$REQUIRED_VERSION" ]]; then
     echo "Error: SSM Agent $AGENT_VERSION too old. Need $REQUIRED_VERSION+"
     exit 1
   fi
   ```

3. **Use AMIs with known-good SSM agent:**
   - Amazon Linux 2023 (latest AMI)
   - Ubuntu 22.04+ (recent AMIs)

**Detection:**
- Port forwarding fails with "document not supported"
- Error mentions SSM agent version

**Phase Impact:** Phase 4 (Port Forwarding) - prerequisite check

---

### Pitfall 13: Mac Sleep/Wake Breaks SSM Session Connection

**What goes wrong:**
When Mac goes to sleep, SSM session appears frozen. On wake, session is unresponsive. Instance continues running but connection is dead.

**Why it happens:**
TCP connection timeout during sleep. SSM Session Manager uses WebSocket over HTTPS which doesn't survive network interruption.

**Consequences:**
- Instance left running after Mac sleeps
- Session appears connected but is actually dead
- Idle detection doesn't trigger because session never formally ends
- Manual cleanup required

**Prevention:**

1. **Detect Mac sleep/wake and cleanup:**
   ```bash
   # Use caffeinate to prevent sleep during session
   caffeinate -i aws ssm start-session --target "$INSTANCE_ID"
   ```

2. **Add Mac sleep hook to terminate instance:**
   ```bash
   # Create ~/Library/LaunchAgents/com.devbox.sleepwatcher.plist
   # Use sleepwatcher utility to run cleanup on sleep
   sleepwatcher -s /usr/local/bin/devbox-cleanup
   ```

3. **Use session heartbeat to detect broken connection:**
   ```bash
   # On Mac, monitor session health
   while true; do
     if ! aws ssm describe-sessions \
       --state Active \
       --filters "Key=SessionId,Value=$SESSION_ID" | grep -q SessionId; then
       echo "Session died - cleaning up instance"
       cleanup
       break
     fi
     sleep 30
   done &
   ```

4. **Set aggressive instance timeout** (4 hours max) as fallback

**Detection:**
- Session unresponsive after Mac wake
- Instance still running after session should have ended
- No response to keyboard input

**Phase Impact:** Phase 1 (Idle Auto-Shutdown) - edge case handling

---

### Pitfall 14: Git Sync Overwrites Local Changes on EC2

**What goes wrong:**
If user manually modifies files on EC2, then re-runs `devbox up`, git sync clones fresh copy and overwrites changes.

**Why it happens:**
No mechanism to detect or preserve local changes on EC2 between sessions.

**Consequences:**
- Lost work if user edited files on EC2
- Confusion: "where did my changes go?"
- Data loss

**Prevention:**

1. **Check if git repo already exists:**
   ```bash
   # In git sync logic
   if [[ -d /workspace/repo/.git ]]; then
     cd /workspace/repo
     if ! git diff-index --quiet HEAD --; then
       echo "Warning: Local changes detected in EC2 workspace"
       echo "Stashing changes before sync..."
       git stash
     fi
     git pull origin "$BRANCH"
     echo "To restore stashed changes: git stash pop"
   else
     git clone "$REMOTE_URL" /workspace/repo
   fi
   ```

2. **Provide flag to skip git sync:**
   ```bash
   devbox up --no-git-sync  # Reuse existing workspace
   ```

3. **Document expected workflow:**
   - EC2 workspace is ephemeral
   - Push changes to remote before terminating
   - Don't rely on EC2 as source of truth

**Detection:**
- User complains about lost changes
- Git repo recreated on every launch

**Phase Impact:** Phase 3 (Git Sync) - user experience

---

### Pitfall 15: Pricing Display Shows Stale Data

**What goes wrong:**
[AWS Cost Explorer data has 1-2 hour delay](https://concurrencylabs.com/blog/calculate-near-realtime-pricing-serverless-applications/). Pricing display can't show truly real-time costs.

**Why it happens:**
AWS billing infrastructure aggregates costs asynchronously. No API provides real-time cost data.

**Consequences:**
- Pricing display shows $0.00 for first 1-2 hours
- Users think instance is free
- Confusion about actual costs

**Prevention:**

1. **Show estimate, not actual cost:**
   ```bash
   echo "Estimated cost: \$${TOTAL_HOURLY}/hour (based on list price)"
   echo "Actual cost available in 1-2 hours via Cost Explorer"
   ```

2. **Calculate client-side based on duration:**
   ```bash
   # Track exact start time
   START_TIME=$(date +%s)

   # On shutdown, calculate duration
   END_TIME=$(date +%s)
   DURATION_SECONDS=$((END_TIME - START_TIME))
   DURATION_HOURS=$(echo "scale=4; $DURATION_SECONDS / 3600" | bc)

   TOTAL_COST=$(echo "$DURATION_HOURS * $HOURLY_RATE" | bc)
   echo "Session cost: \$${TOTAL_COST} (${DURATION_HOURS} hours)"
   ```

3. **Provide link to Cost Explorer:**
   ```bash
   echo "View precise costs: https://console.aws.amazon.com/cost-management/home#/cost-explorer"
   ```

**Detection:**
- Pricing shows $0.00 when instance is clearly running
- Delay between instance termination and cost appearing

**Phase Impact:** Phase 2 (Pricing Display) - user education

---

## Phase-Specific Warnings

| Phase Topic | Likely Pitfall | Mitigation |
|-------------|---------------|------------|
| **Phase 1: Idle Auto-Shutdown** | Idle detection doesn't work for SSM sessions (Pitfall #1) | Use SSM API to check session state + CloudWatch Logs for last command timestamp |
| **Phase 1: Idle Auto-Shutdown** | Background idle monitor creates zombie processes (Pitfall #6) | Use flock, trap cleanup, or systemd service |
| **Phase 1: Idle Auto-Shutdown** | Idle timeout triggers during long builds (Pitfall #8) | Check CPU/network utilization, allow user override |
| **Phase 2: Pricing Display** | Missing hidden costs (NAT, data transfer, CloudWatch) (Pitfall #5) | Include all cost components, show breakdown |
| **Phase 2: Pricing Display** | Stop vs terminate confusion (Pitfall #10) | Always terminate, document EBS charges for stopped instances |
| **Phase 2: Pricing Display** | Stale Cost Explorer data (Pitfall #15) | Calculate client-side, show estimate with disclaimer |
| **Phase 3: Git Sync** | Wrong remote or unpushed branch (Pitfall #4) | Verify remote exists, convert SSH to HTTPS, clone specific commit |
| **Phase 3: Git Sync** | Large repo clone times/disk space (Pitfall #9) | Use shallow clone, sparse checkout, async clone |
| **Phase 3: Git Sync** | Overwrites local EC2 changes (Pitfall #14) | Check for existing repo, stash changes, document workflow |
| **Phase 4: Port Forwarding** | Multiple sessions cause worker process limit (Pitfall #2) | Increase `max_user_instances`, serialize sessions, cleanup old sessions |
| **Phase 4: Port Forwarding** | Missing IAM permissions for document (Pitfall #3) | Include `AWS-StartPortForwardingSession` document ARN in IAM policy |
| **Phase 4: Port Forwarding** | Logging interferes with port forwarding (Pitfall #7) | Disable logging for port forwarding sessions |
| **Phase 4: Port Forwarding** | Old SSM agent version (Pitfall #12) | Update agent in user-data, verify version |

---

## Integration Pitfalls

Specific to adding features to existing CLI tool.

### Pitfall 16: Feature Flags Create Combinatorial Complexity

**What goes wrong:**
Adding flags for each feature creates explosion of combinations:
- `--enable-idle-timeout` + `--git-sync` + `--pricing` + `--port-forward`
- 2^4 = 16 combinations to test
- Features interact in unexpected ways
- Code becomes spaghetti of conditionals

**Why it happens:**
Features developed independently without considering interactions.

**Consequences:**
- Bugs only appear with specific flag combinations
- Impossible to test all combinations
- User confusion about which flags to use
- Maintenance nightmare

**Prevention:**

1. **Make features always-on by default:**
   ```bash
   # Bad: require flags for every feature
   devbox up --git-sync --pricing --idle-timeout

   # Good: features enabled by default, flags to disable
   devbox up --no-git-sync --no-idle-timeout
   ```

2. **Use configuration profiles instead of flags:**
   ```bash
   # ~/.devbox/config.yaml
   defaults:
     git_sync: true
     idle_timeout_minutes: 60
     show_pricing: true
     port_forwarding_enabled: true
   ```

3. **Design features to be independent:**
   - Idle timeout works regardless of git sync
   - Pricing display works regardless of port forwarding
   - Minimize interdependencies

4. **Test common combinations explicitly:**
   ```bash
   # Integration test suite
   test_default_config
   test_git_sync_disabled
   test_no_idle_timeout
   test_all_features_disabled
   ```

**Detection:**
- Bug reports mention specific flag combinations
- Code has deeply nested `if [[ $FLAG1 ]] && [[ $FLAG2 ]]` conditionals
- Features break when used together

**Phase Impact:** All phases - architecture decision

---

### Pitfall 17: Adding Features Increases Bootstrap Time

**What goes wrong:**
Each feature adds startup latency:
- Git clone: +30 seconds to 5 minutes
- Installing monitoring tools: +10 seconds
- Configuring port forwarding: +5 seconds
- Total: provisioning takes 2-7 minutes instead of 30 seconds

**Why it happens:**
Features run sequentially in user-data. No parallelization or async execution.

**Consequences:**
- Poor user experience waiting for instance
- Users think tool is broken ("it's stuck")
- Temptation to skip features to reduce latency
- Can't compete with fast local development

**Prevention:**

1. **Parallelize independent operations:**
   ```bash
   # In user-data
   {
     install_monitoring_tools
   } &

   {
     clone_git_repo
   } &

   {
     configure_idle_timeout
   } &

   # Wait for all to complete
   wait
   ```

2. **Make bootstrap completion non-blocking:**
   ```bash
   # Mark ready immediately, continue setup in background
   touch /var/run/bootstrap-complete

   {
     git clone "$REMOTE_URL" /workspace/repo &> /var/log/git-clone.log
   } &

   # User can connect immediately, git clone finishes in background
   ```

3. **Use pre-baked AMIs with tools installed:**
   - Create custom AMI with Claude CLI, monitoring tools, etc.
   - User-data only needs to clone git repo
   - Reduces bootstrap from 2 minutes to 30 seconds

4. **Show progress to user:**
   ```bash
   # On Mac, poll for bootstrap completion
   echo "Provisioning instance..."
   while ! aws ssm describe-instance-information \
     --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
     --query 'InstanceInformationList[0].AgentVersion' \
     --output text | grep -q '[0-9]'; do
     echo -n "."
     sleep 5
   done
   echo " SSM ready"

   echo "Bootstrapping (git clone, install tools)..."
   # ... show actual progress
   ```

**Detection:**
- Users complain about slow provisioning
- Timeout errors during bootstrap
- High abandonment rate

**Phase Impact:** All phases - user experience critical

---

### Pitfall 18: Concurrent Operations Need Locking

**What goes wrong:**
Multiple features try to modify shared resources simultaneously:
1. Idle monitor + port forwarding both write to log file
2. Git sync + user commands modify filesystem
3. Pricing display + cleanup both query AWS APIs
4. [Race condition checking lock file existence and creating it](https://www.johndcook.com/blog/2024/02/12/avoiding-multiprocessing-errors-in-bash-shell/)

**Why it happens:**
Bash scripts don't have built-in concurrency control. Multiple background processes interfere.

**Consequences:**
- Corrupted log files
- Git repo in inconsistent state
- Duplicate API calls
- Race conditions causing intermittent failures

**Prevention:**

1. **Use atomic file creation for locks:**
   ```bash
   # WRONG: Check-then-create has race condition
   if [[ ! -f lock ]]; then
     touch lock  # Another process could create lock between check and touch
   fi

   # CORRECT: Atomic operation with noclobber
   set -C
   if echo $$ > lock 2>/dev/null; then
     # Lock acquired
     set +C
     trap "rm -f lock" EXIT
   else
     # Lock held by another process
     echo "Resource locked by PID $(cat lock)"
     exit 1
   fi
   ```
   [Source: Avoiding multiprocessing errors in Bash](https://www.johndcook.com/blog/2024/02/12/avoiding-multiprocessing-errors-in-bash-shell/)

2. **Use flock for file access:**
   ```bash
   # Multiple processes appending to log
   {
     flock -x 200
     echo "Log entry" >> /var/log/devbox.log
   } 200>/var/lock/devbox-log.lock
   ```
   [Source: File locking in Linux](https://www.baeldung.com/linux/file-locking)

3. **Use advisory locking for resources:**
   ```bash
   # Prevent concurrent git operations
   exec 200>/var/lock/devbox-git.lock
   flock -x 200 || { echo "Git operation in progress"; exit 1; }

   git pull origin main

   # Lock released on script exit
   ```

4. **Be aware of advisory locking limitations:**
   - [Locks are not enforced by OS](https://linuxvox.com/blog/flock-linux/) - processes must cooperate
   - [Process can ignore flock and still access file](https://www.baeldung.com/linux/file-locking)
   - [Mandatory locking requires filesystem mount option](https://www.baeldung.com/linux/file-locking)

5. **Prevent deadlocks:**
   - [Lock resources in same order](https://www.cgsecurity.org/Articles/SecProg/Art5/index.html)
   - Use timeouts: `flock -w 10 200` (wait max 10 seconds)
   - Document locking protocol

**Detection:**
- Corrupted files (logs, git repo)
- Intermittent failures
- Processes hanging indefinitely
- Error: "resource temporarily unavailable"

**Phase Impact:** All phases - reliability

---

## Sources

### Idle Detection
- [Kill Inactive and Idle Linux Users](https://raamdev.com/2007/kill-inactive-and-idle-linux-users/)
- [How To Auto Logout Users on Linux/UNIX: BASH/TCSH/SSH](https://www.cyberciti.biz/faq/linux-unix-login-bash-shell-force-time-outs/)
- [User Idle Time Detection](https://www.unix.com/shell-programming-and-scripting/60003-user-idle-time.html)
- [Inactivity and Idle Time on OS X](https://www.dssw.co.uk/blog/2015-01-21-inactivity-and-idle-time/)

### AWS Pricing
- [AWS Pricing in 2026: EC2, S3, RDS Cost Breakdown](https://bminfotrade.com/blog/cloud-computing/aws-pricing-in-2026)
- [Amazon EC2 Pricing Explained](https://cloudburn.io/blog/amazon-ec2-pricing)
- [CloudWatch Costs & Pricing in 2026](https://www.wiz.io/academy/cloud-cost/cloudwatch-costs)
- [AWS Compute Optimizer Pricing Calculator](https://costgoat.com/pricing/aws-compute-optimizer)
- [Calculate Near Real-Time Pricing for Serverless Applications](https://concurrencylabs.com/blog/calculate-near-realtime-pricing-serverless-applications/)

### SSM Session Manager
- [Creating Port Forwarding Using Session Manager](https://repost.aws/knowledge-center/systems-manager-ssm-port-forwarding)
- [Troubleshooting Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-troubleshooting.html)
- [Start a Session](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)
- [SSM Port Forwarding Issues with Multiple Sessions](https://github.com/aws/amazon-ssm-agent/issues/573)
- [AWS Systems Manager Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager.html)

### EC2 Instance Lifecycle
- [How EC2 Instance Stop and Start Works](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/how-ec2-instance-stop-start-works.html)
- [Difference Between Terminating and Stopping an EC2 Instance](https://docs.rightscale.com/faq/clouds/aws/Whats_the_difference_between_Terminating_and_Stopping_an_EC2_Instance.html)
- [Do I Get Charged for Stopped Instances?](https://repost.aws/questions/QUonMeCW1WSe6zYKIz_neqCw/do-i-get-charged-for-stopped-instances)
- [Stop and Start Amazon EC2 Instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html)

### Git Operations
- [Git Clone Command: From Basic Usage to Advanced Techniques](https://www.datacamp.com/tutorial/git-clone-command)
- [How to Git Clone a Remote Repository](https://www.geeksforgeeks.org/git/how-to-git-clone-a-remote-repository/)
- [Troubleshooting Cloning Errors](https://docs.github.com/en/repositories/creating-and-managing-repositories/troubleshooting-cloning-errors)
- [Git Clone Documentation](https://git-scm.com/docs/git-clone)

### Bash Process Management
- [Bash Tips & Tricks: Cleanup on EXIT with a trap](https://www.ludovicocaldara.net/dba/bash-tips-7-cleanup-on-exit/)
- [Bash: How to Terminate Sub-Processes When Script is Killed](https://linuxvox.com/blog/bash-how-do-i-make-sub-processes-of-a-script-be-terminated-when-the-script-is-terminated/)
- [Kill Child Jobs on Script Exit](https://aweirdimagination.net/2020/06/28/kill-child-jobs-on-script-exit/)
- [Background Jobs in a Loop in Bash](https://www.baeldung.com/linux/bash-background-jobs-loop)
- [Forward Signals to Child Processes Using trap](https://www.linuxbash.sh/post/forward-signals-to-child-processes-using-trap-and-kill--term-)
- [Parallel Processing in Bash with Limited Concurrency](https://medium.com/cloud-life/parallel-processing-bash-with-limited-concurrency-e5d32c70269f)
- [How to Run Parallel Processes in Bash](https://labex.io/tutorials/linux-how-to-run-parallel-processes-in-bash-437966)

### File Locking
- [Introduction to File Locking in Linux](https://www.baeldung.com/linux/file-locking)
- [Safe Locking Mechanism in Bash](http://wresch.github.io/2013/06/12/bash-safe-locking-mechanism.html)
- [Mastering flock in Linux](https://linuxvox.com/blog/flock-linux/)
- [Prevent Concurrent Cron Jobs Using flock](https://tech.mrleong.net/prevent-concurrent-cron-jobs-using-flock)
- [Safe Coding: Race Conditions](https://www.cgsecurity.org/Articles/SecProg/Art5/index.html)
- [Avoiding Multiprocessing Errors in Bash](https://www.johndcook.com/blog/2024/02/12/avoiding-multiprocessing-errors-in-bash-shell/)
- [Race Condition Vulnerability](https://www.geeksforgeeks.org/operating-systems/race-condition-vulnerability/)
