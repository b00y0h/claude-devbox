Product Requirements Document: Ephemeral Claude Code Devbox on EC2 via AWS SSM (No SSH)

1. Summary

Build a Mac-driven, secure-by-default workflow that provisions a temporary EC2 “devbox,” connects to it using AWS Systems Manager Session Manager (SSM) with the session-manager-plugin (no inbound SSH), bootstraps Claude Code plus optional tooling, provides an interactive shell, and stops the instance automatically when the session ends to minimize charges.

This product exists to satisfy infosec concerns around SSH exposure while keeping developer experience fast and repeatable. Session Manager enables access to managed instances without opening inbound ports and supports session controls/logging.  ￼

⸻

2. Goals

Primary goals
	1.	No inbound SSH: the system must not require port 22 or any inbound rules to access the instance. Access must be via SSM Session Manager.  ￼
	2.	One-command experience on macOS: from a Mac terminal, a single command should:
	•	validate AWS auth (from ~/.aws)
	•	create/reuse IAM instance role/profile for SSM
	•	create/reuse SG (no inbound)
	•	launch EC2
	•	wait for SSM readiness
	•	connect via Session Manager (interactive shell)
	•	stop instance on exit (and on errors/signals)
	3.	Bootstrap Claude Code on the instance using official setup guidance.  ￼
	4.	Cost safety: instance must stop automatically when the user finishes.

Secondary goals
	•	Private subnet friendly: support instances without public IPs; support SSM via VPC endpoints or NAT.
	•	Extensible tooling: allow optional installs (Node, Docker, Python tooling, etc.) via config toggles.
	•	Auditability-ready: design should support Session Manager logging (CloudWatch/S3) as a future enhancement.  ￼

⸻

3. Non-goals
	•	Building a permanent bastion host.
	•	Multi-user tenancy on a single instance.
	•	Managing SSH keys, public exposure, or inbound access patterns.
	•	Providing a GUI or remote desktop.

⸻

4. Users and Use Cases

Target user
	•	Developer on macOS with existing AWS access configured via AWS CLI shared config/credentials files in ~/.aws/.

Primary use cases
	1.	“Spin up a clean devbox quickly, work for a bit, exit, and stop it automatically.”
	2.	“Use private networking (no public IP), still connect securely.”
	3.	“Install Claude Code and my standard dev tooling without babysitting.”

⸻

5. Assumptions and Constraints
	1.	Authentication must use default AWS CLI credentials in ~/.aws/config and ~/.aws/credentials by default (profile default unless AWS_PROFILE is set). The AWS CLI uses shared config/credentials files.  ￼
	2.	The user has permission to create/modify required AWS resources (IAM role/profile, EC2, SG, optional VPC endpoints).
	3.	The instance must be “SSM-managed” which requires meeting Session Manager prerequisites (SSM Agent + instance role permissions + network reachability).  ￼
	4.	The user’s Mac must have the session-manager-plugin installed to start sessions from the AWS CLI.  ￼

⸻

6. Functional Requirements

6.1 Mac-side CLI Wrapper (run-devbox.sh)

FR-1: Credential handling
	•	Must use AWS CLI’s shared config/credential files in ~/.aws/ without writing secrets anywhere.  ￼
	•	Default behavior:
	•	If AWS_PROFILE is unset, use default (no --profile flag).
	•	If AWS_PROFILE is set, use it consistently.
	•	Must fail fast if aws sts get-caller-identity fails.

FR-2: Dependency checks
	•	Verify: aws exists.
	•	Verify: session-manager-plugin exists; if missing, provide install guidance and/or automated install via Homebrew cask.  ￼

FR-3: Provisioning
	•	Launch EC2 with configurable:
	•	Region, instance type (default t3.medium), disk size (default 50GB gp3), AMI (Ubuntu LTS recommended), subnet ID, VPC ID.
	•	Must support “no public IP” operation (preferred).
	•	Create or reuse a security group with no inbound rules.

FR-4: IAM role/profile
	•	Create or reuse an instance role/profile that enables SSM management (attach AWS-managed policy AmazonSSMManagedInstanceCore or equivalent). This is required as part of Session Manager prerequisites.  ￼

FR-5: Bootstrapping
	•	Ensure bootstrap runs automatically (user-data and/or SSM Run Command approach).
	•	Bootstrap installs Claude Code and optional packages.

FR-6: Readiness
	•	Must wait until:
	•	EC2 is running
	•	Instance is visible/online in SSM (Session Manager prerequisites met).  ￼

FR-7: Connect and shell
	•	Start interactive session via:
	•	aws ssm start-session --target <instance-id> (session-manager-plugin required).  ￼

