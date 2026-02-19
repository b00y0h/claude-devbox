# Phase 8: VPC Selection Menu - Research

**Researched:** 2026-02-19
**Domain:** AWS EC2 VPC discovery, SSM connectivity validation, bash interactive menus
**Confidence:** HIGH

## Summary

Phase 8 adds an interactive VPC selection menu to `run-devbox.sh`. Currently the script either uses `VPC_ID` from `config.env` or falls back to the account's default VPC — silently, with no user input. This phase replaces that silent fallback with an explicit selection step: list VPCs that can support SSM connectivity and let the user choose one.

The phase has four technical problems: (1) listing all VPCs with their Name tags and CIDR blocks, (2) checking each VPC's DNS support attribute (requires a separate `describe-vpc-attribute` call per VPC since `describe-vpcs` does not return DNS attributes), (3) validating that a VPC has SSM reachability — either via three required interface endpoints (`ssm`, `ssmmessages`, `ec2messages`) or via a NAT gateway/internet gateway with public routing, and (4) presenting the filtered list via bash `select` and wiring the selection into the existing setup flow (which currently calls `setup_security_group`, `resolve_subnet`, etc. using a `VPC_ID` variable).

The key architectural finding is that DNS support is a per-VPC attribute checked separately from the main VPC listing, and SSM connectivity validation requires checking for VPC endpoints OR outbound internet access (NAT or IGW) — not just one path. The existing Phase 2 and Phase 7 code established clear patterns (bash `select`, `--query` JMESPath, idempotent check-before-create) that Phase 8 should follow exactly.

**Primary recommendation:** Call `aws ec2 describe-vpcs --filters Name=state,Values=available` to get all available VPCs, then for each VPC call `describe-vpc-attribute --attribute enableDnsSupport` to check DNS, then call `describe-vpc-endpoints` filtered by `vpc-id` and `vpc-endpoint-state=available` to check for SSM endpoints OR `describe-nat-gateways` / `describe-internet-gateways` to check internet access. Present only VPCs that pass. If `VPC_ID` is set in config, skip the menu and use that value directly (respecting existing user configuration).

## Standard Stack

### Core

| Tool | Version | Purpose | Why Standard |
|------|---------|---------|--------------|
| `aws ec2 describe-vpcs` | CLI v2 | List all available VPCs with Name tag and CIDR | Only AWS CLI command for VPC listing; supports `--filters` and JMESPath `--query` |
| `aws ec2 describe-vpc-attribute` | CLI v2 | Check `enableDnsSupport` per VPC | DNS attributes are NOT in `describe-vpcs` output; must be fetched individually |
| `aws ec2 describe-vpc-endpoints` | CLI v2 | Detect SSM interface endpoints in a VPC | Supports `vpc-id` filter + JMESPath query on `ServiceName` for ssm/ssmmessages/ec2messages |
| `aws ec2 describe-nat-gateways` | CLI v2 | Detect NAT gateway as alternate SSM path | Filter `vpc-id` + `state=available`; presence means outbound internet access exists |
| `aws ec2 describe-internet-gateways` | CLI v2 | Detect internet gateway (default VPC public routing) | Filter `attachment.vpc-id`; presence + public subnet = internet access path |
| bash `select` | built-in | Interactive numbered VPC menu | Same pattern as Phase 7 instance menu; no external dependencies |

### Supporting

| Tool | Version | Purpose | When to Use |
|------|---------|---------|-------------|
| `--query` JMESPath | CLI v2 | Extract VpcId, Name tag, CidrBlock, IsDefault | Use server-side to avoid local JSON parsing for simple fields |
| `--output text` | CLI v2 | Tab-delimited lines for bash array building | Consistent with existing patterns in the codebase |
| `--filters Name=state,Values=available` | CLI v2 | Exclude non-active VPCs | Skips VPCs in pending/deleting state |

### Alternatives Considered

| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| Per-VPC `describe-vpc-attribute` loop | Assume DNS enabled (most VPCs are) | DNS must be enabled for SSM endpoints to resolve; skipping check risks silent failures in custom VPCs |
| Checking all three SSM endpoints | Check only `com.amazonaws.REGION.ssm` | All three endpoints are required; checking only `ssm` gives false positives |
| `describe-nat-gateways` for internet check | Check route tables for `0.0.0.0/0` to IGW | Route table check is more accurate but significantly more complex; NAT gateway presence is a reliable proxy |

**Installation:** No new tools — all capabilities are in the AWS CLI v2 already used by the codebase.

## Architecture Patterns

### Recommended Integration Point

The new `select_vpc` function should run **after** `validate_prerequisites` and **before** `setup_iam_and_security`. It sets the `VPC_ID` variable which is then consumed by `setup_security_group`, `get_security_group_id`, and `resolve_subnet`.

```
main():
  validate_prerequisites()        # existing
  select_vpc_if_needed()          # NEW - sets VPC_ID if not already configured
  setup_iam_and_security()        # existing - uses VPC_ID
  launch_instance()               # existing - uses VPC_ID
```

The function should be a no-op if `VPC_ID` is already set in config.env — respecting the existing "configured VPC takes precedence" contract established in Phase 2.

### Recommended Project Structure (no new files needed)

All new functions go in `run-devbox.sh`. No new files required.

```
run-devbox.sh:
  [existing functions]
  + list_available_vpcs()         # queries AWS, returns tab-delimited VPC data
  + check_vpc_dns_support()       # per-VPC DNS attribute check
  + check_vpc_ssm_connectivity()  # checks endpoints OR NAT/IGW
  + show_vpc_menu()               # bash select menu, sets VPC_ID global
  + select_vpc_if_needed()        # orchestrates the above, skips if VPC_ID set
```

### Pattern 1: List VPCs with Name Tag and CIDR

**What:** Fetch all available VPCs with their display fields in one call
**When to use:** At start of `show_vpc_menu()`

```bash
# Source: AWS CLI docs - describe-vpcs with JMESPath query
# Returns tab-delimited: VpcId  CidrBlock  IsDefault  Name
list_available_vpcs() {
  aws ec2 describe-vpcs \
    --filters "Name=state,Values=available" \
    --query "Vpcs[*].[VpcId, CidrBlock, IsDefault, Tags[?Key=='Name']|[0].Value]" \
    --output text \
    --region "${AWS_REGION}"
}
```

This returns lines like:
```
vpc-abc123  10.0.0.0/16  False  production-vpc
vpc-def456  172.31.0.0/16  True  None
```

Handle `None` name (no Name tag) and `True`/`False` for IsDefault using bash string checks.

### Pattern 2: Check DNS Support Per VPC

**What:** Check `enableDnsSupport` for a specific VPC — required per-VPC because `describe-vpcs` does NOT include this attribute
**When to use:** For each VPC returned by `list_available_vpcs`

```bash
# Source: AWS CLI docs - describe-vpc-attribute
# Returns: true or false
check_vpc_dns_support() {
  local vpc_id="$1"
  local dns_support
  dns_support=$(aws ec2 describe-vpc-attribute \
    --vpc-id "$vpc_id" \
    --attribute enableDnsSupport \
    --query "EnableDnsSupport.Value" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "false")
  [[ "$dns_support" == "True" || "$dns_support" == "true" ]]
}
```

**Key finding:** `describe-vpcs` does not expose `enableDnsSupport` — this is a documented fact confirmed by AWS re:Post and the official API reference. A separate `describe-vpc-attribute` call is always required.

### Pattern 3: Check VPC for SSM Connectivity (Endpoints or Internet Access)

**What:** Determine if a VPC can reach SSM services — either via VPC endpoints (private) or internet access (NAT/IGW)
**When to use:** For each VPC that passes the DNS check, as the final SSM-capability filter

SSM requires ALL THREE of these endpoints for fully private operation:
- `com.amazonaws.REGION.ssm`
- `com.amazonaws.REGION.ssmmessages`
- `com.amazonaws.REGION.ec2messages`

