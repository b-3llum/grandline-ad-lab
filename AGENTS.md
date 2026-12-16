# AGENTS.md

AI agents working in this repo: read **[`README_AI.md`](README_AI.md)** — it's
the agent-facing guide (safety rules + build order). The full spec is in
[`LAB_BRIEF.md`](LAB_BRIEF.md); humans start at [`README.md`](README.md).

Non-negotiables (full list in `README_AI.md`):

- **Never** run as the AWS account root user (check `aws sts get-caller-identity`).
- **Never** widen RDP beyond `var.my_home_ip`; **never** `0.0.0.0/0`.
- This lab is deliberately vulnerable — build the misconfigurations as specified,
  keep it isolated in its own VPC, and never replicate them on real systems.
- Never hardcode or print secret values; Terraform generates them into AWS
  Secrets Manager.