FR-8: Automatic stop
	•	On normal exit from the session, stop the instance.
	•	On Ctrl+C / SIGINT / unexpected errors: stop instance in a trap/finally handler.
	•	Output end-state confirmation.

⸻

6.2 Instance Bootstrap (bootstrap.sh)

FR-9: Base setup
	•	Run apt-get update && apt-get upgrade -y
	•	Install baseline tools: git, curl, jq, ripgrep, tmux, build-essential, python3, etc.

FR-10: Claude Code install
	•	Install Claude Code using official documentation guidance and provide a verification step (e.g., claude version/health check per docs).  ￼

FR-11: Optional tooling
	•	Allow toggles via env/config:
	•	Node.js toolchain
	•	Docker
	•	language runtimes
	•	common dev utilities
	•	Must not require any inbound SSH for installation/operation.

⸻

6.3 Configuration (config.env.example)

FR-12: Config surface
Include and document:
	•	AWS_REGION
	•	AWS_PROFILE (optional)
	•	INSTANCE_TYPE
	•	DISK_GB
	•	SUBNET_ID, VPC_ID (optional discovery mode)
	•	AMI_ID (optional; default via SSM parameter/public lookup)
	•	Tool toggles (e.g., INSTALL_DOCKER=1, INSTALL_NODE=1)
	•	Tags: Name, Owner, Purpose, TTLHours

⸻

7. Security & Compliance Requirements

7.1 No-ingress requirement
	•	Must not open inbound ports to the internet.
	•	Must not rely on SSH keys or a bastion.
	•	Session Manager is specifically intended to provide access without opening inbound ports.  ￼

7.2 IAM least privilege
	•	Separate concerns:
	•	Instance role: minimal for SSM managed instance.
	•	Human/operator permissions: only what’s needed to provision, start session, stop instance.
	•	Do not store long-lived secrets on disk on the instance.

7.3 Audit readiness
	•	Design should support Session Manager session logging (CloudWatch/S3) as a configurable enhancement.  ￼

⸻

8. User Experience Requirements

8.1 CLI UX
	•	Single entrypoint:
	•	./run-devbox.sh
	•	Clear status output:
	•	“Validating AWS credentials…”
	•	“Launching instance…”
	•	“Waiting for SSM…”
	•	“Connecting…”
	•	“Stopping instance…”
	•	On failure: actionable error messages (e.g., SSM not reachable, missing role, plugin missing).

8.2 Resume workflow
	•	Provide a command to:
	•	start a previously stopped instance
	•	reconnect via SSM

8.3 Documentation
	•	A README that includes:
	•	prerequisites (AWS CLI, plugin)
	•	config knobs
	•	private subnet notes (VPC endpoints vs NAT)
	•	troubleshooting checklist

⸻

9. Technical Design Overview

9.1 Architecture
	•	Mac: AWS CLI + session-manager-plugin initiates an SSM session.  ￼
	•	AWS:
	•	EC2 instance with SSM Agent + IAM instance profile
	•	(Optional) VPC Interface Endpoints for SSM in private subnets
	•	No inbound SG rules
	•	Software:
	•	run-devbox.sh: orchestrator
	•	bootstrap.sh: instance provisioning
	•	Optional: structured config file

9.2 Networking modes
	•	Mode A (preferred): Private subnet + VPC interface endpoints for SSM.
	•	Mode B: Private subnet + NAT egress.
	•	Mode C (fallback): Public subnet but no inbound rules; still connect via SSM.

⸻

10. Acceptance Criteria
	1.	Running ./run-devbox.sh on macOS using default ~/.aws credentials successfully launches an instance and connects using Session Manager (no SSH).  ￼
	2.	Security group has no inbound rules.
	3.	Claude Code is installed and runnable on the instance per official setup docs.  ￼
	4.	Exiting the session stops the instance automatically (verified via AWS CLI output).
	5.	Ctrl+C during any stage results in instance stop (best-effort) and a clear message about what happened.

⸻

11. Risks & Mitigations
	•	SSM not coming online (missing instance role, agent, or network path). Mitigation: explicit prerequisite checks and clear troubleshooting steps tied to Session Manager prerequisites.  ￼
	•	Org policy blocks required IAM/EC2 actions. Mitigation: document exact IAM permissions needed; allow “reuse existing role/profile” mode.
	•	Costs if script exits unexpectedly. Mitigation: trap-based stop + tagging + optional TTL cleanup job later.

⸻

12. Out of Scope Enhancements (Future)
	•	Add Session Manager port forwarding workflows for local access to remote services (documented as supported by Session Manager).  ￼
	•	Add session logging configuration (CloudWatch/S3) as a first-class setup step.  ￼
	•	Add AMI baking or caching layers for faster startup.

