# GitHub Actions logs in to AWS with a short-lived OIDC token. There are no AWS keys.
# Each role trusts exactly the "sub" values below, together with aud = sts.amazonaws.com.

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]

  lifecycle {
    postcondition {
      condition     = self.arn == local.oidc_provider_arn
      error_message = "The OIDC provider ARN differs from the one the trust policies are built from."
    }
  }
}

locals {
  # Exact subjects, no wildcards. An environment job gets the environment: form even on
  # main; that the environments accept only main is enforced by GitHub, not by AWS.
  trusted_subjects = {
    "gha-plan" = [
      "${local.sub_prefix}pull_request",
      "${local.sub_prefix}ref:refs/heads/main",
    ]
    "gha-apply"   = ["${local.sub_prefix}environment:prod"]
    "gha-cleanup" = ["${local.sub_prefix}environment:cleanup"]
  }

  role_descriptions = {
    "gha-plan"    = "GitHub Actions: read-only plan and drift check, state read and lock."
    "gha-apply"   = "GitHub Actions in environment prod: apply infra/ after the owner's approval."
    "gha-cleanup" = "GitHub Actions in environment cleanup: switch the node off. Cannot create anything."
  }
}

resource "aws_iam_role" "github" {
  for_each = local.trusted_subjects

  name                 = each.key
  description          = local.role_descriptions[each.key]
  max_session_duration = 3600

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "GitHubActionsOidc"
        Effect    = "Allow"
        Principal = { Federated = local.oidc_provider_arn }
        Action    = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${local.oidc_host}:aud" = "sts.amazonaws.com"
            "${local.oidc_host}:sub" = each.value
          }
        }
      },
    ]
  })

  depends_on = [aws_iam_openid_connect_provider.github]
}
