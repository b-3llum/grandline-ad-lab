![Grandline AD Lab](assets/banner.jpg)

# grandline-ad-lab

A **deliberately vulnerable** Active Directory lab you deploy into your **own AWS
account** and hack for practice. Two forests, three domains, a forest trust, and
a chain of classic misconfigurations — from a Jenkins foothold all the way to
Enterprise Admin.

Everything is code: **Terraform** builds the AWS side, and **PowerShell run over
AWS SSM** builds the Windows/AD side in small, resumable steps. Deploy it
yourself by hand, or hand the repo to an AI agent.

> Hosts are named after *One Piece* (worldgov / cipherpol / wano). The attacks
> are the real thing.

---

## 🚨 Please read before you deploy

**This lab is broken on purpose.** Treat it as hostile and keep it private.

- ✅ Deploy **only** into an AWS account you own that holds nothing else important.
- ✅ RDP is locked to **your IP only** (`my_home_ip`, a `/32` with no default).
- ❌ **Never** open it to the internet. Never set `0.0.0.0/0`. Never peer it into a real network.
- ❌ Only use these techniques against **this lab** (or systems you're authorized to test).
- ⚖️ **You own the risk** — your AWS bill, your account's safety, your actions. MIT license, no warranty.
- 🧭 **Not affiliated** with, sponsored by, or endorsed by Altered Security or any
  certification body. No course material or third-party tools are included —
  bring your own.

If you're not on board with all of that, don't deploy it.

---

## What's in the lab

| Host | IP | Role |
|------|----|------|
| **wg-dc** | 172.16.1.10 | `worldgov.local` forest root DC |
| **cp-dc** | 172.16.2.10 | `cipherpol.worldgov.local` child DC + AD CS |
| **cp-ci** | 172.16.3.11 | Jenkins (weak admin) on :8080 |
| **cp-adminsrv** | 172.16.2.11 | AppLocker (bypassable) + unconstrained delegation |
| **cp-mgmt** | 172.16.2.12 | SQL 2019, Kerberoastable account, DB link, DA session |
| **wano-dc** | 172.16.4.10 | `wano.local` second forest + SQL |
| **cp-student** | 172.16.3.100 | **Your attacker box** (the only one you RDP to) |

A bidirectional **forest trust** links `worldgov.local` ⇄ `wano.local`.

## What you'll get to practice

Start on `cp-student` and work your way up:

1. **Jenkins** weak creds → run a command → first shell
2. **AppLocker bypass** via a writable-path gap
3. **Unconstrained delegation** → capture a TGT
4. **Kerberoasting** a SQL service account (crackable offline)
5. **SQL `xp_cmdshell` + a linked-server hop** across the forest trust into `wano`
6. **Credential theft** — a Domain Admin session left in memory
7. **AD CS ESC3** certificate abuse
8. **Child → parent → Enterprise Admin**, plus the cross-forest branch

---

## Before you start

You need:

- An **AWS account you own** (a throwaway / Free-plan account with credits is ideal)
- A **non-root IAM user** to deploy with
- **Terraform ≥ 1.6**, **AWS CLI v2**, and **git** installed
- Your AWS CLI **signed in** to that account — run `aws configure` (access keys)
  or `aws sso login` (IAM Identity Center), then confirm with
  `aws sts get-caller-identity`
- An **RDP client** for the attacker box (built into Windows; `Remmina` /
  Microsoft Remote Desktop elsewhere)
- Your own offensive tools (PowerView, Rubeus, Certify, mimikatz, …) — not included

### ⚠️ Check your vCPU quota first

The full lab is **7 instances ≈ 14 running vCPUs**. New AWS accounts are often
capped at **5–8**. Before deploying everything:

> Service Quotas → EC2 → **Running On-Demand Standard instances** (`L-1216C47A`)
> → request an increase to **16** and wait for approval (minutes to a day).

Tight on quota? You can bring the lab up in stages with `active_hosts` in
`terraform/variables.tf` (DCs first, the rest after the increase lands).

### 💸 What it costs

Tested on the **AWS Free plan in `us-east-1`**.

- **On:** a few dollars a day while all boxes run — so turn it off when you're done.
- **Off:** just the disks (~$2–3/host/month); public IPs are released when stopped.
- A **nightly auto-stop Lambda** powers everything down so a forgotten lab won't drain your credits.
- `terraform destroy` deletes it all — an idle lab-as-code costs nothing.

---

## Deploy it (by hand)

**1. Get the code and sign in to AWS**

```bash
git clone https://github.com/b-3llum/grandline-ad-lab.git
cd grandline-ad-lab

aws sts get-caller-identity   # must succeed, and the ARN must NOT end in :root
```

**2. Set your home IP**

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars → set my_home_ip to YOUR public IP:
#   curl -s https://checkip.amazonaws.com    # → put <that>/32
```

**3. Build the AWS side**

```bash
terraform init
terraform apply          # VPC, instances, secrets, SSM docs, auto-stop Lambda, budget
```

**4. Build the AD side, one phase at a time**

Run `terraform output phase_commands` — it prints the exact
`aws ssm send-command` lines with your real instance IDs. Each phase is safe to
re-run and resumes itself across the reboots. Run one, check its result, move on:

| # | Run | You should see |
|---|-----|----------------|
| 1 | `phase1_wg_dc.ps1` on wg-dc | `dcdiag` clean; the DC resolves its own name |
| 2 | `terraform apply -var="use_dc_dns=true"`, then `phase2_dns_forwarders.ps1` | hosts resolve `worldgov.local` |
| 3 | `phase3_cp_dc.ps1` on cp-dc | `nltest /domain_trusts` shows the parent-child trust |
| 4 | `phase4_wano_dc.ps1` on wano-dc | trust both ways; SQL running |
| 5 | `phase5_join_members.ps1` on cp-ci, cp-adminsrv, cp-mgmt | `Test-ComputerSecureChannel` = True |
| 6 | `phase6_misconfigs.ps1` on cp-dc, then the member boxes | the checks below pass |
| 7 | `phase7_cp-student.ps1` on cp-student | you can RDP in from your IP |
| 8 *(optional)* | the `phase8_*` scripts | time sync + a domain-user foothold on cp-student |

Watch a phase while it runs:

```bash
aws ssm list-command-invocations --command-id <id> --details --region <your-region>
# on the box: C:\lab\log\phaseN.log
```

<details>
<summary><b>Phase 6 — how to confirm each misconfiguration</b></summary>

- **Jenkins:** `http://172.16.3.11:8080` loads; the weak admin logs in; the `run-command` job runs `whoami`.
- **AppLocker:** `Get-AppLockerPolicy -Effective` on cp-adminsrv shows the Exe rules and the writable `%WINDIR%\Temp\*` gap.
- **Delegation:** `Get-ADComputer CPADMINSRV -Properties TrustedForDelegation` → `True`.
- **Kerberoast:** `setspn -Q MSSQLSvc/cp-mgmt.cipherpol.worldgov.local:1433` resolves to the service account.
- **DB link:** on cp-mgmt, `SELECT * FROM OPENQUERY(WANO_SQL, 'SELECT @@version')` reaches wano-sql.
- **ESC3:** your tooling finds the `ESC3-EnrollmentAgent` template, enrollable by Domain Users.
- **DA session:** on cp-mgmt, `DailyAdminTask` runs as a Domain Admin → DA creds in memory.

</details>

---

## Getting your passwords

Every password is generated by Terraform into **AWS Secrets Manager** under
`grandline-lab/…` (nothing is stored in this repo). Two are weak **on purpose**
so Kerberoast/Jenkins are solvable.

```bash
# list them
aws secretsmanager list-secrets \
  --query "SecretList[?starts_with(Name,'grandline-lab/')].Name" --output text

# read one (e.g. the attacker box local admin)
aws secretsmanager get-secret-value \
  --secret-id grandline-lab/cp-student-local --query SecretString --output text
```

## Turn the lab off and on (save money)

Stopped instances bill only for their disks, so **shut the lab down whenever you
step away** and start it back up when you return — no need to destroy and rebuild.
These act on everything tagged `project=grandline-lab`. Run them in a `bash`-style
shell (Git Bash or WSL on Windows):

```bash
# STOP everything
aws ec2 stop-instances --region us-east-1 --instance-ids $(aws ec2 describe-instances \
  --region us-east-1 --filters "Name=tag:project,Values=grandline-lab" \
  "Name=instance-state-name,Values=running" \
  --query "Reservations[].Instances[].InstanceId" --output text)

# START everything
aws ec2 start-instances --region us-east-1 --instance-ids $(aws ec2 describe-instances \
  --region us-east-1 --filters "Name=tag:project,Values=grandline-lab" \
  "Name=instance-state-name,Values=stopped" \
  --query "Reservations[].Instances[].InstanceId" --output text)

# CHECK state + public IPs
aws ec2 describe-instances --region us-east-1 \
  --filters "Name=tag:project,Values=grandline-lab" \
  --query "Reservations[].Instances[].{Name:Tags[?Key=='Name']|[0].Value,State:State.Name,PublicIP:PublicIpAddress}" \
  --output table
```

- Give the boxes **~3–5 min** after starting to boot and reconnect to SSM.
- **Public IPs change on every start** — re-check with the status command and RDP
  to the attacker box's new IP (your `/32` rule keeps working).
- A **nightly auto-stop Lambda** already powers the lab down for you; these are for
  stopping sooner or starting back up.
- **Tight on vCPU quota?** Start only the boxes you need by replacing the START
  filter's state line with
  `"Name=tag:Name,Values=cp-dc,cp-ci,cp-adminsrv,cp-student"` (the early-chain subset).

> **On Windows:** run these in **Git Bash or WSL**. PowerShell doesn't split the
> `$(...)` output into separate IDs, so the one-liners won't work as-is there.

## When your IP changes

```bash
cd terraform
terraform apply -var="my_home_ip=$(curl -s https://checkip.amazonaws.com)/32"
```

## Tear it all down

```bash
cd terraform && terraform destroy
```

Removes everything — instances, VPC, Lambda, budget, S3 bucket, and all secrets.
Nothing is left to bill you.

---

## Deploy it with an AI agent

Point your coding agent (Claude Code, Cursor, Codex, Gemini CLI, …) at this repo
and tell it to build the lab. Start it on **[`README_AI.md`](README_AI.md)** —
the agent-facing guide with the safety rules and the full build brief.

## Repo layout

```
terraform/        all the AWS infrastructure (+ templates/ and lambda/)
ssm/              the phase-by-phase PowerShell (+ lib/labcommon.ps1)
inventory.csv     the host list that drives the Terraform host map
README.md         this file (for humans)
README_AI.md      guide for AI agents
LAB_BRIEF.md      the full, detailed build brief
AGENTS.md         pointer that agent tools auto-discover
LICENSE           MIT
```

*Not included (by design): Terraform state, your real `terraform.tfvars`, plan
files, provider binaries, the Lambda zip, any credentials, and any third-party
tools or course material.*
