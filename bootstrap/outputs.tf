# The account ID, the state bucket name and the role ARNs, which contain the account ID,
# stay out of everything public (PLAN.md, Phase 4, decision (b)). As sensitive outputs they
# show as <sensitive> after an apply and in a plain terraform output, so the outputs no
# longer put them into a screenshot, a pasted log or the context of an AI assistant that
# reads the terminal. The progress lines of a plan or an apply still show resource IDs that
# contain them. terraform output -raw <name> still prints the value, for the pipes in
# github_settings_commands and the init command in infra/README.md.

output "state_bucket_name" {
  description = "State bucket for infra/. Store it as the repository secret TF_STATE_BUCKET (see github_settings_commands), never in a file or a repository variable."
  value       = aws_s3_bucket.state.bucket
  sensitive   = true
}

output "account_id" {
  description = "Store it as the repository secret ACCOUNT_ID (see github_settings_commands). The workflows build the role ARNs from it."
  value       = local.account_id
  sensitive   = true
}

output "role_arns" {
  description = "ARNs of the three pipeline roles. The workflows build them from the secret ACCOUNT_ID and the role name."
  value       = { for name, role in aws_iam_role.github : name => role.arn }
  sensitive   = true
}

output "node_role_name" {
  description = "The only name gha-apply may give the node's IAM role and instance profile. infra/modules/k3s-node must use it."
  value       = local.node_role_name
}

output "github_settings_commands" {
  description = "Commands that store what the workflows need in GitHub: the region as a repository variable, the account ID and the state bucket name as repository secrets, which GitHub masks in the public run log (PLAN.md, Phase 4). The secret values go through a pipe, never onto a command line. Print with terraform output -raw, then run the lines in this directory, in bash or PowerShell."
  value = format("%s\n", join("\n", [
    "gh variable set AWS_REGION --repo ${var.github_owner}/${var.github_repo} --body ${var.region}",
    "terraform output -raw account_id | gh secret set ACCOUNT_ID --repo ${var.github_owner}/${var.github_repo}",
    "terraform output -raw state_bucket_name | gh secret set TF_STATE_BUCKET --repo ${var.github_owner}/${var.github_repo}",
  ]))
}
