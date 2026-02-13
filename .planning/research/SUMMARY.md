# Research Summary: EC2 + SSM Devbox

## Stack Recommendations

| Component | Choice | Notes |
|-----------|--------|-------|
| Shell | Bash 4.x+ | `set -Eeuo pipefail`, avoid Zsh for scripts |
| AWS CLI | v2 | Use `resolve:ssm:` for AMI, built-in waiters |
| Session Plugin | 1.2.764.0+ | Install via Homebrew |
| AMI Discovery | SSM Parameters | `/aws/service/canonical/ubuntu/server/24.04/...` |
| Bootstrap | User-data + SSM Run Command | Hybrid approach |
| Config | Sourced .env | With validation |
| Error Handling | Traps + `set -Eeuo pipefail` | Cleanup on failure |

## Table Stakes Features

1. **Credential validation** — fail fast with actionable errors
2. **Instance lifecycle** — launch, stop, resume, terminate, status
3. **SSM connection** — poll for agent readiness, retry on failure
4. **Error handling** — human-readable messages, resolution steps
5. **Auto-stop on exit** — stop instance when session ends

## Differentiators

1. **Private subnet support** — VPC endpoints or NAT
2. **Multiple networking modes** — simple, NAT, fully private
3. **Extensible bootstrap** — dotfiles, custom scripts
4. **Instance tagging/discovery** — find your instances
5. **Spot instance support** — up to 90% cost savings

## Critical Pitfalls to Avoid

| Pitfall | Prevention |
|---------|------------|
| SSM agent not ready | Poll with exponential backoff (60-120s) |
| Missing IAM permissions | Use `AmazonSSMManagedInstanceCore` managed policy |
| Network path failures | Verify VPC endpoints or NAT for private subnets |
| AMI region-specific | Always use SSM parameter lookup, never hardcode |
| Instance profile timing | Create profile 30+ seconds before launch |
| User-data failures silent | Add shebang, logging, completion marker |
| Trap handler edge cases | Use EXIT trap, disable signals during cleanup |
| Orphaned instances | Tag instances, set auto-terminate timeout |

## Architecture

**Files:**
```
devbox/
├── run-devbox.sh          # Main orchestrator
├── config.env             # User config (gitignored)
├── config.env.example     # Template
├── bootstrap.sh           # Instance setup script
├── iam/setup-iam.sh       # One-time IAM setup
└── README.md
```

**Data Flow:**
1. config.env → shell variables → AWS CLI calls
2. Bootstrap delivered via user-data (base64)
3. SSM session: outbound HTTPS (443) from agent → AWS → Mac

**Build Order:**
1. IAM role/profile (must exist before launch)
2. Security group (egress-only, no inbound)
3. EC2 instance with user-data
4. Poll SSM agent registration
5. Start session

## Anti-Features (Don't Build)

- SSH key management — SSM eliminates this
- Custom AMI building — use bootstrap scripts
- Multi-user instance sharing — one user per instance
- Full VPC provisioning — assume VPC exists
- IDE integration — CLI-first works with any editor
- Multi-cloud — focus on AWS excellence

## Implementation Priority

**Phase 1: MVP**
- Credential validation
- Basic instance launch
- SSM connection
- Auto-stop on exit

**Phase 2: Usability**
- Config file support
- Instance tagging/discovery
- Resume workflow
- Better error messages

**Phase 3: Enterprise**
- Private subnet support
- Multiple networking modes
- Extensible bootstrap
- Idle detection
