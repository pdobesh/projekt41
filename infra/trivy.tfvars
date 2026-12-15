# For the Trivy scan only: trivy config --tf-vars infra/trivy.tfvars infra
# Trivy evaluates count. With node_enabled = false the instance does not exist for it, so
# its checks (IMDSv2, encrypted root volume) would silently not run. Never pass this file
# to terraform plan or apply.
node_enabled = true
