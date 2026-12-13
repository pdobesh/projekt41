output "state_bucket_name" {
  description = "State bucket for infra/. Store it as the repository variable TF_STATE_BUCKET, not in a file."
  value       = aws_s3_bucket.state.bucket
}

output "role_arns" {
  description = "ARNs of the three pipeline roles."
  value       = { for name, role in aws_iam_role.github : name => role.arn }
}

output "node_role_name" {
  description = "The only name gha-apply may give the node's IAM role and instance profile. infra/modules/k3s-node must use it."
  value       = local.node_role_name
}

output "github_variable_commands" {
  description = "Commands that store the outputs as GitHub repository variables (not secrets: none of them is a credential). Print with terraform output -raw: one plain command per line, ready to paste into PowerShell."
  value = format("%s\n", join("\n", [
    "gh variable set AWS_REGION --repo ${var.github_owner}/${var.github_repo} --body ${var.region}",
    "gh variable set TF_STATE_BUCKET --repo ${var.github_owner}/${var.github_repo} --body ${aws_s3_bucket.state.bucket}",
    "gh variable set ROLE_PLAN_ARN --repo ${var.github_owner}/${var.github_repo} --body ${aws_iam_role.github["gha-plan"].arn}",
    "gh variable set ROLE_APPLY_ARN --repo ${var.github_owner}/${var.github_repo} --body ${aws_iam_role.github["gha-apply"].arn}",
    "gh variable set ROLE_CLEANUP_ARN --repo ${var.github_owner}/${var.github_repo} --body ${aws_iam_role.github["gha-cleanup"].arn}",
  ]))
}
