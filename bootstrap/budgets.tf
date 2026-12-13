# One monthly cost budget with an email alert per threshold (default 5, 10 and 25 USD).
# include_credit = false: on the AWS free plan, credits would net the cost to zero and
# no alert would ever fire. The budget tracks usage before credits.

resource "aws_budgets_budget" "monthly" {
  name         = "${var.github_repo}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(max(var.budget_alert_thresholds_usd...))
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_types {
    include_credit = false
    include_refund = false
  }

  dynamic "notification" {
    for_each = var.budget_alert_thresholds_usd

    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "ABSOLUTE_VALUE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [var.budget_email]
    }
  }
}
