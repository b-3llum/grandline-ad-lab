# grandline-ad-lab

A deploy-it-yourself, **deliberately vulnerable** multi-forest Active Directory
lab for **AWS**, built entirely from code. Terraform stands up the
infrastructure; AWS SSM documents running PowerShell build the AD layer in
reboot-driven, self-validating phases. You get a three-domain environment
(two-forest, with a bidirectional forest trust) full of classic, chainable
misconfigurations to practise against — in your own account, behind a security
group locked to your own IP. Deploy it with or without an AI agent.

The hosts are named after *One Piece* (worldgov / cipherpol / wano); the attack
paths are the real ones.

---

## ⚠️ Read this first — ethics, legal, safety

> **This lab is DELIBERATELY VULNERABLE by design.** Every machine is
> intentionally misconfigured so you can practise attacking it.
>
> - **Isolated lab use only.** Deploy it only into an AWS account you own and
>   that holds **nothing else of value**. Treat the whole environment as hostile.
> - **Never expose it to the internet.** RDP is pinned to a single `/32` (your
>   own IP) via `var.my_home_ip`, which has **no default** on purpose. **Never**
>   set it to `0.0.0.0/0` and never widen the security group. Do not put these
>   machines on a public-facing network or peer them into anything real.
> - **Only attack what you own.** The techniques here are for use **against this
>   lab only**, or against systems you are explicitly authorised to test. Do not
>   replicate these configurations on any production or shared system.
> - **You assume all responsibility.** This software is provided "as is", with no
>   warranty, under the MIT License. The author is not liable for any misuse,
>   damage, cost, or consequence of deploying or using it. You are responsible
>   for your AWS spend, your account's security, and your own actions.
> - **Not affiliated.** This is an independent, hobby lab. It is **not affiliated
>   with, sponsored by, or endorsed by Altered Security** or any certification
>   body, and it bundles **no** third-party course material or tooling. The
>   attack *techniques* are industry-standard; bring your own offensive tools.

If you don't agree with all of the above, don't deploy it.

---

## What it is

| Host | Private IP | Type | Role |
|------|-----------|------|------|
| wg-dc | 172.16.1.10 | t3.small (Core) | `worldgov.local` forest root DC + DNS |
| cp-dc | 172.16.2.10 | t3.small (Core) | `cipherpol.worldgov.local` child DC + DNS + AD CS |
| cp-ci | 172.16.3.11 | t3.small (Core) | Jenkins LTS on :8080 (weak admin) |
| cp-adminsrv | 172.16.2.11 | t3.small (Core) | AppLocker GPO (bypassable) + unconstrained delegation |
| cp-mgmt | 172.16.2.12 | t3.small (Full) | SQL 2019, Kerberoastable svc acct, DB link, DA session |
| wano-dc | 172.16.4.10 | c7i-flex.large (Core) | `wano.local` forest root DC + DNS + SQL 2019 (wano-sql) |
| cp-student | 172.16.3.100 | t3.small (Full) | Your attacker foothold (hardened, strong password) |

VPC `172.16.0.0/16`, one public subnet. Bidirectional **forest trust**
`worldgov.local` ⇄ `wano.local`; parent/child trust `worldgov.local` ⇄
`cipherpol.worldgov.local`. Only `cp-student` has a public IP (your RDP);
everything else is reached over the lab-internal security group.

## What you'll practise

A full, chainable path from a foothold to forest root:

- **Jenkins foothold** — weak admin creds + a build step that runs commands → first shell.
- **AppLocker bypass** — an enforced policy on the `DevOps` OU with a user-writable path gap.
- **Unconstrained delegation** — on `cp-adminsrv`'s computer object → TGT capture.
- **Kerberoasting** — a domain SQL service account with an SPN and a crackable password.
- **SQL abuse & linked-server hop** — `xp_cmdshell` on `cp-mgmt`, then a linked server across the forest trust into `wano.local`.
- **Credential theft** — a Domain Admin logon session (scheduled task) leaving DA creds in memory on `cp-mgmt`.
- **AD CS ESC3** — an Enrollment-Agent template enrollable by Domain Users.
- **Child → parent / cross-forest** — DCSync, child-to-root escalation to Enterprise Admin, and the forest-trust branch into `wano`.

