# Phase 7: Instance Management - Research

**Researched:** 2026-02-18
**Domain:** AWS EC2/SSM instance discovery, bash interactive menus, bootstrap completion detection
**Confidence:** HIGH

## Summary

Phase 7 adds instance discovery and management to `run-devbox.sh`. When a user runs `./run-devbox.sh` and existing devbox instances are found (by tag), the script should present a selection menu rather than immediately launching a new instance. From the menu, the user can connect to a running instance, resume a stopped one, terminate an instance, or launch fresh.

The phase has four distinct technical problems to solve: (1) querying AWS for existing instances filtered by the `created-by=devbox` tag, (2) presenting an interactive numbered menu using bash `select`, (3) detecting bootstrap completion via SSM Run Command checking the marker file `/var/lib/devbox/bootstrap-complete`, and (4) safely terminating instances with a confirmation guard. All four problems have clean, verified solutions using only tools already available in the codebase (aws cli, jq, bash builtins).

The existing codebase already has `resume_instance()`, `wait_for_ssm_agent()`, `setup_lifecycle_traps()`, and `start_ssm_session()` — Phase 7 wires these into a discovery-first main flow rather than building new connection logic.

**Primary recommendation:** Use `aws ec2 describe-instances` with `--filters "Name=tag:created-by,Values=devbox"` plus `--filters "Name=instance-state-name,Values=running,stopped"` to list manageable instances, present them via bash `select`, and route to existing functions based on the user's choice.

## Standard Stack

### Core

| Tool | Version | Purpose | Why Standard |
|------|---------|---------|--------------|
| `aws ec2 describe-instances` | CLI v2 | Query existing instances by tag | Already used in the codebase; `--filters` supports tag: prefix |
| `aws ec2 terminate-instances` | CLI v2 | Permanent instance removal | Only CLI option for irreversible delete |
| `aws ssm send-command` | CLI v2 | Check bootstrap completion on running instance | Runs arbitrary shell via `AWS-RunShellScript` document |
| `aws ssm wait command-executed` | CLI v2 | Block until command finishes | Built-in waiter; polls every 5s, exits 255 after 20 attempts |
| `aws ssm get-command-invocation` | CLI v2 | Retrieve command output/exit status | Required after `send-command` to read results |
| bash `select` | built-in | Interactive numbered menu | Native bash; no external dependencies; patterns well established |
| jq | already installed | Parse JSON arrays from AWS CLI | Already in bootstrap and used across project |

### Supporting

| Tool | Version | Purpose | When to Use |
|------|---------|---------|-------------|
| `--query` JMESPath | CLI v2 | Server-side field extraction | Prefer over jq for simple extractions; reduces data transfer |
| `--output text` | CLI v2 | Newline-delimited output suitable for bash arrays | Use with `--query` to build arrays without JSON parsing |
| `/dev/tty` | bash | Read user input when stdin may be consumed | Needed if `select` is used inside subshells or pipelines |

### Alternatives Considered

| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| bash `select` | `fzf` fuzzy finder | fzf is not pre-installed; adds dependency; overkill for 1-10 instances |
| `aws ssm send-command` for bootstrap check | polling marker via `aws ssm start-session` and a one-shot command | send-command is the right tool for non-interactive checks; start-session requires a TTY |
| `--output text` + bash arrays | jq for parsing | Either works; `--output text` with `--query` avoids a jq dependency for this specific use case; jq is fine when multi-field extraction is needed |

## Architecture Patterns

### Recommended Flow

```
main() detects existing instances?
├── YES: show_instance_menu()
│     ├── list_devbox_instances() -> returns array of instances
│     ├── No instances? -> fall through to normal launch
│     ├── bash select menu with: [n] Launch new | [1..N] instance options | Quit
│     └── on selection:
│           ├── "running" instance  -> wait_for_bootstrap_if_needed + connect
│           ├── "stopped" instance  -> resume_instance() (existing function)
│           ├── Terminate           -> confirm_terminate() + terminate_instance()
│           └── Launch new          -> normal launch flow
└── NO: normal launch flow (existing behavior)
```

### Pattern 1: List Instances by Tag

**What:** Query instances filtered to `created-by=devbox` tag, states `running` or `stopped`, and return structured data
**When to use:** At startup, before deciding whether to launch or present menu

```bash
# Source: AWS CLI docs - describe-instances with tag filter
list_devbox_instances() {
  aws ec2 describe-instances \
    --filters \
      "Name=tag:created-by,Values=devbox" \
      "Name=instance-state-name,Values=running,stopped" \
    --query "Reservations[*].Instances[*].[InstanceId,State.Name,Tags[?Key=='Name']|[0].Value,LaunchTime]" \
    --output text \
    --region "${AWS_REGION}"
}
```