```bash
# Source: AWS SSM docs - setup-create-vpc.html; AWS CLI describe-vpc-endpoints
# Returns 0 (true) if VPC has SSM endpoints, 1 if not
check_vpc_ssm_endpoints() {
  local vpc_id="$1"
  local region="${AWS_REGION}"

  # Use JMESPath to filter by service name since the `service-name` filter
  # has a documented intermittent bug in some accounts (github.com/aws/aws-cli/issues/8391)
  local endpoint_count
  endpoint_count=$(aws ec2 describe-vpc-endpoints \
    --filters "Name=vpc-id,Values=$vpc_id" "Name=vpc-endpoint-state,Values=available" \
    --query "VpcEndpoints[?contains(ServiceName, '.ssm') || contains(ServiceName, 'ssmmessages') || contains(ServiceName, 'ec2messages')] | length(@)" \
    --output text \
    --region "$region" 2>/dev/null || echo "0")

  # All 3 endpoints must be present
  [[ "$endpoint_count" -ge 3 ]]
}

# Returns 0 (true) if VPC has an available NAT gateway
check_vpc_nat_gateway() {
  local vpc_id="$1"
  local nat_count
  nat_count=$(aws ec2 describe-nat-gateways \
    --filter "Name=vpc-id,Values=$vpc_id" "Name=state,Values=available" \
    --query "NatGateways | length(@)" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "0")
  [[ "$nat_count" -gt 0 ]]
}

# Returns 0 (true) if VPC has an internet gateway attached
check_vpc_internet_gateway() {
  local vpc_id="$1"
  local igw_count
  igw_count=$(aws ec2 describe-internet-gateways \
    --filters "Name=attachment.vpc-id,Values=$vpc_id" "Name=attachment.state,Values=available" \
    --query "InternetGateways | length(@)" \
    --output text \
    --region "${AWS_REGION}" 2>/dev/null || echo "0")
  [[ "$igw_count" -gt 0 ]]
}
```

The overall SSM connectivity check passes if EITHER SSM endpoints OR internet access (NAT or IGW) is present:

```bash
check_vpc_ssm_connectivity() {
  local vpc_id="$1"
  check_vpc_ssm_endpoints "$vpc_id" || \
  check_vpc_nat_gateway "$vpc_id" || \
  check_vpc_internet_gateway "$vpc_id"
}
```

**Important:** For the devbox use case (no public IP, SSM-only), the actual runtime connectivity depends on subnets having appropriate route tables. Checking for NAT/IGW at the VPC level is a strong indicator but not a guarantee. This is called out in the Open Questions section.

### Pattern 4: VPC Selection Menu

**What:** Present filtered VPC list via bash `select`, set `VPC_ID` global
**When to use:** When `VPC_ID` is not set in config and multiple VPCs exist

