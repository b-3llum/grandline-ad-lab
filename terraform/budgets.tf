# ---------------------------------------------------------------------------
# Cost guardrail. One monthly cost budget; alerts fire as ACTUAL spend crosses
# $25, $50 and $75 (brief step 3 - create BEFORE launching instances; this is
# in the same apply, which is created before the instances boot in practice).
#
# Email: set budget_notification_emails in terraform.tfvars to receive alerts.
# Left empty by default so your address is never baked into code. With an empty
# list the budget still TRACKS spend (visible in the Billing console) but sends
# no email. Add your address to actually get alerted.
# ---------------------------------------------------------------------------

variable "budget_notification_emails" {
  description = "Emails to alert at the $25/$50/$75 thresholds. Empty = track only, no email."
  type        = list(string)
  default     = []
}

resource "aws_budgets_budget" "lab" {
  name         = "${var.project}-monthly"
  budget_type  = "COST"
  limit_amount = "100"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = length(var.budget_notification_emails) > 0 ? [25, 50, 75] : []
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "ABSOLUTE_VALUE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = var.budget_notification_emails
    }
  }
}