## Prerequisites

- An **AWS account you own** (ideally a throwaway / Free-plan account with
  credits) and a **non-root IAM principal** to deploy with.
- **Terraform** ≥ 1.6 and **AWS CLI v2**, both authenticated to that account.
- A Windows RDP client to reach `cp-student`.
- Your own offensive tooling (PowerView, Rubeus, Certify, mimikatz, etc.) — this
  repo does **not** ship any.

### ❗ EC2 vCPU quota — check this BEFORE deploying

The full lab runs **7 instances = ~14 running vCPUs**. New AWS accounts often
start with an **On-Demand Standard vCPU limit of only 5–8** (Service Quotas →
EC2 → *Running On-Demand Standard (A, C, D, H, I, M, R, T, Z) instances*,
`L-1216C47A`). **Request an increase to 16 and wait for it to be granted before
deploying the full fleet** — increases can take anywhere from minutes to a day.

Under a tight quota you can stage the build with `var.active_hosts` (launch only
the DCs first, run phases 1–4, then re-apply with all hosts once the increase
lands). See the variable's docs in `terraform/variables.tf`.

## Cost & keeping it cheap

Tested on the **AWS Free plan in us-east-1**. Rough order of magnitude on
on-demand pricing (check current rates for your region):

- **Running:** the fleet is ~13 vCPUs of `t3.small` + one `c7i-flex.large`.
  Expect a few US dollars **per day** while everything is powered on. Stop the
  lab when you're not using it.
- **Stopped:** you pay only for the gp3 root volumes (~$0.08/GB-month, ~$2–3 per
  host per month) — auto-assigned public IPs are released on stop, so no IP
  charge while off.
- **Nightly auto-stop Lambda** (`grandline-lab-autostop`, an EventBridge cron)
  stops every `project=grandline-lab` instance so a lab left on overnight doesn't
  keep burning money. Invoke on demand:
  `aws lambda invoke --function-name grandline-lab-autostop /dev/stdout`.
- **Budget** `grandline-lab-monthly` raises alerts (set
  `budget_notification_emails` to get them by email).

`terraform destroy` removes **everything** — you pay nothing to keep it idle as
code.

## Quickstart (no AI)

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
#   edit terraform.tfvars: set my_home_ip to YOUR.IP/32  (curl -s https://checkip.amazonaws.com)

# make sure you are NOT the account root user:
aws sts get-caller-identity          # ARN must not end in :root