This returns tab-delimited lines: `i-abc123  running  devbox  2026-02-18T10:00:00Z`

For display, extract name from tags using `Tags[?Key=='Name']|[0].Value`. If the Name tag is absent, the query returns `None` — handle with a default label.

**Key insight:** Filter by `instance-state-name=running,stopped` (not `terminated`) so the list only shows actionable instances.

### Pattern 2: bash `select` for Interactive Menu

**What:** Built-in bash construct that numbers options and reads user choice
**When to use:** When presenting a small list (1-20 items) to a user in a terminal

```bash
# Source: bash manual, linuxize.com/post/bash-select/
show_instance_menu() {
  local -a instance_ids
  local -a instance_labels

  # Build parallel arrays from list_devbox_instances output
  while IFS=$'\t' read -r iid state name launched_at; do
    local label="${name:-unnamed} (${iid}) [${state}] launched ${launched_at%T*}"
    instance_ids+=("$iid")
    instance_labels+=("$label")
  done < <(list_devbox_instances)

  # If no instances, return to launch flow
  if [[ ${#instance_ids[@]} -eq 0 ]]; then
    return 1
  fi

  echo "Found ${#instance_ids[@]} existing devbox instance(s):"
  echo

  local PS3="Select action: "
  local options=()
  for label in "${instance_labels[@]}"; do
    options+=("Connect: $label")
  done
  options+=("Launch new instance" "Quit")

  select choice in "${options[@]}"; do
    # ... route based on $REPLY index
    break
  done
}
```

**Key insight on PS3:** Must set `PS3` before the `select` statement. If not set, prompt is `#?`. Custom prompt improves UX significantly.

**Key insight on state routing:** Inside the `select` loop, use `$REPLY` (the number entered) to index into `instance_ids[]` and `instance_labels[]` arrays. Route differently based on the instance's state (running vs stopped).

### Pattern 3: Bootstrap Completion Detection

**What:** Use SSM Run Command to check if `/var/lib/devbox/bootstrap-complete` exists on a running instance before connecting
**When to use:** When connecting to a freshly-launched instance (not resumed — resumed instances already completed bootstrap)

```bash
# Source: AWS CLI docs - send-command, wait command-executed
wait_for_bootstrap() {
  local instance_id="$1"
  local marker="/var/lib/devbox/bootstrap-complete"
  local max_wait=600  # bootstrap can take several minutes
  local start_time
  start_time=$(date +%s)

  echo "Waiting for bootstrap to complete..."

  while true; do
    local elapsed=$(( $(date +%s) - start_time ))
    if [[ $elapsed -gt $max_wait ]]; then
      error_exit "Bootstrap did not complete after ${max_wait}s. Check /var/log/cloud-init-output.log"
    fi

    # Send a check command
    local command_id
    command_id=$(aws ssm send-command \
      --instance-ids "$instance_id" \
      --document-name "AWS-RunShellScript" \
      --parameters "commands=[\"test -f ${marker} && echo exists || echo missing\"]" \
      --query "Command.CommandId" \
      --output text \
      --region "${AWS_REGION}" 2>/dev/null || echo "")

    if [[ -z "$command_id" || "$command_id" == "None" ]]; then
      sleep 10
      continue
    fi

    # Wait for command to execute (built-in waiter, polls every 5s, max 100s)
    aws ssm wait command-executed \
      --command-id "$command_id" \
      --instance-id "$instance_id" \
      --region "${AWS_REGION}" 2>/dev/null || true

    # Get output
    local output
    output=$(aws ssm get-command-invocation \
      --command-id "$command_id" \
      --instance-id "$instance_id" \
      --query "StandardOutputContent" \
      --output text \
      --region "${AWS_REGION}" 2>/dev/null || echo "")

    if [[ "$output" == *"exists"* ]]; then
      success "Bootstrap complete"
      return 0
    fi

    echo "  Bootstrap in progress... (${elapsed}s)"
    sleep 15
  done
}
```

**Important nuance:** SSM Run Command requires SSM agent to be registered (Online). Call `wait_for_ssm_agent` before `wait_for_bootstrap`. The bootstrap check itself is separate from SSM agent readiness.

**Timeout guidance:** Fresh Ubuntu instance bootstrap (apt-get update + upgrade + tool installs + Claude Code) takes 3-8 minutes in practice. Set max_wait to 600s (10 min) to be safe, with 15-second polling intervals.

### Pattern 4: Instance Termination with Confirmation

