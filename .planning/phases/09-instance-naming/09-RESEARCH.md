# Phase 9: Instance Naming - Research

**Researched:** 2026-02-19
**Domain:** AWS EC2 tagging / bash string manipulation for instance Name tag construction
**Confidence:** HIGH

## Summary

Phase 9 is a targeted enhancement to `launch_instance()` in `run-devbox.sh`. The current code sets a flat `Name` tag using `${INSTANCE_NAME:-devbox}`, with a separate `Owner` tag carrying `${OWNER:-$USER}`. The goal is to make the `Name` tag itself encode both the owner identity and the project folder so that instances are distinguishable in the AWS console without looking at secondary tags.

The change is entirely in `run-devbox.sh`: compute a composite name string from two sources (username and project folder), then substitute it for the current `instance_name` local variable in `launch_instance()`. No new AWS API calls are needed. No new configuration variables are required — the inputs are already available (`$USER`/`$OWNER` for identity, `$SCRIPT_DIR` for project folder via `basename`).

AWS EC2 tag values allow up to 256 UTF-8 characters. The recommended safe character set for cross-tool compatibility is alphanumeric plus `- _ . : + = / @`. Spaces are technically allowed but cause friction with CLI filters and cost-explorer queries; hyphens are the conventional separator. The existing `show_instance_menu` function reads the Name tag and displays it, so a longer name works without further changes.

**Primary recommendation:** Construct `instance_name` as `devbox-${owner}-${project_folder}` (all lowercased, spaces/special-chars sanitized to hyphens) directly inside `launch_instance()`. The volume Name tag becomes `devbox-${owner}-${project_folder}-root`. No new config variables needed; the `INSTANCE_NAME` override in `config.env` remains the escape hatch for users who want a fully custom name.

---

## Standard Stack

This phase uses no external libraries. The entire implementation is bash + AWS CLI (already present).

### Core
| Tool | Version | Purpose | Why Standard |
|------|---------|---------|--------------|
| AWS CLI | v2 (already installed) | Set EC2 tag-specifications at launch | Already used throughout `run-devbox.sh`; no additional install |
| bash | 3.2+ (macOS compat) | String manipulation (lowercase, tr sanitize) | Already the script runtime |

### No Additional Packages Required

Installation: none.

---

## Architecture Patterns

### Pattern 1: Composite Name Construction in `launch_instance()`

**What:** Derive a composite instance name from owner + project folder at launch time, not at config time.

**When to use:** Always — unless user has explicitly set `INSTANCE_NAME` in `config.env` (that remains the override).

**Derivation logic:**

```bash
# Source: research of existing run-devbox.sh patterns + AWS tag constraints

build_instance_name() {
  local owner="${OWNER:-$USER}"
  # Derive project folder from SCRIPT_DIR (where run-devbox.sh lives)
  local project_folder
  project_folder="$(basename "${SCRIPT_DIR}")"

  # Sanitize: lowercase, replace non-alphanumeric (except hyphen) with hyphen
  owner="$(echo "${owner}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//')"
  project_folder="$(echo "${project_folder}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//')"

  echo "devbox-${owner}-${project_folder}"
}
```

**Integration point:** Replace the `local instance_name="${INSTANCE_NAME:-devbox}"` line inside `launch_instance()` with:

```bash
# Source: research of INSTANCE_NAME override pattern in config.env
local default_name
default_name="$(build_instance_name)"
local instance_name="${INSTANCE_NAME:-${default_name}}"
```

**Volume tag stays consistent:** Replace `${instance_name}-root` (already the pattern) — no change needed there since it still uses the computed `instance_name`.

### Pattern 2: Sanitize Before Tagging

**What:** Strip characters that are valid in tags but cause problems in CLI filter queries and cost reports.

**When to use:** Always, before embedding user-controlled strings into AWS tag values.

**Safe character set (per AWS docs):** `a-z A-Z 0-9 + - = . _ : / @`

**Recommended approach for Name tag:** Allow only lowercase alphanumeric and hyphen. Use `tr` (available on macOS bash and Linux):

```bash
# Source: AWS EC2 Using_Tags official docs + cross-platform bash pattern
echo "${raw}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//'
```

This handles: email addresses (`user@company.com` → `user-company-com`), spaces, underscores, dots, slashes.

### Pattern 3: INSTANCE_NAME Override

**What:** If `INSTANCE_NAME` is explicitly set in `config.env`, use it verbatim (no auto-construction).

**When to use:** When the user needs a fully custom name (CI environments, organization naming standards).

**Current code (line 797 of `run-devbox.sh`):**
```bash
local instance_name="${INSTANCE_NAME:-devbox}"
```

