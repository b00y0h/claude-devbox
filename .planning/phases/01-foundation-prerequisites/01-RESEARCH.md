# Phase 1: Foundation & Prerequisites - Research

**Researched:** 2026-02-13
**Domain:** Bash prerequisite checking, AWS CLI credential validation, Homebrew package management
**Confidence:** HIGH

## Summary

Phase 1 validates the Mac environment has all required tools to interact with AWS and provision EC2 instances. The core requirements are: (1) AWS credentials are configured and valid, (2) session-manager-plugin is installed in PATH, and (3) config.env exists with required values.

This phase uses standard Bash patterns for prerequisite checking with fail-fast error handling. AWS credential validation leverages `aws sts get-caller-identity` which requires no IAM permissions and reliably confirms credentials work. Homebrew is the standard package manager for macOS and provides the session-manager-plugin cask. Config file handling follows the `set -a; source; set +a` pattern for reliability.

**Primary recommendation:** Use `command -v` for tool existence checks, fail fast at first error with actionable messages, auto-install session-manager-plugin via Homebrew with user confirmation, and copy config.env.example with interactive prompts for required values.

<user_constraints>
## User Constraints (from CONTEXT.md)

### Locked Decisions

**Status output style:**
- Minimal checkmarks: `✓ AWS credentials` one per line
- Use colors: green for success (✓), red for failure (✗), yellow for warnings
- Each check gets its own line when successful
- Errors go to stderr, success messages to stdout

**Error handling approach:**
- Fail fast: stop at first failure, don't continue checking remaining prerequisites
- Error format: problem + fix command (e.g., "✗ AWS credentials not found. Run: aws configure")
- Red ✗ prefix for all error messages
- Errors write to stderr following Unix convention

**Auto-install behavior:**
- Auto-install SSM plugin with notice: "Installing SSM plugin via Homebrew..."
- If Homebrew not installed: offer to install Homebrew first, then SSM plugin
- If install fails: exit with clear error and manual install command
- Trust the installer: don't verify tool version after successful brew install

**Config file handling:**
- If config.env missing: copy from config.env.example, then prompt for required values
- Only AWS_REGION is required (prompt for it); everything else has sensible defaults
- No format validation: just load values, let AWS fail later if invalid
- If config.env exists but missing required values: prompt interactively for missing values

### Claude's Discretion

- Whether to show total timing at end (decided: optional based on usefulness)
- Exact wording of prompts and messages
- Whether to detect terminal capabilities for color support

### Deferred Ideas (OUT OF SCOPE)

None — discussion stayed within phase scope.

</user_constraints>

## Standard Stack

### Core Tools

| Tool | Version | Purpose | Why Standard |
|------|---------|---------|--------------|
| Bash | 4.0+ (5.x via Homebrew) | Scripting runtime | Universal on macOS/Linux, POSIX-compliant, de facto standard for infrastructure automation |
| AWS CLI | v2 (latest) | AWS API interaction | v2 is current version, v1 in maintenance mode; includes embedded Python |
| session-manager-plugin | 1.2.764.0+ | SSM session handling | Required by AWS CLI for `ssm start-session`, official AWS plugin |
| Homebrew | Latest | Package management | Standard macOS package manager, handles both Intel and Apple Silicon |

### Supporting Tools

| Tool | Version | Purpose | When to Use |
|------|---------|---------|-------------|
| `command -v` | Built-in | Check command exists | POSIX-compliant, works for executables/functions/aliases |
| `read -p` | Built-in Bash | Interactive prompts | Gathering user input for config values |
| ANSI color codes | Standard | Terminal output styling | Green ✓, red ✗, yellow warnings as user specified |
| `set -a; source; set +a` | Built-in Bash | Config file loading | Exports all variables from file, most reliable pattern |

### Installation Commands

```bash
# Homebrew (if needed)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Session Manager Plugin
brew install --cask session-manager-plugin

# Verify installations
aws --version                      # Should show v2.x
session-manager-plugin --version   # Should show 1.2.x
```

### Alternatives Considered

| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| `command -v` | `which` | `which` has inconsistent exit codes across systems, not as portable |
| `command -v` | `type -P` | Not POSIX-compliant, bash-specific, unnecessary |
| Homebrew | Manual curl + installer | Homebrew handles Intel/ARM differences, updates, dependencies |
| `set -a; source` | `export $(cat .env)` | Export + cat breaks with spaces/quotes, security risk |
| Fail fast | Continue all checks | User requested fail-fast explicitly |