```bash
# Source: bash manual; Phase 7 show_instance_menu pattern
show_vpc_menu() {
  local -a vpc_ids=()
  local -a vpc_labels=()
  local -a connectivity_types=()

  # Build arrays: scan each VPC for DNS support and SSM connectivity
  while IFS=$'\t' read -r vid cidr is_default name; do
    [[ -z "$vid" ]] && continue
    [[ "$name" == "None" || -z "$name" ]] && name="(unnamed)"
    [[ "$is_default" == "True" ]] && name="$name [default]"

    # DNS support check (required)
    if ! check_vpc_dns_support "$vid"; then
      continue  # Skip VPCs without DNS support
    fi

    # SSM connectivity check
    local conn_label=""
    if check_vpc_ssm_endpoints "$vid"; then
      conn_label="endpoints"
    elif check_vpc_nat_gateway "$vid"; then
      conn_label="NAT"
    elif check_vpc_internet_gateway "$vid"; then
      conn_label="IGW"
    else
      continue  # Skip VPCs with no SSM connectivity path
    fi

    local label="${name} (${vid}) ${cidr} [SSM via ${conn_label}]"
    vpc_ids+=("$vid")
    vpc_labels+=("$label")
  done < <(list_available_vpcs)

  if [[ ${#vpc_ids[@]} -eq 0 ]]; then
    error_exit "No VPCs found with DNS support and SSM connectivity. Configure VPC endpoints or NAT gateway, or set VPC_ID manually in config.env."
  fi

  # If only one VPC, auto-select it
  if [[ ${#vpc_ids[@]} -eq 1 ]]; then
    success "Auto-selected only available VPC: ${vpc_labels[0]}"
    VPC_ID="${vpc_ids[0]}"
    export VPC_ID
    return 0
  fi

  echo "Select a VPC for the devbox instance:"
  echo

  local PS3="Select VPC: "
  select choice in "${vpc_labels[@]}"; do
    local idx=$((REPLY - 1))
    if [[ $idx -ge 0 && $idx -lt ${#vpc_ids[@]} ]]; then
      VPC_ID="${vpc_ids[$idx]}"
      export VPC_ID
      success "Selected VPC: ${vpc_labels[$idx]}"
      break
    fi
    echo "Invalid selection. Enter 1-${#vpc_ids[@]}"
  done
}
```

### Pattern 5: Orchestration Wrapper (no-op if VPC_ID configured)

**What:** Skip the menu entirely when `VPC_ID` is set in config
**When to use:** Always — wraps `show_vpc_menu` with the config-check guard

```bash
select_vpc_if_needed() {
  # If VPC_ID is already configured, use it directly
  if [[ -n "${VPC_ID:-}" ]]; then
    success "Using configured VPC: $VPC_ID"
    return 0
  fi

  echo "Scanning VPCs for SSM compatibility..."
  show_vpc_menu
}
```

### Anti-Patterns to Avoid

- **Calling `describe-vpc-attribute` inside `describe-vpcs` JMESPath:** DNS attributes are not available in the `Vpcs` object returned by `describe-vpcs`. They require a separate API call. This is a documented API limitation, not a query syntax issue.
- **Using only `service-name` filter for endpoint detection:** The `service-name` filter on `describe-vpc-endpoints` has a documented bug in some accounts. Use JMESPath `contains()` on the query output instead of relying on the filter alone.
- **Treating IGW presence as sufficient for private-subnet instances:** An internet gateway attached to a VPC does not guarantee all subnets have public routes. For instances launched with `--no-associate-public-ip-address`, only a NAT gateway provides the necessary outbound path.
- **Blocking forever when scanning many VPCs:** Each VPC requires 2-3 API calls (attribute + endpoints + NAT check). With 10+ VPCs this can be slow. Add progress output ("Checking VPC vpc-abc... ") to avoid appearing hung.
- **Showing the menu on the launch path when VPC_ID is already set:** The existing setup functions already use `VPC_ID` from config; the new menu must be a no-op in that case.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Checking if DNS is enabled | Parse VPC attribute JSON with jq | `describe-vpc-attribute --query EnableDnsSupport.Value --output text` | One-liner; JMESPath extracts the boolean cleanly |
| SSM endpoint detection | Parse service name from JSON manually | JMESPath `contains()` on ServiceName | Avoids grep on JSON; handles regional service name variations |
| Connectivity validation logic | Port scanning or test connections | Check for endpoints/NAT/IGW presence via AWS API | Port scanning from the local Mac doesn't test EC2 connectivity; AWS API checks are authoritative |
| Building the VPC display label | Multiple `aws ec2` calls for name + CIDR | Single `describe-vpcs` JMESPath query with tag extraction | All display fields (VpcId, CidrBlock, IsDefault, Name tag) in one call |

**Key insight:** The entire validation can be done with AWS API calls that are already idiomatic in this codebase. No new tools or libraries are needed.

## Common Pitfalls

### Pitfall 1: `describe-vpcs` Does Not Include DNS Attributes

