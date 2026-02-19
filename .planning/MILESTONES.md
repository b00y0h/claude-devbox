# Milestones

## v1.0 MVP (Shipped: 2026-02-19)

**Delivered:** Mac CLI tool for ephemeral EC2 dev environments with SSM access, auto-stop on exit, and zero inbound ports.

**Stats:**
- Phases: 1-10
- Plans: 14 total
- Lines of code: 1,319 LOC (shell scripts)
- Timeline: 7 days (2026-02-13 → 2026-02-19)
- Git range: 7f89906...551a79d

**Key accomplishments:**
- Zero-inbound-port EC2 access via AWS SSM Session Manager
- Auto-stop instance on session exit (Ctrl+C, Ctrl+D, or errors)
- Interactive VPC selection with SSM connectivity validation
- Instance discovery menu with resume/terminate workflows
- Bootstrap with Claude Code installation via user-data
- Vertical menu display for improved readability

---

