# Phase 2: IAM & Security Setup - Context

**Gathered:** 2026-02-13
**Status:** Ready for planning

<domain>
## Phase Boundary

Create or reuse minimal IAM and security resources required for SSM access: IAM role with AmazonSSMManagedInstanceCore policy, IAM instance profile attached to the role, and security group with no inbound rules. Resources should be idempotent — safe to run multiple times.

</domain>

<decisions>
## Implementation Decisions

### Resource Discovery
- Prefer reusing existing resources over creating new ones
- Identify resources by exact name (devbox-ssm-role, devbox-ssm-profile, devbox-sg)
- If existing role is missing SSM policy, attach it automatically
- If existing security group has inbound rules, fail with error requiring manual cleanup

### Naming & Tagging
- Use `devbox-` prefix for all resources
- Resource names: devbox-ssm-role, devbox-ssm-profile, devbox-sg
- Tags: Name and created-by=devbox (minimal tagging)
- Security group uses simple name without VPC ID suffix
- Role and instance profile use different names for clarity in AWS console

### Error Handling
- On partial failure (e.g., role created but profile fails), leave created resources in place and report error
- Retry AWS API calls with exponential backoff (3 retries) for transient errors
- On permission errors, show clear message with specific IAM permissions needed
- All-or-nothing approach: require all 3 resources (role, profile, SG) before proceeding to EC2 launch

### Output & Feedback
- Show status per resource: "Creating IAM role... OK" or "Reusing existing IAM role"
- Display resource names only, not ARNs (keep output clean)
- Always confirm when reusing existing resources
- End with summary line: "IAM & Security: Ready (role, profile, SG configured)"

### Claude's Discretion
- Exact retry timing and backoff intervals
- Order of resource creation (role → profile → SG or other sequence)
- Format of permission error messages
- Color coding for status output

</decisions>

<specifics>
## Specific Ideas

- Use similar colored output pattern established in Phase 1 (ANSI codes for OK/FAIL)
- Error messages should be actionable — tell user exactly what to do next
- "Reusing existing" messages provide confidence the script is idempotent

</specifics>

<deferred>
## Deferred Ideas

None — discussion stayed within phase scope

</deferred>

---

*Phase: 02-iam-security-setup*
*Context gathered: 2026-02-13*