## Architecture Patterns

### Recommended Script Structure

```
run-devbox.sh                 # Main entry point
├── validate_prerequisites()  # Phase 1 validation
│   ├── check_aws_cli()
│   ├── validate_aws_credentials()
│   ├── check_ssm_plugin()
│   └── load_config()
├── setup_resources()         # Phase 2+
└── connect_session()         # Phase 4+
```

### Pattern 1: Prerequisite Checking with Fail-Fast

**What:** Check each prerequisite in order, exit immediately on first failure with actionable error message.

**When to use:** Any script that depends on external tools, credentials, or configuration.

**Example:**
```bash
#!/usr/bin/env bash
set -Eeuo pipefail

# Color codes (user requirement)
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Fail-fast error handler
error_exit() {
    echo -e "${RED}✗ $1${NC}" >&2
    exit 1
}

# Success message
success() {
    echo -e "${GREEN}✓ $1${NC}"
}

# Check AWS CLI exists
if ! command -v aws >/dev/null 2>&1; then
    error_exit "AWS CLI not found. Install: brew install awscli"
fi
success "AWS CLI installed"

# Validate credentials (no IAM permissions required)
if ! aws sts get-caller-identity >/dev/null 2>&1; then
    error_exit "AWS credentials not found. Run: aws configure"
fi
success "AWS credentials valid"
```

