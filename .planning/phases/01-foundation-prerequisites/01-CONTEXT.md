# Phase 1: Foundation & Prerequisites - Context

**Gathered:** 2026-02-13
**Status:** Ready for planning

<domain>
## Phase Boundary

Validate the Mac environment can interact with AWS and has all required tools. This includes:
- AWS credential validation via `aws sts get-caller-identity`
- Check and auto-install session-manager-plugin
- Load and validate configuration from config.env

This phase does NOT provision any AWS resources — that begins in Phase 2.

</domain>

<decisions>
## Implementation Decisions

### Status output style
- Minimal checkmarks: `✓ AWS credentials` one per line
- Use colors: green for success (✓), red for failure (✗), yellow for warnings
- Each check gets its own line when successful
- Errors go to stderr, success messages to stdout

### Error handling approach
- Fail fast: stop at first failure, don't continue checking remaining prerequisites
- Error format: problem + fix command (e.g., "✗ AWS credentials not found. Run: aws configure")
- Red ✗ prefix for all error messages
- Errors write to stderr following Unix convention

### Auto-install behavior
- Auto-install SSM plugin with notice: "Installing SSM plugin via Homebrew..."
- If Homebrew not installed: offer to install Homebrew first, then SSM plugin
- If install fails: exit with clear error and manual install command
- Trust the installer: don't verify tool version after successful brew install

### Config file handling
- If config.env missing: copy from config.env.example, then prompt for required values
- Only AWS_REGION is required (prompt for it); everything else has sensible defaults
- No format validation: just load values, let AWS fail later if invalid
- If config.env exists but missing required values: prompt interactively for missing values

### Claude's Discretion
- Whether to show total timing at end (decided: optional based on usefulness)
- Exact wording of prompts and messages
- Whether to detect terminal capabilities for color support

</decisions>

<specifics>
## Specific Ideas

No specific requirements — open to standard approaches. User wants clean, minimal output with actionable error messages.

</specifics>

<deferred>
## Deferred Ideas

None — discussion stayed within phase scope.

</deferred>

---

*Phase: 01-foundation-prerequisites*
*Context gathered: 2026-02-13*
