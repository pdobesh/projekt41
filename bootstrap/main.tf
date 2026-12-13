data "aws_caller_identity" "current" {}

# Random suffix for the state bucket name. The name is not committed anywhere: the
# workflows read it from the repository variable TF_STATE_BUCKET. A name that is
# predictable from this public repository could be registered by someone else first.
resource "random_id" "state_bucket" {
  byte_length = 4
}

locals {
  account_id = data.aws_caller_identity.current.account_id

  oidc_host         = "token.actions.githubusercontent.com"
  oidc_provider_arn = "arn:aws:iam::${local.account_id}:oidc-provider/${local.oidc_host}"

  # New-format subject with numeric IDs, confirmed by the Phase 1 probe:
  # repo:<owner>@<owner-id>/<repo>@<repo-id>:<context>
  sub_prefix = "repo:${var.github_owner}@${var.github_owner_id}/${var.github_repo}@${var.github_repo_id}:"

  state_bucket_name = "${var.github_repo}-tfstate-${random_id.state_bucket.hex}"
  state_bucket_arn  = "arn:aws:s3:::${local.state_bucket_name}"
  state_object_arn  = "${local.state_bucket_arn}/${var.state_key}"
  lock_object_arn   = "${local.state_object_arn}.tflock"

  # Read access covers every <prefix>-* role and profile; write access only the node's.
  infra_role_arn    = "arn:aws:iam::${local.account_id}:role/${var.infra_name_prefix}-*"
  infra_profile_arn = "arn:aws:iam::${local.account_id}:instance-profile/${var.infra_name_prefix}-*"
  pipeline_role_arn = "arn:aws:iam::${local.account_id}:role/gha-*"

  node_role_name   = "${var.infra_name_prefix}-node"
  node_role_arn    = "arn:aws:iam::${local.account_id}:role/${local.node_role_name}"
  node_profile_arn = "arn:aws:iam::${local.account_id}:instance-profile/${local.node_role_name}"
}