**Source:** Based on [Bash Check If Command Exists](https://bashcommands.com/bash-check-if-command-exists) and [Checking Requirements in Bash](https://christianwood.net/posts/checking-requirements-bash/)

### Pattern 2: Auto-Install with Homebrew Check

**What:** Check if Homebrew is installed, offer to install it first if needed, then auto-install the package.

**When to use:** macOS scripts that need to install packages automatically with user consent.

**Example:**
```bash
#!/usr/bin/env bash
set -Eeuo pipefail

install_ssm_plugin() {
    # Check if Homebrew is installed
    if ! command -v brew >/dev/null 2>&1; then
        echo -e "${YELLOW}Homebrew not found. Install Homebrew first? (y/n)${NC}"
        read -r response
        if [[ "$response" =~ ^[Yy]$ ]]; then
            echo "Installing Homebrew..."
            /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        else
            error_exit "Cannot install session-manager-plugin without Homebrew. Visit: https://brew.sh"
        fi
    fi

    # Auto-install SSM plugin
    echo "Installing session-manager-plugin via Homebrew..."
    if ! brew install --cask session-manager-plugin; then
        error_exit "Failed to install session-manager-plugin. Manual install: https://docs.aws.amazon.com/systems-manager/latest/userguide/install-plugin-macos-overview.html"
    fi

    # Trust the installer - don't verify version (user requirement)
    success "session-manager-plugin installed"
}

# Check if plugin exists
if ! command -v session-manager-plugin >/dev/null 2>&1; then
    install_ssm_plugin
else
    success "session-manager-plugin installed"
fi
```

**Source:** Based on [Check if Homebrew is Installed](https://gist.github.com/aamnah/a62d30340de4f7ae98ea57b219d98d14) and [Install Homebrew on macOS](https://mac.install.guide/homebrew/3)

### Pattern 3: Config File Loading with Validation

**What:** Load config.env using `set -a` pattern, validate required variables, prompt interactively for missing values.

**When to use:** Scripts that need configuration from files with required and optional values.

**Example:**
```bash
#!/usr/bin/env bash
set -Eeuo pipefail

CONFIG_FILE="./config.env"
CONFIG_EXAMPLE="./config.env.example"

load_config() {
    # If config.env missing, copy from example
    if [[ ! -f "$CONFIG_FILE" ]]; then
        if [[ ! -f "$CONFIG_EXAMPLE" ]]; then
            error_exit "config.env.example not found. Cannot create config.env"
        fi
        echo "Creating config.env from config.env.example..."
        cp "$CONFIG_EXAMPLE" "$CONFIG_FILE"
    fi

    # Load with export (most reliable pattern)
    set -a
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
    set +a

    # Validate required variable: AWS_REGION
    if [[ -z "${AWS_REGION:-}" ]]; then
        echo -e "${YELLOW}AWS_REGION not set in config.env${NC}"
        read -rp "Enter AWS region (e.g., us-west-2): " AWS_REGION
        # Append to config file for persistence
        echo "AWS_REGION=${AWS_REGION}" >> "$CONFIG_FILE"
    fi

    # No format validation per user requirement - let AWS fail later if invalid
    success "Configuration loaded"
}

load_config
```

**Source:** Based on [Load environment variables from dotenv](https://gist.github.com/mihow/9c7f559807069a03e302605691f85572) and [Environment Variable Management Best Practices](https://www.envsentinel.dev/blog/environment-variable-management-tips-best-practices)

### Pattern 4: Terminal Color Output

**What:** Use ANSI escape codes for colored output (green ✓, red ✗, yellow warnings) as specified by user.

**When to use:** CLI tools that need visual feedback for success/failure/warnings.

**Example:**
```bash
#!/usr/bin/env bash
set -Eeuo pipefail

# ANSI color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Success: stdout with green checkmark
success() {
    echo -e "${GREEN}✓${NC} $1"
}

# Error: stderr with red X
error() {
    echo -e "${RED}✗${NC} $1" >&2
}

# Warning: stdout with yellow text
warning() {
    echo -e "${YELLOW}⚠${NC} $1"
}

# Usage examples
success "AWS credentials valid"
error "session-manager-plugin not found"
warning "Homebrew not installed"
```

**Source:** Based on [Bash ANSI Color Codes](https://bashcommands.com/bash-ansi-color-codes) and [Colors in Bash Scripts](https://techstop.github.io/bash-script-colors/)

### Anti-Patterns to Avoid

- **Using `which` for command existence checks:** Not POSIX-compliant, inconsistent exit codes. Use `command -v` instead.
- **`export $(cat .env)` for config loading:** Breaks with spaces in values, security risk. Use `set -a; source; set +a`.
- **Continuing after first failure:** User specified fail-fast explicitly. Stop at first error.
- **Verbose error messages without fix commands:** User wants actionable errors with commands to fix (e.g., "Run: aws configure").
- **Sourcing untrusted config files without validation:** While user said "no format validation", still need to check file exists and required variables are present.
- **Using `set -e` without `-E -u -o pipefail`:** Incomplete error handling leads to silent failures.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Command existence checking | Custom PATH searching | `command -v` built-in | Handles executables, functions, aliases; POSIX-compliant |
| Config file parsing | Custom parser with regex | `set -a; source; set +a` | Built-in, handles all Bash syntax correctly |
| Package installation | Manual curl + tar | Homebrew | Handles architecture differences (Intel/ARM), dependencies, updates |
| AWS credential validation | Parse ~/.aws/credentials | `aws sts get-caller-identity` | Works with all credential sources (env vars, profiles, IAM roles), no permissions required |
| Terminal capability detection | Parse `$TERM` | Just use ANSI codes | Modern terminals support ANSI; graceful degradation acceptable |

**Key insight:** macOS and Linux ship with powerful built-ins for common operations. Third-party tools (like custom parsers) add complexity and bugs. Homebrew is the standard for macOS package management; don't compete with it.

## Common Pitfalls

### Pitfall 1: Session Manager Plugin Not in PATH

**What goes wrong:** Plugin installed but `aws ssm start-session` fails with "SessionManagerPlugin is not found".

**Why it happens:**
- Homebrew installs to different paths on Intel (`/usr/local/bin`) vs Apple Silicon (`/opt/homebrew/bin`)
- Scripts inherit PATH from parent shell, which may not include Homebrew paths
- User installed plugin manually to non-standard location

**How to avoid:**
- Use `command -v session-manager-plugin` to check existence, which searches PATH
- Don't assume specific installation paths
- Trust Homebrew's symlink handling (creates symlinks in standard locations)

**Warning signs:**
- `command -v session-manager-plugin` returns empty
- Error message: "SessionManagerPlugin is not found"
- Plugin works in terminal but not from script

**Source:** [Session Manager Plugin Installation Issues](https://github.com/aws/session-manager-plugin/issues/26)

### Pitfall 2: AWS Credentials Configured but Expired

**What goes wrong:** `~/.aws/credentials` exists but contains expired temporary credentials, causing `aws sts get-caller-identity` to fail.

**Why it happens:**
- Temporary credentials from `aws sts assume-role` expire (typically 1 hour)
- User switched AWS_PROFILE but didn't notice credentials expired
- Credential providers (SSO, federated) need re-authentication

**How to avoid:**
- Always run `aws sts get-caller-identity` before provisioning (already planned)
- Fail fast with clear message about re-authentication
- Don't cache credential validation - check every run

**Warning signs:**
- Error: "ExpiredToken", "The security token included in the request is expired"
- `aws sts get-caller-identity` fails with 403

**Source:** [AWS STS Troubleshooting](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-troubleshooting.html)

### Pitfall 3: Config File Sourcing Executes Arbitrary Code

**What goes wrong:** Malicious or accidental code in config.env executes when sourced, causing unintended side effects or security issues.

**Why it happens:**
- `source` executes all bash code in the file, not just variable assignments
- User might add `echo`, command substitutions `$(...)`, or other commands
- Attacker could inject commands if file permissions are wrong

**How to avoid:**
- Document that config.env is executed as Bash code (set expectations)
- Use `chmod 600 config.env` recommendation in README
- User explicitly wants "no format validation", so accept this tradeoff
- Only source files we control (config.env.example, then user's config.env)

**Warning signs:**
- Unexpected output during config loading
- Commands running that weren't in the main script
- File permissions are world-writable (666 or 777)

**Source:** [Bash Config File Security](https://www.linuxbash.sh/post/managing-environment-variables-securely) and project PITFALLS.md

### Pitfall 4: Homebrew Install Prompt Never Returns

**What goes wrong:** Homebrew installation script prompts for password or user interaction, script hangs if running non-interactively.

**Why it happens:**
- Homebrew install requires sudo password
- Interactive prompts fail in non-interactive shells (cron, CI/CD)
- User cancels installation but script doesn't handle it

**How to avoid:**
- User requirement: "offer to install Homebrew first" - implies interactive prompt is OK
- Handle user declining installation gracefully (exit with error)
- Document that script requires interactive terminal for first run

**Warning signs:**
- Script hangs with no output
- "sudo: no tty present and no askpass program specified"
- Homebrew install never completes

**Source:** [Homebrew Installation Docs](https://docs.brew.sh/Installation)

### Pitfall 5: Silent Failures with `set -e` and `local`

**What goes wrong:** Command failures inside `local var=$(command)` don't trigger `set -e` exit, causing silent failures.

**Why it happens:**
- `local` is a command that returns 0 (success)
- Exit status of `$(command)` is masked by `local`'s exit status
- Script continues after command failure

**How to avoid:**
```bash
# BAD: Masks failure
local ami_id=$(aws ssm get-parameter ...)

# GOOD: Separate declaration and assignment
local ami_id
ami_id=$(aws ssm get-parameter ...)
```

**Warning signs:**
- Variables contain empty/unexpected values
- Script continues after command should have failed
- `set -e` not triggering exit

**Source:** [Bash Error Handling Patterns](https://www.howtogeek.com/bash-error-handling-patterns-i-use-in-every-script/) and project STACK.md

## Code Examples

Verified patterns from official sources and research:

### AWS Credential Validation

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

# Validate AWS credentials - requires no IAM permissions
# Returns 0 if valid, non-zero if invalid
if ! aws sts get-caller-identity >/dev/null 2>&1; then
    error_exit "AWS credentials not configured. Run: aws configure"
fi

# Optional: Show which identity we're using
IDENTITY=$(aws sts get-caller-identity --query 'Arn' --output text)
success "AWS credentials valid (${IDENTITY})"
```

**Source:** [AWS CLI Validate Credentials](https://bobbyhadz.com/blog/aws-cli-validate-credentials) and [get-caller-identity Reference](https://docs.aws.amazon.com/cli/latest/reference/sts/get-caller-identity.html)

### Check Command Exists (POSIX-Compliant)

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

# POSIX-compliant command existence check
# Works for executables, functions, and aliases
check_command() {
    local cmd="$1"
    local install_hint="$2"

    if ! command -v "$cmd" >/dev/null 2>&1; then
        error_exit "${cmd} not found. ${install_hint}"
    fi
    success "${cmd} installed"
}

check_command "aws" "Install: brew install awscli"
check_command "session-manager-plugin" "Install: brew install --cask session-manager-plugin"
```

**Source:** [Bash Check If Command Exists](https://bashcommands.com/bash-check-if-command-exists) and [Reliably Detecting Command Existence](https://emmer.dev/blog/reliably-detecting-command-existence-in-bash/)

### Interactive Config Value Prompt

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

# Prompt for required config value if missing
# Saves to config file for persistence
prompt_if_missing() {
    local var_name="$1"
    local prompt_text="$2"
    local config_file="$3"

    # Check if variable is already set
    local current_value="${!var_name:-}"

    if [[ -z "$current_value" ]]; then
        echo -e "${YELLOW}${var_name} not set${NC}"
        read -rp "${prompt_text}: " current_value

        # Append to config file
        echo "${var_name}=${current_value}" >> "$config_file"

        # Export to current environment
        export "${var_name}=${current_value}"
    fi
}

# Example usage
prompt_if_missing "AWS_REGION" "Enter AWS region (e.g., us-west-2)" "./config.env"
```

**Source:** [Bash Interactive Prompts](https://medium.com/@fahimhossain_16989/bash-scripts-with-user-prompt-and-input-validation-d6db5546f85b)

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| `which` for existence checks | `command -v` | Long-established | `command -v` is POSIX-compliant, handles more cases |
| AWS CLI v1 | AWS CLI v2 | 2020 (v1 maintenance mode 2024) | v2 has embedded Python, better features |
| `export $(cat .env)` | `set -a; source; set +a` | Best practice for years | More reliable, handles spaces/quotes |
| Manual plugin install | Homebrew cask | Plugin added to Homebrew 2020s | Easier install, handles architecture |
| Session Manager Plugin deprecated Sept 2026 | TBD | Future | Homebrew cask has disable date 2026-09-01 noted |

**Deprecated/outdated:**
- **AWS CLI v1**: In maintenance mode, use v2 ([CLI v1 Maintenance Mode](https://aws.amazon.com/blogs/developer/cli-v1-maintenance-mode-announcement/))
- **`which` command**: Not POSIX-compliant, inconsistent behavior ([BashFAQ/081](https://mywiki.wooledge.org/BashFAQ/081))
- **Homebrew session-manager-plugin cask**: Has disable date of 2026-09-01 ([Homebrew Formulae](https://formulae.brew.sh/cask/session-manager-plugin)) - likely transitioning to different distribution method

## Open Questions

1. **Homebrew cask deprecation in September 2026**
   - What we know: Formulae page shows "disable date: 2026-09-01"
   - What's unclear: Will AWS provide new distribution method? Should we add fallback to manual install?
   - Recommendation: Document manual install as fallback in error messages; monitor AWS announcements for replacement distribution method

2. **Terminal color support detection**
   - What we know: Modern terminals support ANSI codes, user gave discretion on detection
   - What's unclear: Should we detect and disable colors for non-interactive shells?
   - Recommendation: Always use colors for now (simpler), add detection later if users report issues

3. **Config file validation depth**
   - What we know: User wants "no format validation", just load values
   - What's unclear: Should we validate AWS_REGION format (us-west-2) or let AWS fail?
   - Recommendation: No validation per user requirement, trust AWS CLI to fail with helpful errors

## Sources

### Primary (HIGH confidence)

- [AWS CLI get-caller-identity Reference](https://docs.aws.amazon.com/cli/latest/reference/sts/get-caller-identity.html) - AWS credential validation command
- [Install Session Manager Plugin - macOS](https://docs.aws.amazon.com/systems-manager/latest/userguide/install-plugin-macos-overview.html) - Official installation methods
- [Homebrew session-manager-plugin](https://formulae.brew.sh/cask/session-manager-plugin) - Current version and requirements
- [Bash Check If Command Exists](https://bashcommands.com/bash-check-if-command-exists) - `command -v` best practice
- [Load environment variables from dotenv](https://gist.github.com/mihow/9c7f559807069a03e302605691f85572) - `set -a; source` pattern

### Secondary (MEDIUM confidence)

- [Checking Requirements in Bash](https://christianwood.net/posts/checking-requirements-bash/) - Prerequisite checking patterns (verified with other sources)
- [Bash ANSI Color Codes](https://bashcommands.com/bash-ansi-color-codes) - Terminal color output (standard ANSI codes)
- [Homebrew Installation Guide](https://mac.install.guide/homebrew/3) - 2026 installation steps (verified with official docs)
- [Environment Variable Management Best Practices](https://www.envsentinel.dev/blog/environment-variable-management-tips-best-practices) - Config security (verified patterns with multiple sources)

### Tertiary (LOW confidence)

- None - all findings verified with official sources or multiple credible sources

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH - Official AWS/Homebrew docs, well-established patterns
- Architecture: HIGH - Patterns verified from multiple sources and project context
- Pitfalls: HIGH - From project PITFALLS.md research and official troubleshooting docs

**Research date:** 2026-02-13
**Valid until:** 2026-03-15 (30 days) - stable domain, but note Homebrew cask deprecation in Sept 2026
