# Feature Research: v1.1 Developer Workflow Enhancements

**Domain:** Ephemeral EC2 devbox workflow features
**Researched:** 2026-02-19
**Confidence:** HIGH

## Context

This research covers ONLY the four new features planned for v1.1 milestone:
1. Idle auto-shutdown
2. Pricing display
3. Git sync
4. SSM port forwarding

**Existing v1.0 functionality (already built):**
- EC2 launch with SSM access
- Claude Code bootstrap
- Auto-stop on session exit
- Instance discovery menu (resume/terminate)
- Interactive VPC selection
- Vertical menu display

---

## Feature Landscape

### Table Stakes (Users Expect These)

Features users assume exist. Missing these = product feels incomplete.

| Feature | Why Expected | Complexity | Notes |
|---------|--------------|------------|-------|
| **Idle auto-shutdown** | "Implementing automated shutdown policies can reduce non-production costs by 70%" - cost optimization is expected for dev environments | MEDIUM | Activity detection is tricky; session-based is easier than true idle detection |
| **Session cost display** | "Without proper visibility, you can't track which teams or projects are driving your costs" - developers need to see what they spent | LOW | Simple calculation: runtime × hourly rate; pricing data available from AWS APIs |
| **Git repository detection** | Git-based workflows are universal for development; users expect their current project to follow them | LOW | `git remote -v` detection is standard; cloning is straightforward |
| **Local port access** | "Frontend on localhost:3000 fails to call API on localhost:8080" - web development requires port forwarding | MEDIUM | SSM supports port forwarding but requires one process per port |

### Differentiators (Competitive Advantage)

Features that set the product apart. Not required, but valuable.

| Feature | Value Proposition | Complexity | Notes |
|---------|-------------------|------------|-------|
| **Smart idle detection** | Detect terminal activity (not just session connection) for accurate idle timing | HIGH | Requires monitoring last command timestamp, keyboard activity; complex cross-platform |
| **Cost breakdown by phase** | Show bootstrap cost vs active work cost separately | MEDIUM | Adds value for understanding where time/money goes |
| **Automatic git credential forwarding** | SSH agent forwarding for seamless private repo access | MEDIUM | Security consideration: forwarding credentials to ephemeral instance |
| **Port forwarding preset profiles** | One-command setup for common stacks (web, MERN, Rails, etc.) | LOW | Simplifies multi-port forwarding for standard workflows |

### Anti-Features (Commonly Requested, Often Problematic)

Features that seem good but create problems.

| Feature | Why Requested | Why Problematic | Alternative |
|---------|---------------|-----------------|-------------|
| **Real-time cost tracking** | "I want to see live cost updates" | Pricing is billed hourly/monthly; sub-minute tracking is false precision | Show session duration and estimated cost on exit |
| **Automatic git push on shutdown** | "Never lose work" | Risky - can push broken code, conflicts, sensitive data | Warn about unpushed commits; let user decide |
| **Single SSM session for all ports** | "Simplify port forwarding setup" | AWS SSM limitation: one session per port; can't be fixed without AWS API change | Launch multiple sessions automatically; hide complexity |
| **Persistent SSH tunnel** | "Keep ports forwarded even when disconnected" | SSH tunnels die when session ends; would require background process management | Re-establish tunnels on reconnect; document behavior |

---

## Feature Dependencies

```
Instance Lifecycle (v1.0 - existing)
        │
        ├──requires──> Idle Auto-Shutdown
        │                   │
        │                   └──enhances──> Pricing Display
        │
        ├──requires──> Pricing Display
        │                   │
        │                   └──requires──> AWS Pricing API or hardcoded rates
        │
        ├──optional──> Git Sync
        │                   │
        │                   ├──requires──> Git credential handling
        │                   └──requires──> Current directory detection
        │
        └──requires──> SSM Port Forwarding
                            │
                            ├──requires──> Session Manager Plugin v1.2+
                            ├──requires──> SSM Agent 3.0.222.0+ (for multi-connection)
                            └──conflicts──> Single session for multiple ports (AWS limitation)
```

### Dependency Notes