**What goes wrong:** Developer queries `aws ec2 describe-vpcs` and expects to find `EnableDnsSupport` in the output, but it is absent.
**Why it happens:** DNS attributes (`enableDnsSupport`, `enableDnsHostnames`) are VPC attributes stored separately from the VPC resource object. They are only accessible via `describe-vpc-attribute`.
**How to avoid:** Always use `aws ec2 describe-vpc-attribute --vpc-id <id> --attribute enableDnsSupport` as a separate call for each VPC.
**Warning signs:** JMESPath query for `EnableDnsSupport` returns `null` or empty on `describe-vpcs` output.

### Pitfall 2: `service-name` Filter Unreliable on `describe-vpc-endpoints`

**What goes wrong:** Using `--filters Name=service-name,Values=com.amazonaws.us-east-1.ssm` returns an error "Unsupported filter attribute: service-name" in some accounts.
**Why it happens:** This is a known AWS CLI/API bug documented in aws/aws-cli GitHub issue #8391. The filter works in some accounts and not others.
**How to avoid:** Fetch all endpoints for a VPC using `--filters Name=vpc-id,Values=$vpc_id` and use JMESPath `contains()` in `--query` to filter by service name client-side.
**Warning signs:** Error message "Unsupported filter attribute: service-name" in some AWS accounts.

### Pitfall 3: API Calls Per VPC Can Be Slow With Many VPCs

**What goes wrong:** Scanning 10 VPCs requires ~30 API calls (describe-vpc-attribute + describe-vpc-endpoints + describe-nat-gateways per VPC), taking 30+ seconds with no output.
**Why it happens:** Each AWS API call takes ~0.5-2s. Sequential calls for many VPCs add up.
**How to avoid:** Print progress as each VPC is checked ("Checking vpc-abc123..."). Also bail out of connectivity check as soon as one positive path is found (short-circuit OR logic).
**Warning signs:** Script appears frozen for 30+ seconds during VPC scanning.

### Pitfall 4: IGW Presence Misleads for Private-Subnet Instances

**What goes wrong:** VPC has an internet gateway but all subnets are private (no route table entry for IGW). The check reports "SSM via IGW" but instances launched without public IP can't reach SSM.
**Why it happens:** `describe-internet-gateways` only checks if an IGW is attached to the VPC, not whether subnets have routes to it.
**How to avoid:** Display the connectivity method in the menu label (e.g., "[SSM via IGW]" vs "[SSM via NAT]" vs "[SSM via endpoints]"). Users can make an informed choice. For fully accurate validation, route table checking would be needed (out of scope — noted in Open Questions).
**Warning signs:** User selects a VPC with IGW, launches instance, and SSM agent never registers because the subnet has no internet route.

### Pitfall 5: Single-VPC Case Should Auto-Select (No Menu Needed)

**What goes wrong:** When there's only one compatible VPC, showing a menu with one option is poor UX — user must type "1" to proceed.
**Why it happens:** Naively calling `select` even for one-element arrays.
**How to avoid:** Check `${#vpc_ids[@]} -eq 1` before showing the menu and auto-select if only one option exists. Print a confirmation message so the user knows which VPC was chosen.
**Warning signs:** User sees a one-item selection menu and must press Enter to confirm something obvious.

### Pitfall 6: Empty VPC List Must Produce Actionable Error

**What goes wrong:** Script exits with a cryptic error when no VPCs pass the filters.
**Why it happens:** Unhandled empty array case in `show_vpc_menu`.
**How to avoid:** Check `${#vpc_ids[@]} -eq 0` after filtering and print a specific error explaining what to do: "No VPCs found with DNS support and SSM connectivity. Either configure VPC endpoints for SSM, set up a NAT gateway, or set VPC_ID manually in config.env."
**Warning signs:** Script exits with no output or a confusing array index error.

### Pitfall 7: AWS_REGION Not Set When VPC Menu Runs

