# bootstrap

Applied once by the owner, from the owner's machine, with the owner's own AWS login. It creates what the pipeline needs before the pipeline can run:

- the S3 bucket for the `infra/` state (versioning, SSE-S3, public access block, TLS-only policy);
- the IAM OIDC provider for GitHub Actions;
- the roles `gha-plan`, `gha-apply` and `gha-cleanup`, each trusted for one exact OIDC subject;
- one monthly AWS Budgets cost budget with email alerts.

Its own state stays local in `bootstrap/terraform.tfstate`. That file is gitignored; keep a copy outside the repository.

## Before the first apply

- AWS account ready as in Phase 0 of `PLAN.md`: no root access keys (root MFA is an accepted risk on the free plan, see Phase 0), MFA on the console sign-in, the write profile `tf-admin` for this apply.
- The EC2 vCPU quota for on-demand standard instances in `eu-north-1` is at least 2.
- Terraform matching `.terraform-version`.

## Apply

```powershell
cd bootstrap
Copy-Item terraform.tfvars.example terraform.tfvars   # then set budget_email
$env:AWS_PROFILE = "tf-admin"                          # the owner's write profile
aws sts get-caller-identity                            # check the account before anything else
terraform init
terraform test
terraform plan -out bootstrap.tfplan
terraform apply bootstrap.tfplan
```

From bash (WSL) the same steps work with `export AWS_PROFILE=tf-admin` and `cp` for the backup. The first `terraform init` on another operating system adds that platform's provider checksums to `.terraform.lock.hcl`; commit that change.

Then:

1. Confirm the verification email from AWS Budgets (the sender ends in `@aws.com`). Until the address is verified, the budget sends no alerts to it. An address already verified in this account gets no new email. The link is valid for 12 hours and opens the AWS console: sign in there with your usual console identity, not as root. To get a new link, open the budget in the Budgets console. Choose **Send Notification** if the address shows as Inactive, or **Resend verification** if it shows as Pending.
2. Store what the workflows need in GitHub: the region as a repository variable, the account ID and the state bucket name as repository secrets, because GitHub masks secrets in the public run log (PLAN.md, Phase 4). Print the commands, check them, then run the printed lines in this directory, in PowerShell or bash (use `-raw`: without it Terraform prints a quoted string that PowerShell would only echo). The secret values go from `terraform output` straight into `gh` through a pipe, so they never appear on a command line or in the shell history:

   ```powershell
   terraform output -raw github_settings_commands
   gh variable list --repo pdobesh/projekt41   # afterwards: AWS_REGION only
   gh secret list --repo pdobesh/projekt41     # afterwards: ACCOUNT_ID and TF_STATE_BUCKET
   ```

   Outputs live in the state. After a change to `outputs.tf`, run `terraform apply` again: it changes no resource, it only saves the new outputs. The outputs `account_id`, `state_bucket_name` and `role_arns` are sensitive: an apply and a plain `terraform output` show `<sensitive>`, and `terraform output -raw <name>` prints the value, for a pipe such as the ones above. The progress lines of a plan or an apply, such as `Refreshing state... [id=...]`, still show IDs that contain the bucket name or the account ID, so keep that output private.
3. Copy `terraform.tfstate` somewhere safe outside the repository.

## What the roles can do

| Role | Trusted OIDC subject | Can do |
|---|---|---|
| `gha-plan` | `pull_request`, `ref:refs/heads/main` | Read what `infra/` manages; read and lock the state |
| `gha-apply` | `environment:prod` | Change EC2 in one Region, manage the role and instance profile `lab-node`, write the state |
| `gha-cleanup` | `environment:cleanup` | Terminate instances tagged `Project = lab`, write the state (the reaper runs `terraform apply` with `node_enabled = false`) |

Guardrails on `gha-apply`, as explicit Deny statements:

