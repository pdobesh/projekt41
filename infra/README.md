# infra

The lab itself, applied only by the pipeline (Phase 4 of `PLAN.md`), never locally.

| Path | What it holds |
|---|---|
| `modules/network/` | VPC `10.42.0.0/16`, one public subnet, internet gateway, route table, and the node's security group: no inbound rule, one inline outbound rule |
| `modules/k3s-node/` | Ubuntu 24.04 AMI from Canonical's SSM parameter, the IAM role and instance profile `lab-node`, and the instance under `count = node_enabled ? 1 : 0` |
| `envs/lab/` | Wires both modules; partial S3 backend; `lab.tfvars` keeps the node off and pins k3s |
| `trivy.tfvars` | Switches the node on for the Trivy scan only |

## What the code must respect

`gha-apply` allows only what this code does (see `bootstrap/README.md`):

- The node role and instance profile are named exactly `lab-node`, and the role gets only `AmazonSSMManagedInstanceCore`.
- The instance is `m7i-flex.large` with IMDSv2 required, hop limit 1, and an encrypted gp3 root volume of 30 GiB. It is created and destroyed, never changed in place.
- Security group rules are written inline in `aws_security_group`, never as separate rule resources (`ModifySecurityGroupRules` is denied), and there is no inbound rule.
- Everything carries the tag `Project = lab`: the reaper (`gha-cleanup`) can terminate only tagged instances. The tag `Repo` names this repository, because other projects may share the account.
- Nothing secret goes into `user_data` or the state: every pull request can read both.

## Run the checks locally

From the repository root, in PowerShell. In Windows PowerShell 5.1, quote arguments that contain a dot, such as `'-var-file=lab.tfvars'`; otherwise PowerShell splits them.

```powershell
terraform fmt -check -recursive infra

# Tests use a mocked provider: no AWS credentials needed.
terraform -chdir=infra/modules/network init
terraform -chdir=infra/modules/network test
terraform -chdir=infra/modules/k3s-node init
terraform -chdir=infra/modules/k3s-node test
```

Trivy, from the repository root so that `.trivyignore` applies (WSL or Linux):

```bash
trivy config --severity HIGH,CRITICAL --exit-code 1 --tf-vars infra/trivy.tfvars infra
```

Without `--tf-vars infra/trivy.tfvars`, Trivy evaluates `count = 0` and skips the instance, so its IMDS and encryption checks never run.

Plan against the account. The state bucket's name is never committed. The workflows get it from the repository secret `TF_STATE_BUCKET`, which cannot be read back; locally it comes from the bootstrap output, so this works only on the machine that holds `bootstrap/terraform.tfstate`. Later `terraform init` runs reuse it from `.terraform/` (gitignored).

```powershell
cd infra/envs/lab
$env:AWS_PROFILE = "default"   # claude-ro (read-only); the owner can use tf-admin
terraform init "-backend-config=bucket=$(terraform -chdir=../../bootstrap output -raw state_bucket_name)"
terraform validate
terraform plan '-var-file=lab.tfvars' -lock=false
```

`-lock=false` is needed only for a read-only identity, which cannot write the lock file. Expected result: the network and IAM resources, and no instance. Do not run `apply`: the first apply goes through the pipeline, so that the role permissions get tested.