**What goes wrong:** VPC scan functions call `aws ec2` without `--region "${AWS_REGION}"` and query the wrong region.
**Why it happens:** `AWS_REGION` is loaded by `load_config` inside `validate_prerequisites`. If `select_vpc_if_needed` runs before `validate_prerequisites`, `AWS_REGION` is empty.
**How to avoid:** Always call `validate_prerequisites` (which includes `load_config`) before `select_vpc_if_needed`. This is already the pattern in `main()`.
**Warning signs:** VPC list is empty despite VPCs existing, or error "Must specify a region" from AWS CLI.

## Code Examples

Verified patterns from official sources:

### List All Available VPCs with Display Fields

```bash
# Source: AWS CLI docs - describe-vpcs, confirmed query syntax
# Returns tab-delimited: VpcId  CidrBlock  IsDefault  Name
aws ec2 describe-vpcs \
  --filters "Name=state,Values=available" \
  --query "Vpcs[*].[VpcId, CidrBlock, IsDefault, Tags[?Key=='Name']|[0].Value]" \
  --output text \
  --region "${AWS_REGION}"
```

### Check DNS Support for a Single VPC

```bash
# Source: AWS CLI docs - describe-vpc-attribute (official reference)
# Output: True or False
aws ec2 describe-vpc-attribute \
  --vpc-id "vpc-abc123" \
  --attribute enableDnsSupport \
  --query "EnableDnsSupport.Value" \
  --output text \
  --region "${AWS_REGION}"
```

### Detect SSM VPC Endpoints (JMESPath client-side filter)

```bash
# Source: AWS CLI docs - describe-vpc-endpoints; workaround for service-name filter bug
# Returns count of SSM-related available endpoints in the VPC
aws ec2 describe-vpc-endpoints \
  --filters "Name=vpc-id,Values=vpc-abc123" "Name=vpc-endpoint-state,Values=available" \
  --query "VpcEndpoints[?contains(ServiceName, '.ssm') || contains(ServiceName, 'ssmmessages') || contains(ServiceName, 'ec2messages')] | length(@)" \
  --output text \
  --region "${AWS_REGION}"
```

### Detect Available NAT Gateway in VPC

```bash
# Source: AWS CLI docs - describe-nat-gateways
# Returns count (0 means no NAT gateway)
aws ec2 describe-nat-gateways \
  --filter "Name=vpc-id,Values=vpc-abc123" "Name=state,Values=available" \
  --query "NatGateways | length(@)" \
  --output text \
  --region "${AWS_REGION}"
```

### Detect Internet Gateway Attached to VPC

```bash
# Source: AWS CLI docs - describe-internet-gateways
# Returns count (0 means no IGW)
aws ec2 describe-internet-gateways \
  --filters "Name=attachment.vpc-id,Values=vpc-abc123" "Name=attachment.state,Values=available" \
  --query "InternetGateways | length(@)" \
  --output text \
  --region "${AWS_REGION}"
```

### Integration Into main()

```bash
# Place AFTER validate_prerequisites, BEFORE setup_iam_and_security
main() {
  ...
  validate_prerequisites
  echo ""
  success "All prerequisites validated"

  # VPC selection (new in Phase 8) - no-op if VPC_ID set in config
  select_vpc_if_needed

  # Auto-detect: check for existing instances
  if show_instance_menu; then
    ...
  fi

  # Normal launch flow
  setup_iam_and_security
  ...
}
```

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| Silent fallback to default VPC | Interactive VPC selection with SSM validation | Phase 8 | Users understand which VPC is being used and why |
| `VPC_ID` in config.env required for non-default VPCs | Menu lists and filters VPCs automatically | Phase 8 | No manual VPC ID lookup needed |
| Undocumented SSM connectivity requirement | Validated in selection step with explicit feedback | Phase 8 | Prevents launching instances that can never connect via SSM |

**Deprecated/outdated:**
- Implicit `VPC_ID=""` fallback: replaced by menu, but config override still works (backward compatible)

## Open Questions