- only the instance types in `allowed_instance_types` (default `m7i-flex.large`), only with IMDSv2 required and hop limit 1, no dedicated tenancy;
- only AMIs whose owner, as the condition key `ec2:Owner` reports it, is in `allowed_ami_owners`: by default `amazon`, which covers Canonical's Ubuntu AMIs, and Canonical's owner ID; so no paid Marketplace AMIs and no AMIs from other accounts;
- no standalone EBS volumes; the root volume only encrypted, at most `max_volume_size_gb` (default 30), no io1/io2, no IOPS or throughput above the gp3 baseline;
- no in-place change of an instance or volume (type, size, metadata options, stop): the node is always replaced;
- no inbound security group rules, and no in-place edit of any rule (`ModifySecurityGroupRules`), so egress rules are written inline in `aws_security_group`;
- no snapshots, images or exports of disks, and no sharing of them;
- no NAT gateway, Elastic IP, VPC endpoint, VPN, peering, Transit Gateway, route server, reservations, dedicated hosts, Spot requests or Spot fleets;
- no account-wide EC2 changes (EBS default encryption, block public access, serial console);
- no IAM users, access keys, policies or identity providers; no account, billing or budget changes;
- no change at all to the `gha-*` roles.

IAM write access covers one role and one instance profile, both named `lab-node` (output `node_role_name`). IAM cannot restrict the trust policy of a role being created, so the pipeline may not create any other role; `lab-node` is in the `infra/` state, where the weekly drift check would show a changed trust policy. The role can get only `AmazonSSMManagedInstanceCore` and can be passed only to EC2.

The comments in `iam_policies.tf` explain every broad statement.

## Accepted risks

Found by the `public-repo-security` review and accepted for a solo-owner lab:

- **The guardrails are a deny list.** `gha-apply` has `ec2:*` in one Region, and the Deny statements name the risky actions known today. An EC2 action they do not name is allowed, for example a new billed resource type. An allow-list of exact EC2 actions would be stricter; it is left for after Phase 3, when the actions Terraform really calls are known (CloudTrail).
- **Pull requests can read the state and `user_data`.** `gha-plan` is trusted for every pull request from a branch of this repository: it reads the `infra/` state and `ec2:Describe*`, which includes `user_data`. Rule: no secret ever goes into the state or into `user_data`. The k3s token is generated on the node; the kubeconfig is fetched over SSM and never stored.
- **AMIs with the owner alias `amazon`.** For such an AMI, `ec2:Owner` is `amazon`, not the owner's ID. Canonical's Ubuntu AMIs have that alias: their owner ID is `099720109477`, but the first `RunInstances` in Phase 5 was denied until `amazon` was allowed. So the guardrail cannot tell Canonical's AMIs from Amazon's own or from other verified providers'. Some of those carry an hourly licence fee, for example Windows. The instance type is still fixed, and Marketplace AMIs and AMIs from any other account are still denied. A tighter check might use the AMI's account, which the decoded authorization message showed as `099720109477`; it is untested.
- **Number of instances.** IAM cannot limit how many instances `gha-apply` starts. The limits are the EC2 vCPU quota, the 5/10/25 USD alerts and, while the account stays on the AWS free plan, the credit: the free plan does not charge beyond it.
- **Branch of `gha-apply` and `gha-cleanup`.** An environment job's `sub` has no branch, and AWS checks only `aud` and `sub` from the GitHub token. That only `main` reaches `prod` and `cleanup` is enforced by the GitHub environments' deployment-branch policies. A later option: customise the repository's OIDC `sub` template to include the ref, then confirm the new values with the Phase 1 probe, restored from the history (PLAN.md, Phase 7).
- **The lock file.** `gha-plan` can create and delete `<key>.tflock`, as the brief requires (state read and lock), so a same-repository pull request could hold or break the lock. Fork pull requests get no OIDC token.
- **The state object.** `gha-apply` and `gha-cleanup` can overwrite the state; both are limited to `main` through their environments. The bucket keeps old versions for 90 days.
- **Re-creating `lab-node`.** `gha-apply` can delete and re-create `lab-node` with any trust policy. The role can only ever hold `AmazonSSMManagedInstanceCore`, and the drift check shows the change.

## Tear down

The state bucket has `prevent_destroy`. To remove everything at the end of the lab, first destroy `infra/`, then remove the `lifecycle` block from `state_bucket.tf`, empty the bucket including all object versions, and run `terraform destroy`.
