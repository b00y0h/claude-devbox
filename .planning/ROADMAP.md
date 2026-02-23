# Roadmap: Ephemeral Claude Code Devbox

## Milestones

- **v1.0 MVP** - Phases 1-10 (shipped 2026-02-19)
- **v1.1 Developer Workflow** - Phases 11-14 (in progress)

## Phases

<details>
<summary>v1.0 MVP (Phases 1-10) - SHIPPED 2026-02-19</summary>

Completed phases delivering zero-inbound-port EC2 access, auto-stop on exit, interactive VPC selection, instance discovery menu, and vertical menu display.

**Stats:**
- Total plans: 14
- Lines of code: 1,319 LOC (shell scripts)
- Timeline: 7 days (2026-02-13 -> 2026-02-19)

For full v1.0 details, see MILESTONES.md.

</details>

### v1.1 Developer Workflow (In Progress)

**Milestone Goal:** Enable full local development workflow on remote instance -- sync code, access services, track costs, auto-manage idle resources.

#### Phase 11: Pricing Display
**Goal**: Users see cost estimates and session summaries
**Depends on**: Nothing (independent feature)
**Requirements**: PRICE-01, PRICE-02, PRICE-03
**Success Criteria** (what must be TRUE):
  1. User sees hourly and monthly cost estimates before confirming instance launch
  2. User sees total session cost after disconnecting (runtime x hourly rate)
  3. User can check running cost during session via 'cost' command
  4. Session history persists to log file for spend tracking
**Plans**: 4 plans

Plans:
- [x] 11-01-PLAN.md -- Pre-launch cost display with hardcoded pricing lookup
- [x] 11-02-PLAN.md -- Session tracking and end-of-session cost summary
- [x] 11-03-PLAN.md -- In-session 'cost' command for running cost check
- [x] 11-04-PLAN.md -- Gap closure: fix bc dependency in injected cost function

#### Phase 12: SSM Port Forwarding
**Goal**: Users can access remote services on localhost
**Depends on**: Nothing (independent feature)
**Requirements**: PORT-01, PORT-02, PORT-03, PORT-04
**Success Criteria** (what must be TRUE):
  1. User can configure default forwarding ports in config.env
  2. User can specify additional ports at launch time via command-line flag
  3. User can access forwarded services on localhost during session (e.g., curl localhost:3000 hits EC2 web server)
  4. All port forwarding sessions terminate automatically when main session disconnects
  5. Multiple simultaneous port forwards work without conflicts
**Plans**: 2 plans

Plans:
- [x] 12-01-PLAN.md -- Port forwarding configuration and validation infrastructure
- [x] 12-02-PLAN.md -- Port forwarding session management and lifecycle integration

#### Phase 13: Idle Auto-Shutdown
**Goal**: Instances stop automatically when idle to minimize costs
**Depends on**: Phase 11 (uses cost data for "saved $X" messaging)
**Requirements**: IDLE-01, IDLE-02, IDLE-03, IDLE-04
**Success Criteria** (what must be TRUE):
  1. User can configure idle timeout duration in config.env (defaults to 30 minutes)
  2. Instance stops automatically after configured idle period when user disconnects
  3. Instance stays alive during CPU-intensive tasks even when SSM session is disconnected
  4. User receives warning before idle shutdown (e.g., "Idle for 25 min, stopping in 5...")
  5. Shutdown summary shows estimated cost savings from auto-stop
**Plans**: 2 plans

Plans:
- [x] 13-01-PLAN.md -- Idle monitoring infrastructure with configurable timeout and dual-metric detection
- [x] 13-02-PLAN.md -- Session integration with wall warnings and IMDSv2-based self-stop

Note: Implementation evolved from original plan. Final approach uses:
- TMOUT (bash shell timeout) for idle detection - more reliable than PTY monitoring
- SSM session preferences to auto-start bash shell
- Immediate instance stop on session end (existing behavior preserved)

#### Phase 14: Git Sync
**Goal**: Users can sync project code from local Mac to EC2
**Depends on**: Nothing (independent feature)
**Requirements**: GIT-01, GIT-02, GIT-03, GIT-04
**Success Criteria** (what must be TRUE):
  1. Tool detects git remote URL from user's current working directory on Mac
  2. User can choose to clone detected repository during instance launch
  3. Repository clones to predictable location on EC2 (/home/ubuntu/project)
  4. Clone uses shallow clone (--depth 1) for faster transfer
  5. Clone works for public HTTPS repositories without authentication
**Plans**: TBD

Plans:
- [ ] 14-01: TBD
- [ ] 14-02: TBD

## Progress

**Execution Order:**
Phases execute in numeric order: 11 -> 12 -> 13 -> 14

| Phase | Milestone | Plans Complete | Status | Completed |
|-------|-----------|----------------|--------|-----------|
| 1. Project Setup | v1.0 | 1/1 | Complete | 2026-02-13 |
| 2. Core AWS Validation | v1.0 | 1/1 | Complete | 2026-02-13 |
| 3. IAM Role Creation | v1.0 | 1/1 | Complete | 2026-02-14 |
| 4. Security Group Setup | v1.0 | 1/1 | Complete | 2026-02-14 |
| 5. Instance Launch & Bootstrap | v1.0 | 2/2 | Complete | 2026-02-15 |
| 6. SSM Connection | v1.0 | 2/2 | Complete | 2026-02-16 |
| 7. Instance Discovery Menu | v1.0 | 2/2 | Complete | 2026-02-17 |
| 8. VPC Selection | v1.0 | 2/2 | Complete | 2026-02-18 |
| 9. Instance Naming | v1.0 | 1/1 | Complete | 2026-02-18 |
| 10. Vertical Menu Display | v1.0 | 1/1 | Complete | 2026-02-19 |
| 11. Pricing Display | v1.1 | 4/4 | Complete | 2026-02-20 |
| 12. SSM Port Forwarding | v1.1 | 2/2 | Complete | 2026-02-20 |
| 13. Idle Auto-Shutdown | v1.1 | 2/2 | Complete | 2026-02-23 |
| 14. Git Sync | v1.1 | 0/TBD | Not started | - |