**What:** Permanently delete an instance after requiring user confirmation
**When to use:** User selects "Terminate" from the menu

```bash
# Source: bash best practices, AWS CLI docs
terminate_instance() {
  local instance_id="$1"
  local instance_label="$2"

  echo
  warning "PERMANENT: Terminate will DELETE $instance_label ($instance_id)"
  warning "All data on the instance will be lost. This cannot be undone."
  echo

  local confirm=""
  read -rp "Type instance ID to confirm termination: " confirm

  if [[ "$confirm" != "$instance_id" ]]; then
    echo "Termination cancelled."
    return 0
  fi

  echo "Terminating instance $instance_id..."
  aws ec2 terminate-instances \
    --instance-ids "$instance_id" \
    --region "${AWS_REGION}" \
    >/dev/null 2>&1

  success "Instance $instance_id terminated"
}
```

**Confirmation approach decision:** Requiring the user to type the instance ID (not just "yes") is standard practice for irreversible AWS operations (matches AWS Console UX for termination protection). This prevents accidental termination when pressing Enter carelessly.

### Pattern 5: main() Routing Logic

The existing `main()` already handles `launch` and `resume <instance-id>` modes. Phase 7 adds auto-detection at startup:

```bash
main() {
  local mode="${1:-auto}"  # Change default from "launch" to "auto"
  local instance_id="${2:-}"

  # Handle explicit resume mode (unchanged)
  if [[ "$mode" == "resume" ]]; then
    ...existing resume logic...
    return 0
  fi

  # Prerequisite checks first
  validate_prerequisites

  # Auto-detect: check for existing instances
  if [[ "$mode" == "auto" || "$mode" == "launch" ]]; then
    local selected_instance=""
    local selected_state=""

    if show_instance_menu; then
      # User selected an existing instance (function sets globals)
      ...route to connect/resume/terminate...
      return 0
    fi
    # No instances or user chose "Launch new" -> fall through
  fi

  # Normal launch flow (unchanged)
  ...existing launch logic...
}
```

**Design decision:** Keep `./run-devbox.sh launch` as an explicit way to bypass menu and always launch fresh. This gives power users an escape hatch.

### Anti-Patterns to Avoid

- **Parsing tag values with awk/sed:** Use `--query` JMESPath with `Tags[?Key=='Name']|[0].Value` instead. JMESPath handles missing tags gracefully with `| [0]`.
- **Using `select` inside a subshell `$()`:** `select` reads from stdin; inside `$()` it has no TTY. Always use `select` in the main shell body.
- **Polling `send-command` without `wait command-executed`:** The SSM API is eventually consistent. `aws ssm wait command-executed` blocks correctly; polling with `list-command-invocations` manually is error-prone.
- **Skipping bootstrap wait on fresh launch:** The existing flow connects immediately after SSM agent is online. Bootstrap continues in background. If user runs `claude` before bootstrap finishes, it won't be installed yet. Phase 7 adds a wait.
- **Terminated instances showing in list:** Use `--filters "Name=instance-state-name,Values=running,stopped"` to exclude terminated and terminating states.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Waiting for SSM command result | Custom polling loop with sleep+retry | `aws ssm wait command-executed` | Built-in waiter with correct exit codes (0=success, 255=timeout); handles InProgress→Success transition |
| Interactive numbered menu | Manual echo+read+case loop | bash `select` | Built-in, handles invalid input loop automatically, PS3 is customizable |
| Instance ID validation | Regex check on user input | Compare user-typed string to actual ID | Simpler; prevents any off-by-one in regex; exact match is clear UX |

**Key insight:** The AWS CLI `wait` subcommand family (`aws ssm wait command-executed`, `aws ec2 wait instance-running`) already exists and is battle-tested. The codebase already uses `aws ec2 wait instance-running` in Phase 3 and `aws ssm wait` pattern in Phase 4. Phase 7 extends this pattern to SSM Run Command.

## Common Pitfalls

### Pitfall 1: SSM Agent Must Be Online Before send-command

**What goes wrong:** `send-command` fails silently or returns empty CommandId when SSM agent is not yet registered.
**Why it happens:** On fresh launch, there is a gap between the instance reaching `running` state and the SSM agent registering. `wait_for_ssm_agent()` already handles this, but bootstrap check must come AFTER it.
**How to avoid:** Call `wait_for_ssm_agent()` then `wait_for_bootstrap()` in sequence. Never call `wait_for_bootstrap()` without first confirming agent is Online.
**Warning signs:** `command_id` is empty or `None` from `send-command`. `get-command-invocation` returns `InvocationDoesNotExist`.

### Pitfall 2: select Loop Doesn't Exit Without break