1. **Should the connectivity check also validate subnet route tables?**
   - What we know: IGW presence at VPC level does not guarantee subnets have public routes; `describe-route-tables` with filter `association.subnet-id` + checking for `0.0.0.0/0` route to IGW would be authoritative
   - What's unclear: Whether this level of validation is in scope for Phase 8 (adds complexity, more API calls per subnet)
   - Recommendation: Out of scope for Phase 8 — label the connectivity type in the menu ("SSM via IGW" vs "SSM via NAT" vs "SSM via endpoints") so users can make an informed choice; document the caveat in README (Phase 6 docs)

2. **Should selected VPC be persisted back to config.env?**
   - What we know: Current flow sets `VPC_ID` as a shell variable/export; it is lost after the script exits
   - What's unclear: Whether users want persistence (reduces API scanning next run) or freshness (VPC configuration might change)
   - Recommendation: Do NOT persist to config.env by default; if the user wants a fixed VPC they can add `VPC_ID=vpc-xxx` to config.env manually. Persisting silently would surprise users.

3. **How to handle the case where the user has VPCs in multiple regions?**
   - What we know: The AWS_REGION setting in config.env determines which region is queried; the VPC menu shows VPCs in that region only
   - What's unclear: Whether cross-region support is desired
   - Recommendation: Out of scope; current behavior (single region) is correct

4. **Performance: is per-VPC scanning acceptable for accounts with many VPCs?**
   - What we know: Each VPC requires ~3 API calls; 10 VPCs = ~30 calls = 15-60s; 50 VPCs = unacceptable
   - What's unclear: Typical customer VPC count
   - Recommendation: Add a max VPC scan limit (e.g., warn if >20 VPCs found) and show progress output per VPC. Short-circuit connectivity check on first positive result.

## Sources

### Primary (HIGH confidence)

- [AWS CLI describe-vpcs reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-vpcs.html) - available filter, JMESPath query for Name tag and CidrBlock
- [AWS CLI describe-vpc-attribute reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-vpc-attribute.html) - enableDnsSupport attribute, exact output format confirmed
- [AWS VPC DNS attributes documentation](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-dns.html) - confirmed that DNS attributes are NOT in describe-vpcs response; require describe-vpc-attribute
- [AWS CLI describe-vpc-endpoints reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-vpc-endpoints.html) - vpc-id filter, vpc-endpoint-state filter, available ServiceName field
- [AWS CLI describe-nat-gateways reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-nat-gateways.html) - vpc-id filter, state filter
- [AWS SSM VPC endpoints setup documentation](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html) - confirmed three required endpoints: ssm, ssmmessages, ec2messages
- [AWS SSM Session Manager PrivateLink setup](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-getting-started-privatelink.html) - additional endpoint requirements for Session Manager

### Secondary (MEDIUM confidence)

- [AWS CLI describe-vpc-endpoints service-name filter bug](https://github.com/aws/aws-cli/issues/8391) - documented intermittent failure of service-name filter; JMESPath workaround verified as valid alternative
- [AWS re:Post: DNS Support not in describe-vpcs](https://repost.aws/questions/QUNrmm7WFvTOWJdgh8VcRytw) - community confirmation that describe-vpc-attribute is required; matches official docs

### Tertiary (LOW confidence)

- General AWS community guidance that default VPCs have DNS support enabled and internet access via IGW — typical but not universally guaranteed; the explicit checks in Phase 8 handle non-default VPC configurations correctly

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH — all tools are AWS CLI v2 with documented commands and filter syntax; bash select is a language builtin
- Architecture: HIGH — integration point (after validate_prerequisites, before setup_iam_and_security) follows clearly from existing `VPC_ID` usage in setup_security_group, get_security_group_id, and resolve_subnet; checked against actual script code
- Pitfalls: HIGH — DNS attribute separation and service-name filter bug both verified against official AWS docs and GitHub issues; IGW caveat is a logical consequence of how route tables work
- Performance concern: MEDIUM — per-VPC API call count is calculated but real latency depends on region and account

**Research date:** 2026-02-19
**Valid until:** 2026-08-19 (AWS EC2/SSM APIs are stable; bash select is a language builtin)