- **Idle auto-shutdown enhances pricing display:** Accurate idle detection improves cost accuracy by not charging for inactive time
- **Git sync is optional for launch:** Users may not be in a git repo; feature should gracefully skip if not detected
- **SSM port forwarding conflicts with single session:** AWS SSM requires one `start-session` process per port; cannot be avoided
- **Pricing display requires rate data:** Either query AWS Pricing API (slow, complex) or hardcode common instance hourly rates (fast, simple but requires updates)

---

## Feature Deep Dive

### 1. Idle Auto-Shutdown

#### Current Behavior (v1.0)
Instance stops when SSM session disconnects (user exits terminal).

#### New Behavior (v1.1)
Detect terminal inactivity and stop instance after configurable timeout, even if session is still connected.

#### Implementation Approaches

**Option A: Session-based (SIMPLE - recommended for v1.1)**
- Track when last SSM session disconnects
- Start countdown timer
- Stop instance if no reconnection within timeout
- Complexity: LOW
- Limitation: Doesn't detect idle sessions that are still connected

**Option B: Activity-based (COMPLEX - defer to v2.0)**
- Monitor last command timestamp via shell history or `PROMPT_COMMAND`
- Track keyboard/mouse activity using `xprintidle` or similar
- Stop instance after N minutes of no activity
- Complexity: HIGH
- Benefits: True idle detection, even with connected sessions
- Challenges: Cross-platform detection, tmux/screen sessions, background processes

**Option C: Time-based (SIMPLE - good for cost control)**
- Stop instance after N hours regardless of activity
- Warn user at 15 min, 5 min, 1 min before shutdown
- Complexity: LOW
- Limitation: May interrupt active work

#### Recommended v1.1 Approach
**Session-based with configurable timeout:**
```bash
# config.env
IDLE_TIMEOUT_MINUTES=30  # Stop if disconnected for 30 min
MAX_SESSION_HOURS=8      # Hard limit: stop after 8 hours regardless
```

#### User Experience
```bash
# On disconnect
[INFO] Session disconnected at 14:32
[INFO] Instance will stop in 30 minutes if you don't reconnect
[INFO] Reconnect with: ./run-devbox.sh resume

# If timeout expires
[INFO] Instance i-abc123 stopped after 30 minutes idle
[INFO] Total session time: 2h 15m ($0.17)
```

#### Known Patterns
- tmux lock-after option: `set -g lock-after-time 600` (10 minutes)
- Auto-terminate idle terminals: `export TMOUT=3600` in /etc/profile
- Google Cloud Workstations: configurable idle timeout with auto-stop policies