**After change:**
```bash
local default_name
default_name="$(build_instance_name)"
local instance_name="${INSTANCE_NAME:-${default_name}}"
```

This preserves backward compatibility — existing `config.env` files with `INSTANCE_NAME=devbox` keep working exactly as before.

### Recommended Project Structure

No structural change — this is a function addition + one-line change to `launch_instance()`:

```
run-devbox.sh
  └── build_instance_name()   # NEW helper function (add near other helpers)
  └── launch_instance()       # MODIFIED: use build_instance_name() for default
```

### Anti-Patterns to Avoid

- **Hardcoding `$USER` without sanitizing:** Email-format `OWNER` values (e.g., `alice@company.com`) contain `@` and `.` — these are allowed in tags but break `tr`-based assumptions. Always sanitize.
- **Using `git remote get-url origin` for project name:** Requires git remote to be set; fails on local-only repos and on non-git directories. Use `basename "$SCRIPT_DIR"` instead — it is always available.
- **Using `hostname` for owner identity:** Hostname is machine identity, not user identity. Use `$OWNER` (from config) falling back to `$USER`.
- **Changing the `Owner` tag:** The `Owner` tag carries the raw (unsanitized) original value for human readability and IAM policy matching. Only the `Name` tag gets the sanitized composite value.
- **Putting the project folder first in the name:** `devbox-OWNER-PROJECT` is preferable to `devbox-PROJECT-OWNER` because the AWS console sorts by Name alphabetically — grouping by owner first makes it easier for each person to find their own instances.

---

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Lowercase conversion | Custom loop | `tr '[:upper:]' '[:lower:]'` | POSIX, macOS-compatible, one-liner |
| Character sanitization | Regex replacement | `tr -cs 'a-z0-9-' '-'` | Handles all non-alphanumeric in one pass |
| Project directory name | Parse `$0`, `$PWD`, git remote | `basename "$SCRIPT_DIR"` | `SCRIPT_DIR` is already computed at script top; always correct regardless of CWD |

**Key insight:** The name construction logic is 3-4 lines of standard POSIX shell — no new dependencies, no new config, no new AWS calls.

---

## Common Pitfalls

### Pitfall 1: Tag Value Truncation
**What goes wrong:** Composite name exceeds 256 characters (unlikely but possible with long usernames + folder names).
**Why it happens:** AWS silently truncates or rejects tag values over 256 chars.
**How to avoid:** `build_instance_name` output will be well under 256 chars in practice (usernames rarely exceed 32 chars, folder names rarely exceed 64). No truncation logic needed, but worth noting.
**Warning signs:** `aws ec2 run-instances` returns `InvalidParameterValue` on the tag.

### Pitfall 2: Special Characters from OWNER Config
**What goes wrong:** `OWNER=alice@company.com` results in `devbox-alice@company-com-myproject` — the `@` is in the AWS allowed set but problematic for shell scripts doing tag filtering.
**Why it happens:** Users often put email addresses in `OWNER` for human readability.
**How to avoid:** Always sanitize `owner` through `tr` in `build_instance_name`. The raw value stays in the `Owner` tag.
**Warning signs:** Instance menu labels look odd with `@` in them.

### Pitfall 3: Empty Project Folder Name
**What goes wrong:** `basename "$SCRIPT_DIR"` returns empty string or `/` when script is run from root.
**Why it happens:** Extremely unlikely, but possible if script is placed at filesystem root.
**How to avoid:** Add fallback: `project_folder="${project_folder:-devbox}"`.
**Warning signs:** Name becomes `devbox-alice-`.

### Pitfall 4: Breaking the Existing Instance Menu
**What goes wrong:** `show_instance_menu` reads the Name tag to build its labels — a longer name is fine, but if name contains characters that break the `\t`-delimited output parsing, the menu corrupts.
**Why it happens:** The `--output text` in `list_devbox_instances` uses tabs as delimiters.
**How to avoid:** Keep Name tag values to alphanumeric + hyphen only. The sanitization pattern above prevents tab/newline injection.
**Warning signs:** Instance menu shows garbled labels.

### Pitfall 5: Changing Name Tag for Existing Instances
**What goes wrong:** Existing running instances launched before Phase 9 have `Name=devbox`. After the change, new instances get the composite name. The menu shows mixed styles.
**Why it happens:** Tags are immutable after the fact unless explicitly updated.
**How to avoid:** This is expected and acceptable behavior. The menu already handles `Name=None` gracefully. No migration logic needed.
**Warning signs:** N/A — this is by design.

---

## Code Examples

Verified patterns from the existing codebase and official AWS docs:

