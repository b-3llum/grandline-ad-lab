![Grandline AD Lab](assets/banner.jpg)

# grandline-ad-lab

A deliberately vulnerable Active Directory lab you deploy into your own AWS account and hack for practice. Two forests, three domains, a forest trust, and a chain of classic misconfigurations -- from a Jenkins foothold all the way to Enterprise Admin.

Everything is infrastructure as code. Terraform builds the AWS side, PowerShell scripts (run over AWS SSM) build the Windows/AD side in small, resumable phases. Deploy it yourself or hand the repo to an AI coding agent.

> Hosts are named after *One Piece* (worldgov / cipherpol / wano). The attacks are the real thing.

## Before anything else

**This lab is broken on purpose.** Treat it as hostile.

- Deploy only into an AWS account you own that holds nothing important.
- RDP is locked to your IP only (a single /32, no default).
- Never open it to the internet. Never set 0.0.0.0/0. Never peer it into a real network.
- Only use these techniques against this lab or systems you're authorized to test.
- You own the risk -- your AWS bill, your account's safety, your actions. MIT license, no warranty.
- Not affiliated with or endorsed by Altered Security or any certification body. No course material or third-party tools are included.

If you're not on board with all of that, don't deploy it.

## The lab at a glance

| Host | IP | What it does |
|------|----|--------------|
| wg-dc | 172.16.1.10 | `worldgov.local` forest root DC |
| cp-dc | 172.16.2.10 | `cipherpol.worldgov.local` child DC + AD CS |
| cp-ci | 172.16.3.11 | Jenkins on :8080 (weak admin creds) |
| cp-adminsrv | 172.16.2.11 | AppLocker (bypassable) + unconstrained delegation |
| cp-mgmt | 172.16.2.12 | SQL 2019, Kerberoastable account, DB link, DA session |
| wano-dc | 172.16.4.10 | `wano.local` second forest + SQL |
| cp-student | 172.16.3.100 | **Your attacker box** (the only one you RDP to) |

A bidirectional forest trust links `worldgov.local` and `wano.local`. See
**[architecture.md](architecture.md)** for network, attack-path, and
misconfiguration diagrams.

## What you'll practice

Start on cp-student and work your way up:

1. Jenkins weak creds to a first shell
2. AppLocker bypass via a writable-path gap
3. Unconstrained delegation to capture a TGT
4. Kerberoasting a SQL service account
5. SQL xp_cmdshell + a linked-server hop across the forest trust into wano
6. Credential theft from a Domain Admin session left in memory
7. AD CS ESC3 certificate abuse
8. Child to parent to Enterprise Admin, plus the cross-forest branch

## What you need

- An AWS account you own (a throwaway / Free-plan account is ideal)
- A non-root IAM user to deploy with
- Terraform 1.6+, AWS CLI v2, and git
- An RDP client (built into Windows; Remmina or Microsoft Remote Desktop elsewhere)
- Your own offensive tools (PowerView, Rubeus, Certify, mimikatz, etc.) -- not included

## Quick start

```bash
git clone https://github.com/b-3llum/grandline-ad-lab.git
cd grandline-ad-lab/terraform

cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars -> set my_home_ip to your public IP/32

terraform init
terraform apply
```

Then build the AD side phase by phase. Full step-by-step instructions, phase verification checks, password retrieval, start/stop commands, and troubleshooting are all in **[DEPLOY.md](DEPLOY.md)**.

## What it costs

Tested on the AWS Free plan in us-east-1.

- **Running:** a few dollars a day while all boxes are on. Turn them off when you're done.
- **Stopped:** just the disks, roughly $2-3 per host per month. Public IPs are released when stopped.
- A nightly auto-stop Lambda powers everything down automatically so a forgotten lab won't drain your credits.
- `terraform destroy` removes everything. An idle lab-as-code costs nothing.

## Tear it down

```bash
cd terraform && terraform destroy
```

That removes everything -- instances, VPC, Lambda, budget, S3 bucket, secrets. Nothing is left to bill you.

## AI agent deployment

Point your coding agent (Claude Code, Cursor, Codex, Gemini CLI, etc.) at this repo and tell it to build the lab. Start it on [README_AI.md](README_AI.md), which has the safety rules and the full build brief.

## Repo layout

```
terraform/        AWS infrastructure (+ templates/ and lambda/)
ssm/              phase-by-phase PowerShell (+ lib/labcommon.ps1)
inventory.csv     host list that drives the Terraform host map
DEPLOY.md         full deployment walkthrough and commands
architecture.md   network, attack-path, and misconfiguration diagrams
README.md         this file
README_AI.md      guide for AI agents
LAB_BRIEF.md      detailed build spec
AGENTS.md         pointer that agent tools auto-discover
LICENSE           MIT
```
