# Requirements: Ephemeral Claude Code Devbox

**Defined:** 2026-02-13
**Core Value:** Secure, ephemeral dev environments with zero inbound ports — if SSM connection works and instance auto-stops on exit, everything else is refinement.

## v1 Requirements

Requirements for initial release. Each maps to roadmap phases.

### CLI / Mac-Side

- [ ] **CLI-01**: Script validates AWS credentials via `aws sts get-caller-identity` and fails fast with actionable error
- [ ] **CLI-02**: Script checks session-manager-plugin is installed and in PATH
- [ ] **CLI-03**: Script auto-installs session-manager-plugin via Homebrew if missing
- [ ] **CLI-04**: Script loads configuration from config.env with validation
- [ ] **CLI-05**: Script displays clear status output at each stage (Validating, Launching, Waiting, Connecting, Stopping)
- [ ] **CLI-06**: Script provides actionable error messages on failure

### Instance Provisioning

- [ ] **PROV-01**: Script creates or reuses IAM instance role with AmazonSSMManagedInstanceCore policy
- [ ] **PROV-02**: Script creates or reuses IAM instance profile attached to the role
- [ ] **PROV-03**: Script creates or reuses security group with no inbound rules
- [ ] **PROV-04**: Script launches EC2 with configurable instance type (default t3.medium)
- [ ] **PROV-05**: Script launches EC2 with configurable disk size (default 50GB gp3)
- [ ] **PROV-06**: Script launches EC2 with Ubuntu 24.04 LTS AMI via SSM parameter lookup
- [ ] **PROV-07**: Script supports "no public IP" operation
- [ ] **PROV-08**: Script tags instance with Name, Owner, created-at for discovery

### SSM Connection

- [ ] **CONN-01**: Script waits for EC2 instance to reach running state
- [ ] **CONN-02**: Script polls SSM for agent registration with exponential backoff (up to 120s)
- [ ] **CONN-03**: Script starts interactive session via `aws ssm start-session`
- [ ] **CONN-04**: Script stops instance automatically when session exits normally
- [ ] **CONN-05**: Script stops instance on Ctrl+C / SIGINT via trap handler
- [ ] **CONN-06**: Script stops instance on errors via trap handler
- [ ] **CONN-07**: Resume workflow can restart a stopped instance and reconnect

### Bootstrap

- [ ] **BOOT-01**: Bootstrap script runs via user-data on first boot
- [ ] **BOOT-02**: Bootstrap installs baseline tools (git, curl, jq, ripgrep, tmux, build-essential)
- [ ] **BOOT-03**: Bootstrap installs Claude Code using official method
- [ ] **BOOT-04**: Bootstrap writes completion marker file for verification

### Configuration

- [ ] **CONF-01**: config.env.example documents all configuration options
- [ ] **CONF-02**: Configuration supports AWS_REGION, INSTANCE_TYPE, DISK_GB
- [ ] **CONF-03**: Configuration supports SUBNET_ID, VPC_ID for network selection
- [ ] **CONF-04**: Configuration supports instance tags (Name, Owner, Purpose)

### Documentation

- [ ] **DOCS-01**: README documents prerequisites (AWS CLI, session-manager-plugin)
- [ ] **DOCS-02**: README documents configuration options
- [ ] **DOCS-03**: README documents private subnet requirements (VPC endpoints or NAT)
- [ ] **DOCS-04**: README includes troubleshooting checklist

## v2 Requirements

Deferred to future release. Tracked but not in current roadmap.

### Optional Tooling

- **TOOL-01**: Bootstrap supports Docker installation via config toggle
- **TOOL-02**: Bootstrap supports Node.js installation via config toggle
- **TOOL-03**: Bootstrap supports Python tooling installation via config toggle
- **TOOL-04**: Bootstrap supports custom dotfiles repo

### Advanced Features

- **ADV-01**: Spot instance support for cost savings
- **ADV-02**: Idle detection and auto-shutdown
- **ADV-03**: Session logging to CloudWatch/S3
- **ADV-04**: Port forwarding for local access to remote services

## Out of Scope

Explicitly excluded. Documented to prevent scope creep.

| Feature | Reason |
|---------|--------|
| SSH key management | SSM eliminates need for SSH entirely |
| Custom AMI building | Bootstrap scripts more flexible and faster to iterate |
| Multi-user instance sharing | Dev workstations are personal |
| Full VPC provisioning | Assume VPC exists; provide CloudFormation reference |
| IDE/editor integration | CLI-first works with any SSH-capable editor |
| Multi-cloud support | Focus on AWS excellence |
| Interactive config wizard | Smart defaults + config file is simpler |
| Automatic git operations | Too risky; warn but don't automate |

## Traceability

Which phases cover which requirements. Updated during roadmap creation.

| Requirement | Phase | Status |
|-------------|-------|--------|
| CLI-01 | — | Pending |
| CLI-02 | — | Pending |
| CLI-03 | — | Pending |
| CLI-04 | — | Pending |
| CLI-05 | — | Pending |
| CLI-06 | — | Pending |
| PROV-01 | — | Pending |
| PROV-02 | — | Pending |
| PROV-03 | — | Pending |
| PROV-04 | — | Pending |
| PROV-05 | — | Pending |
| PROV-06 | — | Pending |
| PROV-07 | — | Pending |
| PROV-08 | — | Pending |
| CONN-01 | — | Pending |
| CONN-02 | — | Pending |
| CONN-03 | — | Pending |
| CONN-04 | — | Pending |
| CONN-05 | — | Pending |
| CONN-06 | — | Pending |
| CONN-07 | — | Pending |
| BOOT-01 | — | Pending |
| BOOT-02 | — | Pending |
| BOOT-03 | — | Pending |
| BOOT-04 | — | Pending |
| CONF-01 | — | Pending |
| CONF-02 | — | Pending |
| CONF-03 | — | Pending |
| CONF-04 | — | Pending |
| DOCS-01 | — | Pending |
| DOCS-02 | — | Pending |
| DOCS-03 | — | Pending |
| DOCS-04 | — | Pending |

**Coverage:**
- v1 requirements: 33 total
- Mapped to phases: 0
- Unmapped: 33 ⚠️

---
*Requirements defined: 2026-02-13*
*Last updated: 2026-02-13 after initial definition*
