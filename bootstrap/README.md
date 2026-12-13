# bootstrap

Applied once by the owner, from the owner's machine, with the owner's own AWS login. It creates what the pipeline needs before the pipeline can run:

- the S3 bucket for the `infra/` state (versioning, SSE-S3, public access block, TLS-only policy);
- the IAM OIDC provider for GitHub Actions;
- the roles `gha-plan`, `gha-apply` and `gha-cleanup`, each trusted for one exact OIDC subject;
- one monthly AWS Budgets cost budget with email alerts.

Its own state stays local in `bootstrap/terraform.tfstate`. That file is gitignored; keep a copy outside the repository.

## Before the first apply

- AWS account ready as in Phase 0 of `PLAN.md`: MFA on the root user, no root access keys, an admin login through IAM Identity Center or an IAM user with MFA.
- The EC2 vCPU quota for on-demand standard instances in `eu-central-1` is at least 2.
- Terraform matching `.terraform-version`.

## Apply

```powershell
cd bootstrap
Copy-Item terraform.tfvars.example terraform.tfvars   # then set budget_email
$env:AWS_PROFILE = "lab-admin"                         # your own admin profile
aws sts get-caller-identity                            # check the account before anything else
terraform init
terraform test
terraform plan -out bootstrap.tfplan
terraform apply bootstrap.tfplan
```

Then:

1. Confirm the subscription email from AWS Budgets.
2. Store the outputs as repository variables. `terraform output github_variable_commands` prints the `gh variable set` commands; run them in PowerShell.
3. Copy `terraform.tfstate` somewhere safe outside the repository.

## What the roles can do

| Role | Trusted OIDC subject | Can do |
|---|---|---|
| `gha-plan` | `pull_request`, `ref:refs/heads/main` | Read what `infra/` manages; read and lock the state |
| `gha-apply` | `environment:prod` | Change EC2 in one Region, manage `lab-*` roles and instance profiles, write the state |
| `gha-cleanup` | `environment:cleanup` | Terminate instances tagged `Project = lab`, write the state |

Guardrails on `gha-apply`, as explicit Deny statements:

- only the instance types in `allowed_instance_types` (default `m7i-flex.large`);
- no EBS volume larger than `max_volume_size_gb` (default 30);
- no NAT gateway, Elastic IP, reservations, dedicated hosts or Spot fleets;
- no IAM users, access keys, policies or identity providers; no account, billing or budget changes;
- no change at all to the `gha-*` roles;
- `lab-*` roles can get only `AmazonSSMManagedInstanceCore`, and can be passed only to EC2.

The comments in `iam_policies.tf` explain every broad statement.

## Tear down

The state bucket has `prevent_destroy`. To remove everything at the end of the lab, first destroy `infra/`, then remove the `lifecycle` block from `state_bucket.tf`, empty the bucket including all object versions, and run `terraform destroy`.