terraform init
terraform apply                      # creates the VPC, instances, secrets, SSM docs, Lambda, budget
```

Then drive the AD layer phase by phase. `terraform output phase_commands` prints
the exact `aws ssm send-command` lines **with real instance IDs**. Each phase is
idempotent and resumes across the promotion reboots — run it, watch the box,
confirm the gate, then run the next.

| Phase | Script | Gate you confirm |
|-------|--------|------------------|
| 1 | `phase1_wg_dc.ps1` on wg-dc | `dcdiag` clean; FQDN resolves |
| 2 | `terraform apply -var="use_dc_dns=true"`, then `phase2_dns_forwarders.ps1` on hosts | hosts resolve `worldgov.local` |
| 3 | `phase3_cp_dc.ps1` on cp-dc | `nltest /domain_trusts` shows parent-child |
| 4 | `phase4_wano_dc.ps1` on wano-dc | trust both ways; wano-sql running |
| 5 | `phase5_join_members.ps1` on cp-ci, cp-adminsrv, cp-mgmt | `Test-ComputerSecureChannel` True each |
| 6 | `phase6_misconfigs.ps1` on cp-dc, then on cp-ci/cp-adminsrv/cp-mgmt | each objective check below |
| 7 | `phase7_cp-student.ps1` on cp-student | RDP from your IP works |
| 8 (optional) | `phase8_timesync.ps1` (all), `phase8_foothold_dc.ps1` (cp-dc), `phase8_foothold_cp-student.ps1` (cp-student) | domain foothold user can query AD |

Watch a phase:
```bash
aws ssm list-command-invocations --command-id <id> --details --region <your-region>
# on-box log: C:\lab\log\phaseN.log  (via Run Command or Session Manager)
```

### Phase 6 objective checks
- **Jenkins:** `http://172.16.3.11:8080` reachable; the weak admin logs in; the `run-command` job runs `whoami`.
- **AppLocker:** `Get-AppLockerPolicy -Effective` on cp-adminsrv shows the Exe rules incl. the writable `%WINDIR%\Temp\*` gap.
- **Delegation:** `Get-ADComputer CPADMINSRV -Properties TrustedForDelegation` → `True`.
- **Kerberoast:** `setspn -Q MSSQLSvc/cp-mgmt.cipherpol.worldgov.local:1433` resolves to the svc account; roast + crack offline.
- **DB link:** on cp-mgmt SQL, `SELECT * FROM OPENQUERY(WANO_SQL, 'SELECT @@version')` reaches wano-sql.
- **ESC3:** your enumeration tool finds template `ESC3-EnrollmentAgent`, enrollable by Domain Users.
- **DA session:** on cp-mgmt, the `DailyAdminTask` runs as a Domain Admin → DA creds resident.

## Deploy with an AI agent

Point your coding agent (Claude Code, Cursor, Codex, Gemini CLI, …) at this repo
and tell it to build the lab. It should read **[`LAB_BRIEF.md`](LAB_BRIEF.md)**
(the full build brief) and **[`AGENTS.md`](AGENTS.md)** (the safety rules) first.
The brief is written so an agent can build end to end, validating each phase's
gate, stopping only if it's about to run as root or a gate fails twice.

## Passwords / secrets

Every credential is a `random_password` generated by Terraform into AWS Secrets
Manager under `grandline-lab/…` (nothing is stored in this repo). Two accounts
are **intentionally weak** so Kerberoast/Jenkins are solvable offline
(`grandline-lab/svc-mssql`, `grandline-lab/jenkins-admin`); everything else is
28 random characters.

```bash
aws secretsmanager list-secrets \
  --query "SecretList[?starts_with(Name,'grandline-lab/')].Name" --output text
aws secretsmanager get-secret-value \
  --secret-id grandline-lab/cp-student-local --query SecretString --output text
```
`terraform output secret_arns` lists them all.

## Re-pin your IP when it changes

```bash
cd terraform
terraform apply -var="my_home_ip=$(curl -s https://checkip.amazonaws.com)/32"
```
Only the RDP ingress rule changes.

## Teardown

```bash
cd terraform && terraform destroy
```
Removes everything — instances, VPC, security group, Lambda, budget, the S3
bucket (`force_destroy`), and all secrets (0-day recovery window). State is local
and fully rebuildable from these files, so nothing lingers to bill you.

## What is NOT in this repo

By design, to keep it safe and portable: no Terraform state, no real
`terraform.tfvars`, no plan files, no provider binaries, no Lambda zip (Terraform
builds it), no credentials or `.env` files, and no third-party offensive tools or
copyrighted course material. See `.gitignore`.

## Layout

```
terraform/   infra: VPC, subnet, SG, IAM, AMIs, instances, secrets, S3,
             SSM launcher doc, auto-stop Lambda, budget, outputs
  templates/ user_data bootstrap + SSM launcher YAML
  lambda/    autostop.py
ssm/         phase scripts (resume-across-reboot PowerShell) + lib/labcommon.ps1
inventory.csv   the host model (source of the Terraform hosts map)
LAB_BRIEF.md    full build brief for an AI agent (or a human)
AGENTS.md       safety rules for AI agents
README.md       this file
LICENSE         MIT
```
