# ===========================================================================
# PASSWORDS & SECRETS
# ===========================================================================
# Two classes, both stored in Secrets Manager under ${project}/... and surfaced
# in outputs (as ARNs; read values with `aws secretsmanager get-secret-value`).
#
#   STRONG  - random_password, 28 chars. Every admin / DSRM / infra account,
#             and the cp-student box. These are the "hardened" creds.
#   WEAK    - deliberately crackable, drawn from a classic wordlist pattern.
#             ONLY the two target-service accounts whose learning objective is
#             to crack/abuse them (Kerberoastable SQL svc acct; Jenkins admin).
#             Keeping them explicit (not random) is what makes Kerberoast /
#             Jenkins-login solvable offline, which is the point of the lab.
# ===========================================================================

locals {
  strong_accounts = {
    "dsrm-wg-dc"         = "DSRM / Safe Mode password, wg-dc"
    "dsrm-cp-dc"         = "DSRM / Safe Mode password, cp-dc"
    "dsrm-wano-dc"       = "DSRM / Safe Mode password, wano-dc"
    "da-worldgov"        = "worldgov.local Domain/Enterprise Admin (Administrator)"
    "da-cipherpol"       = "cipherpol.worldgov.local Domain Admin (Administrator)"
    "da-wano"            = "wano.local Domain Admin (Administrator)"
    "localadmin-default" = "Local Administrator for member servers before domain join"
    "cp-student-local"   = "cp-student box local Administrator (STRONG, attacker box)"
    "cp-student-domain"  = "cipherpol studentuser - low-priv domain foothold (local admin + RDP on cp-student box)"
    "mssql-sa"           = "SQL Server 'sa' login (cp-mgmt and wano-sql)"
    "da-session-user"    = "cipherpol DA whose scheduled task runs on cp-mgmt"
  }

  # Deliberately weak, wordlist-crackable target creds.
  weak_accounts = {
    "svc-mssql"     = { user = "svcadmin", pw = "Password123!", note = "Kerberoastable cipherpol SQL service account (SPN set)" }
    "jenkins-admin" = { user = "admin", pw = "admin123", note = "Jenkins admin on cp-ci:8080" }
  }
}

resource "random_password" "strong" {
  for_each         = local.strong_accounts
  length           = 28
  special          = true
  override_special = "!@#$%^*-_=+"
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
}

resource "aws_secretsmanager_secret" "strong" {
  for_each                = local.strong_accounts
  name                    = "${var.project}/${each.key}"
  description             = each.value
  recovery_window_in_days = 0 # allow immediate re-create on destroy/apply cycles
  tags                    = { Name = "${var.project}-${each.key}" }
}

resource "aws_secretsmanager_secret_version" "strong" {
  for_each      = local.strong_accounts
  secret_id     = aws_secretsmanager_secret.strong[each.key].id
  secret_string = jsonencode({ password = random_password.strong[each.key].result })
}

resource "aws_secretsmanager_secret" "weak" {
  for_each                = local.weak_accounts
  name                    = "${var.project}/${each.key}"
  description             = "INTENTIONALLY WEAK (lab target): ${each.value.note}"
  recovery_window_in_days = 0
  tags                    = { Name = "${var.project}-${each.key}" }
}

resource "aws_secretsmanager_secret_version" "weak" {
  for_each  = local.weak_accounts
  secret_id = aws_secretsmanager_secret.weak[each.key].id
  secret_string = jsonencode({
    username = each.value.user
    password = each.value.pw
    note     = each.value.note
  })
}