**What goes wrong:** After user picks an option, `select` loops back and prompts again.
**Why it happens:** `select` is a loop; it repeats until `break` or EOF.
**How to avoid:** Always include `break` in every valid case branch. Include a `*) echo "Invalid choice";;` default that does NOT break (lets user try again).
**Warning signs:** Menu re-displays after user makes a selection.

### Pitfall 3: JMESPath Tag Query Returns "None" for Missing Tags

**What goes wrong:** `Tags[?Key=='Name']|[0].Value` returns the string `"None"` (literal) when no Name tag exists, causing confusing display labels.
**Why it happens:** `--output text` renders JSON null as the string "None".
**How to avoid:** After extracting the name field, check `if [[ "$name" == "None" || -z "$name" ]]; then name="(unnamed)"; fi`
**Warning signs:** Menu shows "(None)" as instance label.

### Pitfall 4: Terminated Instances Appearing in Menu

**What goes wrong:** Recently-terminated instances show up in the list for a short period because AWS retains terminated instance records for ~1 hour.
**Why it happens:** AWS keeps terminated records briefly; without a state filter they appear in `describe-instances`.
**How to avoid:** Always filter with `"Name=instance-state-name,Values=running,stopped"`. This explicitly excludes `terminated`, `terminating`, `pending` (pending would be a UX issue too), `shutting-down`.
**Warning signs:** Menu shows instances that no longer exist or can't be connected to.

### Pitfall 5: bootstrap wait_for_bootstrap Fires on Resumed Instances

**What goes wrong:** When a user resumes a stopped instance, `wait_for_bootstrap` polls indefinitely or times out — but the marker file already exists from first boot.
**Why it happens:** If the logic unconditionally calls `wait_for_bootstrap`, it adds unnecessary delay even when bootstrap already completed on first boot.
**How to avoid:** Only call `wait_for_bootstrap` for fresh launches (not resume or connect-to-running). The marker check itself is instant if the file exists, so an alternative is to always check but return immediately if marker already present.
**Warning signs:** Resume takes 2+ minutes waiting unnecessarily.

### Pitfall 6: AWS_REGION Not Set When Calling aws CLI in New Functions

**What goes wrong:** New functions that call `aws ec2 describe-instances` without `--region "${AWS_REGION}"` fail or use wrong region.
**Why it happens:** The codebase doesn't always pass `--region` explicitly; it relies on AWS CLI default config. But `list_devbox_instances` is called before `load_config` in some flows.
**How to avoid:** Call `validate_prerequisites` (which calls `load_config`) before any instance management calls. Or add `--region "${AWS_REGION:-}"` with a fallback.
**Warning signs:** Instances not found even though they exist in another region.

## Code Examples

Verified patterns from official sources:

### List Instances by Tag (Confirmed Pattern)

```bash
# Source: AWS CLI docs - describe-instances tag filtering
# Returns tab-delimited: InstanceId  State  Name  LaunchTime
aws ec2 describe-instances \
  --filters \
    "Name=tag:created-by,Values=devbox" \
    "Name=instance-state-name,Values=running,stopped" \
  --query "Reservations[*].Instances[*].[InstanceId,State.Name,Tags[?Key=='Name']|[0].Value,LaunchTime]" \
  --output text \
  --region "${AWS_REGION}"
```

### bash select with Array Options

```bash
# Source: bash manual, confirmed by linuxize.com/post/bash-select/
PS3="Choose an option: "
options=("Option A" "Option B" "Quit")
select choice in "${options[@]}"; do
  case "$choice" in
    "Option A") echo "A selected"; break ;;
    "Option B") echo "B selected"; break ;;
    "Quit") echo "Bye"; exit 0 ;;
    *) echo "Invalid: enter 1-${#options[@]}" ;;
  esac
done
```

### SSM Run Command with Built-in Waiter

```bash
# Source: AWS CLI docs - send-command, wait command-executed, get-command-invocation
command_id=$(aws ssm send-command \
  --instance-ids "$instance_id" \
  --document-name "AWS-RunShellScript" \
  --parameters 'commands=["test -f /var/lib/devbox/bootstrap-complete && echo exists || echo missing"]' \
  --query "Command.CommandId" \
  --output text \
  --region "${AWS_REGION}")

aws ssm wait command-executed \
  --command-id "$command_id" \
  --instance-id "$instance_id" \
  --region "${AWS_REGION}"

output=$(aws ssm get-command-invocation \
  --command-id "$command_id" \
  --instance-id "$instance_id" \
  --query "StandardOutputContent" \
  --output text \
  --region "${AWS_REGION}")

[[ "$output" == *"exists"* ]] && echo "Bootstrap complete" || echo "Bootstrap not done"
```

