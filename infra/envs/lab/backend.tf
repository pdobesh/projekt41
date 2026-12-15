# Partial backend configuration: the state bucket's name is never committed. Pass it at
# init time:
#
#   CI (Phase 4):  terraform init -backend-config="bucket=$TF_STATE_BUCKET"
#                  (TF_STATE_BUCKET is a repository secret, masked in the run log)
#   locally:       see infra/README.md
#
# Without it, init asks for the bucket, or fails when input is disabled (TF_INPUT=0).
terraform {
  backend "s3" {
    key          = "envs/lab/terraform.tfstate"
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true
  }
}