#### Sources
- [Auto-Terminate Idle Terminals on RHEL 9 Using tmux](https://medium.com/@sharmanji20/boost-productivity-auto-terminate-idle-terminals-on-rhel-9-using-tmux-4188b475d5bc)
- [Configure Idle Timeout and Auto-Stop Policies to Reduce Google Cloud Workstation Costs](https://oneuptime.com/blog/post/2026-02-17-how-to-configure-idle-timeout-and-auto-stop-policies-to-reduce-google-cloud-workstation-costs/view)
- [Ephemeral Environments Cost Optimization 2026](https://northflank.com/blog/cloud-cost-optimization)

---

### 2. Pricing Display

#### Current Behavior (v1.0)
No cost visibility. Users don't know what they spent.

#### New Behavior (v1.1)
Display session cost after disconnect based on runtime and instance hourly rate.

#### Implementation Approaches

**Option A: Hardcoded rates (SIMPLE - recommended)**
```bash
# Hardcode common instance types
declare -A HOURLY_RATES=(
    ["t3.medium"]="0.0416"
    ["t3.large"]="0.0832"
    ["t3.xlarge"]="0.1664"
    ["t4g.medium"]="0.0336"
    ["c5.large"]="0.085"
)
```
- Complexity: LOW
- Maintenance: Update rates quarterly or when AWS changes pricing
- Accuracy: ~99% for On-Demand instances in us-east-1

**Option B: AWS Pricing API (COMPLEX)**
```bash
aws pricing get-products \
  --service-code AmazonEC2 \
  --filters "Type=TERM_MATCH,Field=instanceType,Value=t3.medium"
```
- Complexity: HIGH
- Benefits: Always accurate, includes region-specific pricing
- Challenges: API is slow (~2-5 seconds), complex JSON parsing, requires internet

**Option C: External pricing service (FRAGILE)**
- Use instances.vantage.sh API or similar
- Complexity: MEDIUM
- Risk: Third-party dependency, may break or change

#### Recommended v1.1 Approach
**Hardcoded rates with API fallback:**
1. Use hardcoded rates for common instance types
2. If instance type not in table, skip pricing (show runtime only)
3. Add pricing data update script for maintainers
4. Include disclaimer: "Estimated cost based on On-Demand pricing in us-east-1"

#### Calculation Logic
```bash
# Track instance start time (already done in v1.0 via tags)
START_TIME=$(aws ec2 describe-tags --filters "Name=resource-id,Values=$INSTANCE_ID" "Name=key,Values=devbox:started" --query 'Tags[0].Value' --output text)

# Calculate duration
NOW=$(date +%s)
RUNTIME_SECONDS=$((NOW - START_TIME))
RUNTIME_HOURS=$(echo "scale=2; $RUNTIME_SECONDS / 3600" | bc)

# Calculate cost
HOURLY_RATE=${HOURLY_RATES[$INSTANCE_TYPE]:-"unknown"}
COST=$(echo "scale=2; $RUNTIME_HOURS * $HOURLY_RATE" | bc)
```

#### User Experience
```bash
# On disconnect
[INFO] ═══════════════════════════════════════
[INFO] Session Summary
[INFO] ═══════════════════════════════════════
[INFO] Instance:      i-0abc123def456 (t3.medium)
[INFO] Started:       14:32:15
[INFO] Stopped:       16:47:22
[INFO] Duration:      2h 15m
[INFO] Estimated cost: $0.09 (On-Demand)
[INFO] ═══════════════════════════════════════
```

#### Cost Visibility Best Practices
- "Without proper tagging, you can't track which teams or projects are driving your costs" - use instance tags
- Calculator assumptions: 730 hours/month average (AWS standard)
- Display breakdown: bootstrap time vs active time (differentiator)

#### Sources
- [AWS EC2 Pricing](https://aws.amazon.com/ec2/pricing/)
- [AWS Pricing Calculator Assumptions](https://aws.amazon.com/calculator/calculator-assumptions/)
- [Ephemeral Environments: Keeping PR Deployment Costs Down to $0.16/day](https://medium.com/@eelzinaty/ephemeral-environments-keeping-your-pr-deployment-costs-down-to-0-16-per-development-day-6f62f109e4b2)

---

### 3. Git Sync

#### Current Behavior (v1.0)
No git integration. Users manually clone repos after connecting.

#### New Behavior (v1.1)
Detect git remote from current working directory on Mac, offer to clone on EC2 at launch.

#### Implementation Approach

**Detection Phase (Mac side):**
```bash
# 1. Check if current directory is a git repo
if git rev-parse --is-inside-work-tree &>/dev/null; then
    # 2. Get remote URL
    REMOTE_URL=$(git remote get-url origin 2>/dev/null)

    # 3. Get current branch
    CURRENT_BRANCH=$(git branch --show-current)

    # 4. Check for uncommitted changes
    if ! git diff-index --quiet HEAD --; then
        echo "[WARN] You have uncommitted changes. Push before disconnecting."
    fi
fi
```

**Clone Phase (EC2 side):**
```bash
# Pass via SSM session environment or command
aws ssm start-session --target "$INSTANCE_ID" \
  --parameters "command=[\"cd /home/ubuntu && git clone $REMOTE_URL && cd $(basename $REMOTE_URL .git) && git checkout $CURRENT_BRANCH\"]"
```

#### User Experience

**Scenario 1: Public repo**
```bash
$ ./run-devbox.sh launch
[INFO] Detected git repository: https://github.com/user/myproject.git
[INFO] Current branch: feature/add-api
[PROMPT] Clone repository on instance? [Y/n]: y
[INFO] Repository will be cloned to: ~/myproject
```

**Scenario 2: Private repo (SSH)**
```bash
$ ./run-devbox.sh launch
[INFO] Detected git repository: git@github.com:user/private-repo.git
[WARN] This is a private repository requiring SSH authentication
[PROMPT] Forward SSH agent to instance? [y/N]: y
[INFO] SSH agent forwarding enabled
[INFO] Your SSH keys will be available on the instance
```

**Scenario 3: Not in a git repo**
```bash
$ ./run-devbox.sh launch
[INFO] Not in a git repository. Skipping clone.
```

#### Authentication Handling

**For HTTPS repos (public):**
- No authentication needed
- Direct clone works

**For HTTPS repos (private):**
- Requires git credential helper
- Options:
  1. Prompt for GitHub Personal Access Token, store in EC2 credential helper
  2. Use AWS Secrets Manager to store token (complex)
  3. Convert to SSH and use agent forwarding

**For SSH repos (private):**
- Requires SSH key authentication
- **Recommended approach:** SSH agent forwarding
  ```bash
  # Mac side: ensure ssh-agent is running
  eval "$(ssh-agent -s)"
  ssh-add ~/.ssh/id_ed25519

  # Forward agent through SSM (requires custom document or wrapper)
  # Note: SSM doesn't natively support SSH agent forwarding
  # Workaround: Copy SSH key to instance (security risk) or use HTTPS + token
  ```

#### Security Considerations

**Credential forwarding risks:**
- SSH keys on ephemeral instance = temporary risk, but risk nonetheless
- Recommendation: Use short-lived tokens or deploy keys with read-only access
- Best practice: Prompt user, explain risk, require explicit consent

**Alternative: Deploy keys**
- Generate SSH key on instance
- User adds as GitHub deploy key (read-only)
- More secure but requires user action in GitHub UI

#### Configuration
```bash
# config.env
GIT_AUTO_CLONE=prompt    # Options: prompt, always, never
GIT_CREDENTIAL_MODE=ssh  # Options: ssh, token, manual
```

#### Known Patterns
- VS Code Remote-SSH: automatically forwards git credentials
- GitHub Codespaces: uses GitHub token authentication automatically
- GitLab: uses deploy tokens for ephemeral environments

#### Sources
- [Git Working with Remotes](https://git-scm.com/book/en/v2/Git-Basics-Working-with-Remotes)
- [How to Determine URL That Local Git Repo Was Cloned From](https://betterstack.com/community/questions/how-to-determine-url-that-local-git-repo-was-originally-cloned-from/)
- [Set Up SSH and Clone Repository Using SSH](https://phoenixnap.com/kb/git-clone-ssh)

---

### 4. SSM Port Forwarding

#### Current Behavior (v1.0)
No port forwarding. Users can't access web apps running on instance.

#### New Behavior (v1.1)
Forward common development ports from EC2 to localhost for testing web applications.

#### Common Development Ports

| Port | Purpose | Frameworks |
|------|---------|------------|
| **3000** | Frontend dev server | React (Vite), Next.js, Express |
| **8080** | Backend API | Spring Boot, Tomcat, many others |
| **5173** | Vite dev server | Vite (modern default) |
| **8000** | Alternative backend | Django, Python http.server |
| **27017** | MongoDB | MongoDB default port |
| **5432** | PostgreSQL | PostgreSQL default port |
| **6379** | Redis | Redis default port |

#### SSM Port Forwarding Mechanics

**Basic command:**
```bash
aws ssm start-session \
  --target "$INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["3000"],"localPortNumber":["3000"]}'
```

**Critical limitation:** One session per port
- Cannot forward multiple ports in a single session
- AWS limitation, not a bug
- Workaround: Start multiple sessions in parallel

#### Implementation Approach

**Option A: Launch multiple sessions (RECOMMENDED)**
```bash
# ports.conf or hardcoded defaults
FORWARD_PORTS=(3000 8080 27017)

for PORT in "${FORWARD_PORTS[@]}"; do
    aws ssm start-session \
        --target "$INSTANCE_ID" \
        --document-name AWS-StartPortForwardingSession \
        --parameters "{\"portNumber\":[\"$PORT\"],\"localPortNumber\":[\"$PORT\"]}" &
done
```

**Option B: User-specified ports**
```bash
$ ./run-devbox.sh connect --forward-ports 3000,8080,5432
[INFO] Forwarding ports: 3000, 8080, 5432
[INFO] Local access:
[INFO]   http://localhost:3000 → EC2:3000
[INFO]   http://localhost:8080 → EC2:8080
[INFO]   postgresql://localhost:5432 → EC2:5432
```

**Option C: Preset profiles (DIFFERENTIATOR)**
```bash
# Preset configurations
declare -A PORT_PROFILES=(
    ["web"]="3000 8080"
    ["mern"]="3000 8080 27017"
    ["rails"]="3000 5432 6379"
    ["django"]="8000 5432"
)

$ ./run-devbox.sh connect --profile mern
[INFO] Using MERN stack profile
[INFO] Forwarding ports: 3000 (React), 8080 (Express), 27017 (MongoDB)
```

#### User Experience

**Manual port forwarding:**
```bash
$ ./run-devbox.sh port-forward 3000
[INFO] Forwarding port 3000...
[INFO] Access your app at http://localhost:3000
[INFO] Press Ctrl+C to stop forwarding
```

**Auto-forwarding on connect:**
```bash
$ ./run-devbox.sh connect
[INFO] Connecting to i-0abc123...
[PROMPT] Detected Next.js project. Forward port 3000? [Y/n]: y
[INFO] Port 3000 forwarded to localhost:3000
[INFO] Starting session...
```

#### Process Management

**Challenge:** Multiple background `aws ssm` processes
- Need to track PIDs for cleanup
- Kill all port forwarding processes on disconnect
- Handle interrupts (Ctrl+C) gracefully

**Implementation:**
```bash
# Start port forwarding
declare -a PORT_FORWARD_PIDS=()

for PORT in "${PORTS[@]}"; do
    aws ssm start-session ... &
    PORT_FORWARD_PIDS+=($!)
done

# Cleanup on exit
cleanup() {
    echo "[INFO] Stopping port forwarding..."
    for PID in "${PORT_FORWARD_PIDS[@]}"; do
        kill "$PID" 2>/dev/null
    done
}
trap cleanup EXIT INT TERM
```

#### Prerequisites

**Local machine:**
- Session Manager Plugin v1.2+ (for port forwarding support)
- Verify: `session-manager-plugin --version`

**EC2 instance:**
- SSM Agent 3.0.222.0+ (for multiple simultaneous connections)
- Automatically installed on recent Amazon Linux 2, Ubuntu AMIs

**Port conflicts:**
```bash
# Check if local port is already in use
if lsof -Pi :3000 -sTCP:LISTEN -t >/dev/null ; then
    echo "[ERROR] Port 3000 already in use"
    echo "[INFO] Find process: lsof -i :3000"
    exit 1
fi
```

#### Remote Host Port Forwarding

**Bonus feature:** Forward to RDS/DocumentDB through instance
```bash
# Connect to private RDS through EC2 jump host
aws ssm start-session \
  --target "$INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters '{
    "host":["mydb.abc123.us-east-1.rds.amazonaws.com"],
    "portNumber":["5432"],
    "localPortNumber":["5432"]
  }'
```

Use case: Database in private subnet, accessible through devbox instance.

#### Known Patterns
- VS Code Remote-SSH: automatic port forwarding with notification toast
- GitHub Codespaces: automatic forwarding of detected ports (3000, 8080, etc.)
- Railway: automatic public URL generation for forwarded ports

#### Sources
- [New – Port Forwarding Using AWS System Manager Session Manager](https://aws.amazon.com/blogs/aws/new-port-forwarding-using-aws-system-manager-sessions-manager/)
- [Use Port Forwarding in AWS SSM Session Manager to Connect to Remote Hosts](https://aws.amazon.com/blogs/mt/use-port-forwarding-in-aws-systems-manager-session-manager-to-connect-to-remote-hosts/)
- [Port Forwarding Sessions Support Multiple Simultaneous Connections](https://aws.amazon.com/about-aws/whats-new/2020/10/port-forwarding-sessions-created-sessions-manager-support-multiple-simultaneous-connections/)
- [SSH Tunneling: The Complete Guide for 2026](https://devtoolbox.dedyn.io/blog/ssh-tunneling-complete-guide)

---

## MVP Recommendation

### Launch With (v1.1)

Prioritize based on user value and implementation complexity:

1. **Pricing Display** (LOW complexity, HIGH value)
   - Essential: Show session duration and estimated cost on disconnect
   - Defer: Cost breakdown by phase, live cost tracking
   - Rationale: Users need to know what they spent; hardcoded rates are simple and accurate enough

2. **SSM Port Forwarding** (MEDIUM complexity, HIGH value)
   - Essential: Forward common ports (3000, 8080) with manual specification
   - Defer: Auto-detection, preset profiles, remote host forwarding
   - Rationale: Web development requires port access; multiple sessions workaround is acceptable

3. **Idle Auto-Shutdown** (MEDIUM complexity, MEDIUM value)
   - Essential: Session-based timeout (stop if disconnected for N minutes)
   - Defer: Activity-based detection, smart idle monitoring
   - Rationale: Session-based is simple and catches 80% of cost waste

4. **Git Sync** (LOW complexity, MEDIUM value)
   - Essential: Detect git remote, offer to clone (HTTPS public repos only)
   - Defer: SSH authentication, auto-forwarding, credential management
   - Rationale: Nice-to-have for workflow but not critical; public repos cover many use cases

### Add After Validation (v1.2+)

- **Git SSH support** — SSH agent forwarding or deploy key generation
- **Port forwarding profiles** — One-command setup for MERN, Rails, Django stacks
- **Cost breakdown** — Separate bootstrap vs active work costs
- **Activity-based idle detection** — True idle monitoring with keyboard/command tracking

### Future Consideration (v2.0+)

- **Real-time cost tracking** — Live updates during session (low value, high complexity)
- **Automatic git credential management** — Secrets Manager integration (security complexity)
- **Remote host port forwarding** — RDS/DocumentDB access through devbox (niche use case)

---

## Feature Prioritization Matrix

| Feature | User Value | Implementation Cost | Priority |
|---------|------------|---------------------|----------|
| **Pricing Display** | HIGH | LOW | **P1** |
| **SSM Port Forwarding (basic)** | HIGH | MEDIUM | **P1** |
| **Idle Auto-Shutdown (session-based)** | MEDIUM | MEDIUM | **P1** |
| **Git Sync (HTTPS public)** | MEDIUM | LOW | **P1** |
| Git SSH Support | MEDIUM | HIGH | **P2** |
| Port Forwarding Profiles | MEDIUM | LOW | **P2** |
| Cost Breakdown | LOW | MEDIUM | **P2** |
| Activity-based Idle Detection | MEDIUM | HIGH | **P3** |
| Real-time Cost Tracking | LOW | HIGH | **P3** |
| Remote Host Port Forwarding | LOW | MEDIUM | **P3** |

**Priority key:**
- **P1**: Must have for v1.1 launch (4 features above)
- **P2**: Should have for v1.2 iteration
- **P3**: Nice to have for v2.0+ future

---

## Implementation Notes by Feature

### Idle Auto-Shutdown
- **Start simple:** Track last disconnect time, stop after N minutes
- **Configuration:** `IDLE_TIMEOUT_MINUTES` in config.env, default 30
- **User control:** Override with `--no-idle-stop` flag for long-running tasks
- **Edge case:** User reconnects just before timeout → reset timer

### Pricing Display
- **Data source:** Hardcoded rates array for common instance types
- **Storage:** Track start time in instance tag `devbox:started`
- **Calculation:** `(now - start_time) * hourly_rate`
- **Display:** Show on disconnect, include disclaimer about estimate
- **Maintenance:** Update pricing quarterly or on AWS changes

### Git Sync
- **Detection:** Run `git remote get-url origin` in current directory
- **Prompt:** Ask user for permission before cloning (don't assume)
- **Clone location:** `/home/ubuntu/<repo-name>` on instance
- **Branch:** Clone and checkout current branch from Mac
- **Error handling:** Gracefully skip if no remote, invalid URL, or clone fails

### SSM Port Forwarding
- **Default ports:** 3000, 8080 (web development standard)
- **Multiple sessions:** Launch one `aws ssm start-session` per port in background
- **PID tracking:** Store PIDs in array, kill on cleanup
- **Conflict detection:** Check if local port in use before forwarding
- **User feedback:** Show forwarding status, access URLs

---

## Competitor Feature Analysis

| Feature | GitHub Codespaces | AWS Cloud9 | DevPod | Our Approach |
|---------|-------------------|------------|--------|--------------|
| **Idle auto-shutdown** | 30 min default, configurable | 30 min default | Not built-in | Session-based, 30 min default |
| **Cost visibility** | Real-time in UI, breakdown by repo | No direct cost display | No cost tracking | On disconnect, hardcoded rates |
| **Git integration** | Automatic via GitHub token | Manual clone | Automatic detection | Detect + prompt, HTTPS only |
| **Port forwarding** | Auto-detect running ports, public URLs | Preview URLs | Manual SSH tunnels | Manual specify, localhost only |

**Our differentiation:**
- **Simpler than Codespaces:** No GitHub account required, works with any git host
- **Cheaper than Cloud9:** Stop when not in use, show actual cost
- **More integrated than DevPod:** Git detection and cost tracking built-in

---

## Sources

### Idle Auto-Shutdown
- [Auto-Terminate Idle Terminals on RHEL 9 Using tmux](https://medium.com/@sharmanji20/boost-productivity-auto-terminate-idle-terminals-on-rhel-9-using-tmux-4188b475d5bc)
- [Configure Idle Timeout and Auto-Stop Policies for Google Cloud Workstations](https://oneuptime.com/blog/post/2026-02-17-how-to-configure-idle-timeout-and-auto-stop-policies-to-reduce-google-cloud-workstation-costs/view)
- [Ephemeral Environments Cost Optimization](https://northflank.com/blog/cloud-cost-optimization)
- [Ephemeral Environments: Keeping PR Deployment Costs Down to $0.16/day](https://medium.com/@eelzinaty/ephemeral-environments-keeping-your-pr-deployment-costs-down-to-0-16-per-development-day-6f62f109e4b2)

### Pricing Display
- [AWS EC2 Pricing](https://aws.amazon.com/ec2/pricing/)
- [AWS Pricing Calculator Assumptions](https://aws.amazon.com/calculator/calculator-assumptions/)
- [AWS Pricing in 2026: EC2, S3, RDS Cost Breakdown](https://bminfotrade.com/blog/cloud-computing/aws-pricing-in-2026)

### Git Sync
- [Git Working with Remotes](https://git-scm.com/book/en/v2/Git-Basics-Working-with-Remotes)
- [How to Determine URL That Local Git Repo Was Cloned From](https://betterstack.com/community/questions/how-to-determine-url-that-local-git-repo-was-originally-cloned-from/)
- [Set Up SSH and Clone Repository Using SSH](https://phoenixnap.com/kb/git-clone-ssh)
- [Cloning a Repository - GitHub Docs](https://docs.github.com/en/repositories/creating-and-managing-repositories/cloning-a-repository)

### SSM Port Forwarding
- [New – Port Forwarding Using AWS System Manager Session Manager](https://aws.amazon.com/blogs/aws/new-port-forwarding-using-aws-system-manager-sessions-manager/)
- [Use Port Forwarding in AWS SSM Session Manager to Connect to Remote Hosts](https://aws.amazon.com/blogs/mt/use-port-forwarding-in-aws-systems-manager-session-manager-to-connect-to-remote-hosts/)
- [Port Forwarding Sessions Support Multiple Simultaneous Connections](https://aws.amazon.com/about-aws/whats-new/2020/10/port-forwarding-sessions-created-sessions-manager-support-multiple-simultaneous-connections/)
- [SSM Port Forwarding Step by Step Guide](https://github.com/peteragility/ssm-port-forward)
- [SSH Tunneling: The Complete Guide for 2026](https://devtoolbox.dedyn.io/blog/ssh-tunneling-complete-guide)
- [A Short History of Port Numbers in Web Development](https://blog.jim-nielsen.com/2023/short-history-of-port-numbers/)

---

*Feature research for: EC2 Devbox v1.1 Developer Workflow Enhancements*
*Researched: 2026-02-19*
