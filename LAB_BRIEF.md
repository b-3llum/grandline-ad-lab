# Build Brief — grandline-ad-lab (for an AI agent)

This is the brief for an AI agent (or a human) building the lab end to end. It
describes an **isolated, single-user, deliberately-vulnerable** Active Directory
lab in **your own** AWS account, for hands-on practice of common AD attack and
defence techniques. Build it with Terraform (infrastructure) plus AWS SSM
documents running PowerShell (Windows/AD configuration).

Read this whole file and `inventory.csv` before writing anything. See
[`AGENTS.md`](AGENTS.md) for the non-negotiable safety rules and
[`README.md`](README.md) for the human quickstart.

## Autonomy

You may build this end to end without stopping for per-phase approval. Make the
reasonable call on anything not covered here and note it in your final report.
**Stop and ask the operator only if:** (a) the active identity is the AWS
account **root user** (`aws sts get-caller-identity` ARN ends in `:root`), or
(b) a phase validation gate fails twice in a row and you cannot fix it. When
finished, write/refresh `README.md` and print: what was built, the Secrets
Manager paths for every password, the RDP details, and how to tear down.

## Guardrails

- Only create resources this brief describes. Tag everything `project=grandline-lab`.
- Do not change account/billing settings, do not create IAM users, do not create
  anything outside this project's VPC. Create only the IAM roles Terraform needs
  (Lambda execution role, SSM instance profile).
- Security group: inbound RDP 3389 from `var.my_home_ip` (a single `/32`) only;
  all traffic from the SG to itself; egress open. **Never `0.0.0.0/0` on RDP.**
- Prefer an account that can't be charged much (e.g. a Free-plan account with
  credits). If a step would require a paid-only resource, stop and report.

## 0. Pre-checks (do first)

1. `aws sts get-caller-identity`. If the ARN ends in `:root`, STOP. Use a
   non-root IAM principal with the permissions Terraform needs.
2. Confirm the region (default `us-east-1`) and that the account is acceptable
   to deploy a vulnerable lab into (nothing else of value in it).
3. Create AWS Budgets alerts (e.g. $25 / $50 / $75) BEFORE launching instances.
4. Set `my_home_ip` to your own public IP `/32` (there is no default). RDP is
   pinned to it. `curl -s https://checkip.amazonaws.com`.

## 1. Build order (reboot-driven, self-validating)

Write all files first, then `terraform apply`. Do the AD layer as idempotent SSM
Run Command scripts that **resume across reboots** (a scheduled task fires the
next stage on boot). Do NOT cram AD setup into one `user_data` blob. Run these
phases, checking each gate yourself (`terraform output phase_commands` prints the
exact `aws ssm send-command` lines with real instance IDs):

| Phase | What | Gate (you verify) |
|-------|------|-------------------|
| 1 | wg-dc promote forest root `worldgov.local` + DNS | `dcdiag` clean; FQDN resolves |
| 2 | Switch VPC DHCP option set to DC DNS IPs | other hosts resolve `worldgov.local` |
| 3 | cp-dc promote child `cipherpol.worldgov.local` + AD CS | `nltest /domain_trusts` shows parent-child |
| 4 | wano-dc promote `wano.local` + SQL 2019 + forest trust to worldgov | trust both ways; SQL reachable |
| 5 | Join member servers (cp-ci, cp-adminsrv, cp-mgmt) to cipherpol | `Test-ComputerSecureChannel` true each |
| 6 | Plant all misconfigs (section 5) | each objective's check passes |
| 7 | Join cp-student VM, set strong local password | RDP from your IP works |
| 8 (optional) | Time sync + a low-priv domain foothold user on cp-student | `Get-DomainUser` works as that user |

## 2. Networking

- VPC `172.16.0.0/16`, one public subnet `172.16.0.0/20` (keeps fixed host IPs
  like 172.16.3.11 valid). Internet Gateway for outbound.
- Only `cp-student` gets a public IP (for your RDP). Others are reached over the
  lab-internal SG. Outbound is open so the SSM agent and installer downloads work.
- A free **S3 gateway endpoint** delivers the installer/scripts bucket. Do NOT
  use VPC interface endpoints (they bill 24/7). Do NOT create a NAT gateway.
- Each DC is a DNS server. Start on AmazonProvidedDNS, switch the DHCP option set
  to the DC IPs in phase 2. Conditional forwarders `worldgov.local` <->
  `wano.local`. Enable w32time on all boxes (Kerberos fails without it).

## 3. Instances

- Windows Server 2022 from the SSM public AMI parameters (Core for DCs/servers,
  Full for GUI boxes cp-student and cp-mgmt). `t3.small` everywhere except
  wano-dc = `c7i-flex.large` (it co-hosts SQL). 30 GB gp3 root each.
- All passwords: `random_password` in Terraform, stored in Secrets Manager,
  surfaced in outputs as ARNs. The attacker box (cp-student) gets a strong
  password; weak creds live only on the two target services (see section 5).

## 4. Domains & trusts

- `worldgov.local` (forest root) — wg-dc
- `cipherpol.worldgov.local` (child) — cp-dc
- `wano.local` (separate forest) — wano-dc
- Bidirectional **forest** trust `worldgov.local` <-> `wano.local`.

## 5. Misconfigurations (one per objective)

Skip anything needing Microsoft Defender for Endpoint/Identity (out of scope).

| Target | Plant exactly this | Check |
|--------|--------------------|-------|
| cp-ci (`:8080`) | Jenkins LTS, an admin with a weak password, a build-step shell command | Jenkins reachable; a build runs a command |
| cp-adminsrv | AppLocker enforced by a GPO on a `DevOps` OU with a bypassable path exclusion | `Get-AppLockerPolicy` shows the rule + the gap |
| cp-adminsrv | Unconstrained delegation on the computer object | `TrustedForDelegation` = true |
| cp-mgmt | A domain-user service account with an SPN for the SQL service, weak password | SPN enumerable; hash crackable offline |
| cp-mgmt -> wano-sql | SQL linked server from cp-mgmt to wano's SQL; `xp_cmdshell` available | `openquery` reaches wano-sql |
| cp-dc (AD CS) | A cert template vulnerable to ESC3 (Certificate Request Agent EKU), enrollable by Domain Users | template enumerable |
| cp-mgmt | A Domain Admin with an active logon session (scheduled task running as DA) so DA creds sit in memory | DA token present |

SQL: install **SQL Server 2019** (Express, free) on cp-mgmt and wano-dc.

## 6. Reference attack path

cp-student -> cp-ci (Jenkins) -> cp-adminsrv (AppLocker bypass, delegation) ->
cp-mgmt (Kerberoast the SQL svc account, steal DA creds) -> cp-dc (DCSync, ESC3)
-> wg-dc (child-to-root / Enterprise Admin). Branch: cp-mgmt -> wano-sql via the
DB link -> wano.local.

## 7. Deliverables

- `terraform/` (infra, variables documented, `my_home_ip` required), `ssm/`
  (idempotent resume-across-reboot PowerShell per phase), `README.md`.
- `terraform destroy` removes everything so an idle lab costs nothing. Keep no
  state that can't be rebuilt from these files.
- A nightly auto-stop Lambda (EventBridge cron) that stops all
  `project=grandline-lab` instances, in case the lab is left running.