### Terminate with Typed Confirmation

```bash
# Standard pattern for destructive AWS CLI operations
warning "This will PERMANENTLY DELETE instance $instance_id"
read -rp "Type instance ID to confirm: " confirm
if [[ "$confirm" == "$instance_id" ]]; then
  aws ec2 terminate-instances --instance-ids "$instance_id" --region "${AWS_REGION}" >/dev/null
  success "Instance terminated"
else
  echo "Cancelled."
fi
```

### Check for TTY (for select compatibility)

```bash
# Source: bash manual, linuxjournal.com
if [[ ! -t 0 ]]; then
  error_exit "Interactive menu requires a terminal. Run without piped input."
fi
```

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| Hardcoded `./run-devbox.sh resume <id>` for reconnect | Auto-detect existing instances and present menu | Phase 7 | Users no longer need to remember instance IDs |
| No bootstrap synchronization | wait_for_bootstrap via SSM Run Command | Phase 7 | Prevents connecting before claude is installed |
| Only 2 modes (launch/resume) | 4 actions (connect/resume/terminate/launch-new) | Phase 7 | Full instance lifecycle management |

## Open Questions

1. **Should `list_devbox_instances` filter by INSTANCE_NAME config value?**
   - What we know: Current config has `INSTANCE_NAME=devbox` as a tag value; `created-by=devbox` is a more stable filter
   - What's unclear: Users may have instances from multiple projects with the same `created-by` tag
   - Recommendation: Filter by `created-by=devbox` only (not name) — all devbox instances should be manageable regardless of name. Add `Name` tag as display label only.

2. **Bootstrap wait timeout: how long does it actually take?**
   - What we know: `apt-get upgrade` can take 2-5 minutes; Claude Code curl install adds ~1 min
   - What's unclear: Network speed, package update sizes vary by region/time
   - Recommendation: Use 600s (10 min) timeout with 15s polling; display elapsed time so user sees progress

3. **What if send-command fails because SSM agent becomes temporarily unavailable?**
   - What we know: `send-command` can return an error if agent is briefly offline during bootstrap
   - What's unclear: Frequency of this in practice
   - Recommendation: Wrap `send-command` call in a retry loop (3 attempts) with `|| true` fallback to polling sleep; existing `wait_for_ssm_agent` pattern is the model

4. **Should the menu auto-refresh if a user waits a long time on the selection prompt?**
   - What we know: `select` blocks indefinitely waiting for input
   - What's unclear: Whether stale state (instance stopped between menu display and selection) causes confusing errors
   - Recommendation: Don't auto-refresh; the existing state-handling in `resume_instance()` already handles unexpected states gracefully (it checks state again before acting)

## Sources

### Primary (HIGH confidence)

- [AWS CLI describe-instances reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-instances.html) - tag filter syntax, JMESPath query format
- [AWS CLI send-command reference](https://docs.aws.amazon.com/cli/latest/reference/ssm/send-command.html) - AWS-RunShellScript document, CommandId
- [AWS CLI wait command-executed reference](https://docs.aws.amazon.com/cli/latest/reference/ssm/wait/command-executed.html) - built-in waiter behavior (5s poll, 255 on timeout)
- [AWS CLI get-command-invocation reference](https://docs.aws.amazon.com/cli/latest/reference/ssm/get-command-invocation.html) - StandardOutputContent field
- [AWS CLI terminate-instances reference](https://awscli.amazonaws.com/v2/documentation/api/latest/reference/ec2/terminate-instances.html) - terminate vs stop distinction
- [AWS EC2 instance lifecycle docs](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-instance-lifecycle.html) - state transitions
- bash manual `select` construct - built-in interactive menu

### Secondary (MEDIUM confidence)

- [linuxize.com bash select guide](https://linuxize.com/post/bash-select/) - PS3 variable, select loop patterns with arrays (verified against bash manual)
- [AWS CLI filtering guide](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Using_Filtering.html) - tag: prefix syntax for filters (verified against official docs)

### Tertiary (LOW confidence)

- Community patterns for bootstrap timing (3-8 minutes) — from general AWS experience; actual timing varies by region and network

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH — all tools are in AWS CLI v2 official docs; bash select is documented in bash manual
- Architecture: HIGH — all patterns verified against official AWS CLI reference documentation
- Pitfalls: HIGH for AWS behavior (documented); MEDIUM for timing estimates (empirical)

**Research date:** 2026-02-18
**Valid until:** 2026-08-18 (AWS CLI v2 API is stable; bash select is a POSIX-adjacent builtin)
