# Requirements: Ephemeral Claude Code Devbox

**Defined:** 2026-02-19
**Core Value:** Secure, ephemeral dev environments with zero inbound ports

## v1.1 Requirements

Requirements for v1.1 Developer Workflow milestone. Each maps to roadmap phases.

### Pricing Display

- [ ] **PRICE-01**: User sees hourly cost estimate before confirming instance launch
- [ ] **PRICE-02**: User sees session cost summary after disconnecting (runtime × hourly rate)
- [ ] **PRICE-03**: User sees cost breakdown including EBS and data transfer estimates

### Port Forwarding

- [ ] **PORT-01**: User can configure default ports in config.env
- [ ] **PORT-02**: User can specify additional ports at launch time
- [ ] **PORT-03**: User can access forwarded ports on localhost during session
- [ ] **PORT-04**: Port forwarding sessions clean up automatically on disconnect

### Idle Auto-Shutdown

- [ ] **IDLE-01**: User can configure idle timeout in config.env (default 30 min)
- [ ] **IDLE-02**: Instance stops after configured idle period with no terminal activity
- [ ] **IDLE-03**: Instance stays alive while CPU-intensive tasks are running
- [ ] **IDLE-04**: User receives warning before idle shutdown (e.g., "Idle 25 min, stopping in 5...")

### Git Sync

- [ ] **GIT-01**: Tool detects git remote from current working directory on Mac
- [ ] **GIT-02**: User can choose to clone detected repo on EC2 at launch
- [ ] **GIT-03**: Repo clones to predictable location on EC2 (/home/ubuntu/project)
- [ ] **GIT-04**: Clone uses shallow clone (--depth 1) by default for speed

## v1.2 Requirements (Deferred)

Features acknowledged but deferred from v1.1 scope.

### Git Sync Advanced

- **GIT-05**: Sync local uncommitted changes to EC2 (tarball approach)
- **GIT-06**: Pull changes back from EC2 before disconnect
- **GIT-07**: SSH agent forwarding for private repos
- **GIT-08**: S3 fallback for large repos (>48KB compressed)

### Port Forwarding Advanced

- **PORT-05**: Preset port profiles (web, MERN, Rails)
- **PORT-06**: Auto-detect common ports from project files

### Idle Advanced

- **IDLE-05**: Activity-based detection (monitor last command timestamp)
- **IDLE-06**: Show "saved $X" message after idle shutdown

## Out of Scope

Explicitly excluded from v1.1 and v1.2. Documented to prevent scope creep.

| Feature | Reason |
|---------|--------|
| Real-time cost tracking | False precision (AWS bills hourly), exit summary sufficient |
| Automatic git push on shutdown | Risky (broken code, conflicts, secrets) |
| Bidirectional file sync (rsync) | Git-based approach simpler, less conflict-prone |
| Single SSM session for all ports | AWS limitation (one session per port), cannot implement |
| SSH key management on EC2 | User responsibility, security concern |

## Traceability

Which phases cover which requirements. Updated during roadmap creation.

| Requirement | Phase | Status |
|-------------|-------|--------|
| PRICE-01 | TBD | Pending |
| PRICE-02 | TBD | Pending |
| PRICE-03 | TBD | Pending |
| PORT-01 | TBD | Pending |
| PORT-02 | TBD | Pending |
| PORT-03 | TBD | Pending |
| PORT-04 | TBD | Pending |
| IDLE-01 | TBD | Pending |
| IDLE-02 | TBD | Pending |
| IDLE-03 | TBD | Pending |
| IDLE-04 | TBD | Pending |
| GIT-01 | TBD | Pending |
| GIT-02 | TBD | Pending |
| GIT-03 | TBD | Pending |
| GIT-04 | TBD | Pending |

**Coverage:**
- v1.1 requirements: 15 total
- Mapped to phases: 0
- Unmapped: 15 (pending roadmap creation)

---
*Requirements defined: 2026-02-19*
*Last updated: 2026-02-19 after initial definition*