### Current tag-specifications in launch_instance() (lines 823-825 of run-devbox.sh)
```bash
# Source: /workspace/run-devbox.sh lines 823-825
--tag-specifications \
  "ResourceType=instance,Tags=[{Key=Name,Value=${instance_name}},{Key=Owner,Value=${owner}},{Key=Purpose,Value=${PURPOSE:-development}},{Key=created-at,Value=${created_at}},{Key=created-by,Value=devbox}]" \
  "ResourceType=volume,Tags=[{Key=Name,Value=${instance_name}-root},{Key=Owner,Value=${owner}},{Key=created-by,Value=devbox}]" \
```

### build_instance_name() — the new helper function
```bash
# Place after validate_config(), before launch_instance()
#######################################
# Build composite instance name from owner and project folder
# Format: devbox-<owner>-<project>
# Sanitized: lowercase, alphanumeric + hyphen only
# Outputs:
#   Composite name string on stdout
#######################################
build_instance_name() {
  local owner="${OWNER:-$USER}"
  local project_folder
  project_folder="$(basename "${SCRIPT_DIR}")"

  # Sanitize: lowercase, non-alphanumeric (except hyphen) → hyphen, trim hyphens
  owner="$(echo "${owner}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//')"
  project_folder="$(echo "${project_folder}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9-' '-' | sed 's/^-//;s/-$//')"

  # Fallback for empty strings
  owner="${owner:-unknown}"
  project_folder="${project_folder:-devbox}"

  echo "devbox-${owner}-${project_folder}"
}
```

### Modified launch_instance() — first two lines change
```bash
# Source: /workspace/run-devbox.sh — current line 797
# BEFORE:
local instance_name="${INSTANCE_NAME:-devbox}"

# AFTER:
local default_name
default_name="$(build_instance_name)"
local instance_name="${INSTANCE_NAME:-${default_name}}"
```

### AWS CLI tag-specifications format (official docs)
```bash
# Source: https://docs.aws.amazon.com/cli/latest/reference/ec2/run-instances.html
# Shorthand syntax (used in run-devbox.sh):
"ResourceType=instance,Tags=[{Key=Name,Value=devbox-alice-myproject},{Key=Owner,Value=alice}]"
```

---

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| Flat `Name=devbox` | Composite `Name=devbox-user-project` | Phase 9 | Instances identifiable in AWS console without clicking into detail |
| `Owner` tag separate from Name | `Owner` tag still separate (raw value for IAM/billing) | Phase 9 | No impact on existing IAM tag conditions |

**Deprecated/outdated:**
- `INSTANCE_NAME=devbox` default: Still valid as an override, but the auto-generated composite name replaces the static default.

---

## Open Questions

1. **Should the volume Name tag also get the composite name?**
   - What we know: Current pattern is `${instance_name}-root`. If `instance_name` becomes composite, volume automatically becomes `devbox-alice-myproject-root`.
   - What's unclear: User has not specified; the `-root` suffix is self-explanatory.
   - Recommendation: Yes, let the volume tag follow the instance name automatically (no extra logic needed).

2. **Should `config.env.example` be updated to document the new auto-naming behavior?**
   - What we know: `INSTANCE_NAME` is documented in `config.env.example` as an override.
   - What's unclear: Whether to update the comment to mention the new default format.
   - Recommendation: Yes, update the comment in `config.env.example` to explain the new auto-format and that `INSTANCE_NAME` overrides it.

---

## Sources

### Primary (HIGH confidence)
- `/workspace/run-devbox.sh` — Full source of current `launch_instance()`, `build_instance_name` hook points, and existing tag-specifications format
- `/workspace/config.env.example` — Current `INSTANCE_NAME` and `OWNER` config documentation
- https://docs.aws.amazon.com/cli/latest/reference/ec2/run-instances.html — Official `--tag-specifications` syntax, verified 2026-02-19
- https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Using_Tags.html — AWS EC2 tag key/value character constraints (256 chars max, safe charset), verified 2026-02-19

### Secondary (MEDIUM confidence)
- https://www.cloudzero.com/blog/aws-tagging-strategy/ — Community consensus on naming conventions in multi-user environments (Owner, Project tags); aligns with AWS whitepaper guidance

---

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH — No new libraries; bash + AWS CLI already in use
- Architecture: HIGH — Pattern is a small, well-contained modification to existing `launch_instance()`
- Pitfalls: HIGH — All pitfalls derived from reading actual code paths and AWS tag docs
- Tag constraints: HIGH — Verified against official AWS EC2 Using_Tags docs

**Research date:** 2026-02-19
**Valid until:** 2026-04-19 (AWS tag API is highly stable; bash patterns are permanent)
