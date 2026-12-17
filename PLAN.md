# Plan: Brief 1 — Platform without keys

Terraform-managed AWS base + GitHub Actions pipeline that authenticates with OIDC (no AWS keys anywhere),
plans on pull requests, applies only after approval, and runs one k3s node that can be switched on and off.

Status: Phase 2 (bootstrap) applied on 2026-12-14; its checkpoint passed on 2026-12-15. Phase 3 (infra code, tests, local plan) passed its checkpoint on 2026-12-15. Phase 4 (pipeline and first apply) passed its checkpoint on 2026-12-15. Phase 5 (session on/off and SSM access) passed its checkpoint on 2026-12-15. Phase 6 (reaper and drift) passed its checkpoint on 2026-12-15. Phase 7 (hardening, documentation, acceptance) was done on 2026-12-16: every item of the acceptance list (section 8) passed. The required status check `gate` followed the same day (Phase 7). On 2026-12-17 the owner reported the understanding check (section 9) as done. Working folder: `C:\pokusy\projekt41`.

Repository: https://github.com/pdobesh/projekt41 (public, created 2026-12-13 14:35 UTC, default branch `main`).

| Field | Value |
|---|---|
| Owner / owner ID | `pdobesh` / `354404008` |
| Repository / repository ID | `projekt41` / `1495127247` |
| OIDC `sub` prefix (new format, repo created after 2026-07-15) | `repo:pdobesh@354404008/projekt41@1495127247:` |

The prefix was confirmed by the Phase 1 probe on 2026-12-13 for all four cases (`pull_request`, `ref:refs/heads/main`, `environment:prod`, `environment:cleanup`), with `aud = sts.amazonaws.com`. The observed values and run links are in `docs/learning-log.md`. Build the trust policies from those values.

The repository was deleted and created again on 2026-12-13, so its ID changed. A merge commit made by GitHub had put the owner's account email into the public history. Since then the account keeps its email private and the ruleset allows only rebase merges, which keep each commit's own (noreply) author. This is also why the new-format `sub` matters: the old repository's name is reused, but its ID is not, so a trust policy built for the old ID would reject the new repository.

---

## 0. Target picture

```
GitHub (public repo)                              AWS account (free plan, eu-north-1)
┌──────────────────────────────┐                  ┌────────────────────────────────────┐
│ PR  ──► terraform.yml        │   OIDC token     │ IAM OIDC provider                  │
│         fmt/validate/test    │ ───────────────► │   role gha-plan     (read + lock)  │
│         trivy / plan comment │  sub+aud checked │   role gha-apply    (env prod)     │
│ main ─► plan ─► [approve] ─► │                  │   role gha-cleanup  (env cleanup)  │
│         apply (env prod)     │                  │                                    │
│ manual  session.yml on/off   │                  │ S3 state bucket (versioned, SSE,   │
│ nightly reaper.yml  off      │                  │   TLS-only, .tflock locking)       │
│ weekly  drift.yml   issue    │                  │ VPC / public subnet / IGW / SG(no  │
└──────────────────────────────┘                  │   inbound) / EC2 m7i-flex.large    │
                                                  │   k3s, SSM only, count 0|1         │
Owner laptop ── SSM port-forward 6443 ──► k3s     │ Budgets 5 / 10 / 25 USD            │
                                                  └────────────────────────────────────┘
```

Nothing listens on the internet. The only way in is AWS Systems Manager (SSM) Session Manager.

---

## 1. Decisions fixed up front

| Topic | Decision | Why |
|---|---|---|
| Region | `eu-north-1` (Stockholm). Every EC2 and SSM permission is limited to eu-north-1, either by the condition `aws:RequestedRegion` or by the Region in the resource ARN (IAM, the S3 state bucket, Budgets and STS are not limited by Region). | The owner's account and CLI profiles already use it, `m7i-flex.large` is offered there and slightly cheaper than in Frankfurt; one region keeps the blast radius and the policies small. Changed from eu-central-1 on 2026-12-13, before the first bootstrap apply. |
| Terraform | Pin one exact 1.x version in `.terraform-version` and in `setup-terraform`. `required_version = ">= 1.11"` (first GA of `use_lockfile`). | A saved plan can only be applied by the same Terraform version. |
| AWS provider | `~> 6.0`, lock file `.terraform.lock.hcl` committed. | Reproducible CI. |
| State | One bucket, key `envs/lab/terraform.tfstate`, `use_lockfile = true`, no DynamoDB. `bootstrap/` keeps **local** state, gitignored, backed up by the owner. | DynamoDB locking is deprecated. Bootstrap state in the bucket it creates is a chicken-and-egg problem not worth solving for one owner. |
| Naming / tags | Prefix `lab-`. Tags `Project=lab`, `Environment=lab`, `ManagedBy=terraform`, and since 2026-12-17 `Repo`, the repository that manages the resource. | IAM conditions on `ec2:ResourceTag/Project` and on `lab-*` ARNs. |
| OS / AMI | Ubuntu 24.04 LTS, `data "aws_ssm_parameter"` on `/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id`. | Public parameter, no hard-coded AMI ID, SSM agent preinstalled. |
| k3s | Pinned `INSTALL_K3S_VERSION` (pick the current stable at implementation time), `--disable traefik --disable servicelb`. | Reproducible; ingress and LB are out of scope. |
| Node default | `node_enabled = false` in `infra/envs/lab`. Only `session.yml start` passes `true`. | The reaper and every apply from `main` leave the node off. Nothing runs by accident. |
| On/off semantics | `count = 0|1` on `aws_instance` → terminate / recreate. Each session is a fresh install (~3 min). | Matches the brief; no volume cost while off; clean lab every time. |
| Public IP | Auto-assigned public IPv4 (no Elastic IP), egress only, no NAT gateway. | NAT ≈ 35 USD/month; an EIP bills while unattached. |
| Approval gate | GitHub environment `prod` with required reviewer = owner. Apply uses the plan file produced on `main`, uploaded as an artifact. | The approver sees exactly what will be applied. |

---

## 2. Prerequisites and owner-only tasks

The AI never does these. Tick them off before Phase 2.

### AWS
- [x] New AWS account on the **free plan** (accounts since 15 Jul 2025: 100 USD credit at sign-up, up to 200 USD, expires after 6 months or when credits are gone, then the account closes unless upgraded). This lab must finish inside that window. *Checked 2026-12-13: plan active, the window ends in May 2027.*
- [x] Root user: no access keys. *Checked 2026-12-13.* Root MFA is an **accepted risk** (owner's decision, 2026-12-13). On this free plan account the root user cannot open IAM *Security credentials*: the console redirects to *Complete your account setup* while the sign-up registration (payment method, identity verification) is incomplete, and the owner keeps the free plan. The risk: whoever learns the root password, or controls the root mailbox and resets the password, takes over the whole account. Compensating controls: no root access keys (checked); a strong unique root password kept in a password manager and two-step verification on the mailbox of the root email address (both confirmed by the owner on 2026-12-13; neither can be checked from the account). Revisit when the account leaves the free plan or AWS offers MFA registration at root sign-in.
- [x] Daily console sign-in through AWS Builder ID with MFA. It lands in the AWS-managed role `AccountFullAccessRole`, which has full access to the account. *Checked 2026-12-13: a fresh sign-in in a private browser window asked for the MFA code. A sign-in that reuses an open Builder ID session asks for nothing, so test in a private window.*
- [x] Two IAM users for the CLI: `tf-admin` (the owner's write access, used for the bootstrap apply) and `claude-ro` (AWS managed `ReadOnlyAccess`, the only identity Claude uses to inspect the account). Their access keys live only in `~/.aws/credentials`, never in the repository. Deactivate them when the lab is finished.
- [x] Check `m7i-flex.large` is launchable on this account: `aws ec2 describe-instance-types --filters Name=free-tier-eligible,Values=true --region eu-north-1`. It is on the free-tier list for new accounts. *Checked 2026-12-13: free-tier eligible and offered in all three eu-north-1 Availability Zones.*
- [x] Service Quotas: "Running On-Demand Standard (A, C, D, H, I, M, R, T, Z) instances" ≥ 2 vCPU in eu-north-1. Request an increase early if lower. *Checked 2026-12-13: 16 vCPU.*
- [x] Email address for budget alerts. It is set only in the gitignored `bootstrap/terraform.tfvars` and was verified on 2026-12-15 (Phase 2).

### GitHub
- [x] Create the **public** repository (private repos on the free plan do not get environment protection rules). Done 2026-12-13.
- [x] Install Git for Windows. Done 2026-12-13 (per-user install, `%LOCALAPPDATA%\Programs\Git`). This repository commits with the GitHub noreply address set in the local git config.
- [x] Add the `workflow` scope to the `gh` token: `gh auth refresh -h github.com -s workflow`. Without it, pushing files under `.github/workflows/` over HTTPS is rejected. *Checked 2026-12-15 on the Windows `gh` token; the WSL `gh` token had it on 2026-12-14.*
- [x] GitHub account keeps its email private and blocks command-line pushes that expose it (2026-12-13).
- [x] Ruleset `main-protection` on the default branch (2026-12-13): pull request required with 0 approvals (a solo owner cannot approve their own pull request), merge method rebase only, no force push, no deletion, no bypass. Direct pushes to `main` are rejected. Since 2026-12-16 it also requires the status check `gate` (next item).
- [x] Add the required status check `terraform / plan` to the ruleset after its first green run in Phase 4. Requiring a check that does not exist yet would block every merge. The same applies later: `terraform.yml` runs only for changes under its trigger paths, so a pull request that touches nothing there never reports the check, and a required check that never reports blocks the merge. Decide how to handle that when adding it. *Done 2026-12-16: every pull request runs `terraform.yml`, and since 13:44 UTC the ruleset requires its job `gate`, not `plan`, from the source GitHub Actions. Claude set it at the owner's request (Phase 7, Required check).*
- [x] Environments (2026-12-13): `prod` with required reviewer `pdobesh`, self-review allowed, wait timer 0; `cleanup` with no reviewers (the reaper runs unattended). Both accept deployments only from branch `main`, so no other branch can get a token for `gha-apply` or `gha-cleanup`. Since 2026-12-15 admins cannot bypass the rules of `prod`; `cleanup` still lets them.
- [x] Fork pull requests from all external contributors need approval before workflows run (2026-12-13).
- [x] Default `GITHUB_TOKEN` permissions are read-only and Actions cannot approve pull requests (GitHub default, checked 2026-12-13).
- [x] Allowed actions (2026-12-15): GitHub-owned actions plus `hashicorp/setup-terraform` and `aws-actions/configure-aws-credentials`. Actions from other verified creators are not allowed. Every action must be pinned to a full-length commit SHA; a workflow that pins an action to a tag fails to run.
- [x] Repository cleanup (2026-12-16, by Claude at the owner's request): the seven merged branches were deleted, and GitHub now deletes a pull request's branch after its merge (`delete_branch_on_merge`). Wiki and Projects are off. Dependabot security updates are on; its alerts were on already.

### Local tools
- [x] Terraform (pinned version), AWS CLI v2, Session Manager plugin, kubectl, `gh`, optionally `trivy` and `tflint`. *Checked 2026-12-15 in WSL (`Ubuntu-24.04`), where the owner works: Terraform 1.17.1 (CI installs the pin 1.17.3 from `.terraform-version`; `required_version` accepts both), AWS CLI 2.39.6, Session Manager plugin 1.2.896.0, kubectl v1.37.3, `gh` and Trivy 0.76.1; no tflint. Windows has Terraform 1.17.0, the AWS CLI and `gh`, but neither the plugin nor kubectl.*

---

## 3. Repository layout

```
.
├── .github/workflows/
│   ├── terraform.yml        # PR: fmt/validate/test/trivy/plan+comment · main: plan → approve → apply
│   ├── session.yml          # manual start/stop of the node (env prod)
│   ├── reaper.yml           # nightly node_enabled=false (env cleanup)
│   └── drift.yml            # weekly refresh-only plan, opens an issue on drift
├── bootstrap/               # owner applies once, local state
│   ├── main.tf  providers.tf  variables.tf  outputs.tf
│   ├── state_bucket.tf      # S3 bucket + versioning + SSE-S3 + PAB + TLS-only policy
│   ├── oidc.tf              # IAM OIDC provider for token.actions.githubusercontent.com
│   ├── role_plan.tf  role_apply.tf  role_cleanup.tf
│   └── budgets.tf
├── infra/
│   ├── README.md            # what the code must respect; how to run the checks locally
│   ├── trivy.tfvars         # node_enabled = true, for the Trivy scan only
│   ├── modules/
│   │   ├── network/         # VPC, public subnet, IGW, route table, SG (ingress = [])
│   │   │   └── tests/network.tftest.hcl
│   │   └── k3s-node/        # EC2, IMDSv2, instance profile, user_data, count = node_enabled ? 1 : 0
│   │       ├── user_data.sh.tftpl
│   │       └── tests/k3s_node.tftest.hcl
│   └── envs/lab/
│       ├── backend.tf       # s3 backend, use_lockfile = true; bucket passed at init
│       ├── versions.tf  main.tf  variables.tf  outputs.tf  (output: instance_id)
│       └── lab.tfvars
├── docs/
│   ├── access.md            # SSM port forwarding to 6443, kubeconfig handling
│   ├── learning-log.md
│   └── adr/
│       ├── 0001-k3s-not-eks.md
│       └── 0002-oidc-roles.md
├── .trivyignore             # every suppressed finding has a one-line justification
├── .gitignore               # .terraform/, *.tfstate*, *.tfplan, kubeconfig*, k3s.yaml
├── .terraform-version
├── PLAN.md
└── README.md
```

---

## 4. Phases

Each phase ends with a checkpoint that must pass before the next one starts.

### Phase 0 — Prerequisites (owner, ~1 evening)
Everything in section 2. Record the account ID, region, and the GitHub `owner/repo` in `bootstrap/terraform.tfvars` (gitignored) and in `bootstrap/variables.tf` defaults where not sensitive.

**Checkpoint:** `aws sts get-caller-identity` returns `user/tf-admin` with the owner's write profile and `user/claude-ro` with the read-only one; the repo exists with both environments.

### Phase 1 — Repository skeleton (done 2026-12-13)
- `.gitignore`, `.terraform-version`, `README.md` (one paragraph + link to this plan), `docs/learning-log.md`, ADR files 0001 and 0002 as drafts.
- `.github/workflows/oidc-claims.yml`: runs on a pull request that changes it and on `workflow_dispatch`. It requests the token with `curl` (no third-party action), masks it at once, decodes the **payload only**, and prints `sub`, `aud`, `iss`, `repository`, `repository_id`, `repository_owner`, `repository_owner_id`, `ref`, `environment`, `event_name`, `job_workflow_ref`. A matrix job runs the same in `environment: prod` and `environment: cleanup`, only on `main`. Never prints the raw token.
- Kept as a debugging tool until Phase 7, which deleted it (the owner's decision). Phase 7 says how to restore it.

**Checkpoint:** the probe run shows the real `sub` values. Expected for a repository created after 15 Jul 2026:
`repo:OWNER@<owner-id>/REPO@<repo-id>:pull_request`, `...:ref:refs/heads/main`, `...:environment:prod`, `...:environment:cleanup`; `aud = sts.amazonaws.com`.
Write the OIDC `sub` entry into `docs/learning-log.md` now, while it is fresh.
Passed on 2026-12-13: all four values observed exactly as expected; the learning-log entry is written.

### Phase 2 — Bootstrap (owner applies locally)
Files in `bootstrap/`:
- **State bucket**: `aws_s3_bucket`, `aws_s3_bucket_versioning` (Enabled), `aws_s3_bucket_server_side_encryption_configuration` (AES256), `aws_s3_bucket_public_access_block` (all four true), bucket policy with `Deny` when `aws:SecureTransport = false`. Optional lifecycle: expire noncurrent versions after 90 days.
- **OIDC provider**: `aws_iam_openid_connect_provider` url `https://token.actions.githubusercontent.com`, client_id_list `["sts.amazonaws.com"]`. (Thumbprint is no longer validated by AWS for this provider, but the argument is still required by the resource — use the documented GitHub thumbprint.)
- **Three roles** — see section 5. Trust policies are built from the `sub` values captured in Phase 1, using `StringEquals` on `aud` and `StringLike` on `sub`. Session duration 1 h.
- **Budget**: one `aws_budgets_budget` (COST, MONTHLY, limit 25 USD) with three `notification` blocks, `threshold_type = "ABSOLUTE_VALUE"`, thresholds 5 / 10 / 25, `comparison_operator = GREATER_THAN`, `notification_type = ACTUAL`, email subscriber. Set `cost_types { include_credit = false }` so the budget tracks gross usage; otherwise credits net the cost to zero and nothing ever fires. One budget with three notifications stays inside the two free budgets.
- Outputs: bucket name, three role ARNs → copy into repository **variables** (not secrets): `AWS_ACCOUNT_ID`, `AWS_REGION`, `TF_STATE_BUCKET`, `ROLE_PLAN_ARN`, `ROLE_APPLY_ARN`, `ROLE_CLEANUP_ARN`. Role ARNs are not secrets.

**Checkpoint:** `terraform apply` in `bootstrap/` succeeds; bucket policy denies plain HTTP (`aws s3api get-bucket-policy`); budget shows in the console; confirmation email accepted; `bootstrap/terraform.tfstate` exists locally, is gitignored, and has a backup copy outside the repo.

**Implementation (code written 2026-12-13, applied 2026-12-14):**
- The bucket name is `projekt41-tfstate-<random hex>`. It is never committed; workflows read it from `TF_STATE_BUCKET`, a repository variable until Phase 4 and a repository secret since (Phase 4, decision (b)). A name predictable from this public repository could be registered by someone else first. The bucket has `prevent_destroy`, a TLS 1.2 minimum next to the TLS-only rule, and ownership controls `BucketOwnerEnforced`.
- Trust policies match `sub` with `StringEquals` against the four values confirmed in Phase 1, not `StringLike`.
- `gha-apply` has explicit Deny guardrails: only `m7i-flex.large` with IMDSv2 required, hop limit 1 and default tenancy, only from Canonical AMIs (since Phase 5: `ec2:Owner` is `amazon` or Canonical's ID, because EC2 reports `amazon` for Canonical's Ubuntu AMIs); no standalone volumes, the root volume encrypted, up to 30 GiB, gp3 baseline performance; no in-place change of an instance or volume (`ModifyInstanceAttribute`, `ModifyInstanceMetadataOptions`, `ModifyVolume`, `StopInstances`), because the EC2 reference does not say whether those actions' condition keys carry the new value; no inbound security group rules; no snapshots, images or exports; no NAT gateway, Elastic IP, endpoints, VPN, peering, reservations, dedicated hosts or Spot; no IAM users, keys, policies or identity providers; no change to any `gha-*` role. The full list with reasons is in `bootstrap/README.md`.
- IAM write access is limited to the role and instance profile `lab-node`, not `lab-*`: IAM cannot restrict the trust policy of a role being created, so the pipeline may create only a role that is in the `infra/` state and watched by the drift check. No `iam:UpdateAssumeRolePolicy`.
- `gha-cleanup` may terminate only instances tagged `Project = lab`; an explicit Deny blocks every create, start and pass action. It writes the state, because the reaper runs `terraform apply`.
- `bootstrap/tests/bootstrap.tftest.hcl` runs in plan mode with mocked providers (no AWS credentials) and checks the trust policies, the least-privilege rules, the guardrails, the IAM size limit of the inline policies, the bucket settings and the budget. The owner runs `terraform test` before the first apply.
- Reviewed twice by the `public-repo-security` agent. Fixed: trust policy of `lab-*` roles, missing EC2 guardrails (ingress, IMDS, encryption, in-place changes, tenancy, AMI owner, standalone volumes, more network costs). Accepted, with reasons in `bootstrap/README.md` ("Accepted risks"): the guardrails are a deny list on top of `ec2:*` (an allow-list after Phase 3), pull requests can read the state and `user_data` (so no secrets there, ever), instance count, branch check left to GitHub environments, lock file writable by `gha-plan`, state writable by `gha-apply` and `gha-cleanup`.
- No `thumbprint_list`: AWS provider 6 makes it optional, and AWS does not validate the thumbprint for this provider.
- Five repository variables, printed by the output `github_variable_commands`: `AWS_REGION`, `TF_STATE_BUCKET`, `ROLE_PLAN_ARN`, `ROLE_APPLY_ARN`, `ROLE_CLEANUP_ARN`. No `AWS_ACCOUNT_ID` variable: a variable prints unmasked in the public run log (Phase 4, *Public outputs*). Phase 4 replaced them (decision (b)) with the variable `AWS_REGION` and the secrets `ACCOUNT_ID` and `TF_STATE_BUCKET`, printed by the output `github_settings_commands`, which replaced `github_variable_commands`.
- How to apply: `bootstrap/README.md`.

**Applied 2026-12-14** by the owner with `tf-admin`, from WSL (Terraform 1.17.1): 22 resources added. Checked read-only with `claude-ro` the same day:
- [x] The bucket policy denies plain HTTP (`aws:SecureTransport = false`) and TLS below 1.2. Versioning, AES256, the public access block (all four settings), `BucketOwnerEnforced` and the lifecycle rule are in place. The bucket is in eu-north-1 and still empty.
- [x] The OIDC provider has the client ID `sts.amazonaws.com`. Each role trusts exactly its `sub` values with `aud = sts.amazonaws.com`, has a 1 h session limit, its inline policies and no managed policy.
- [x] The budget `projekt41-monthly`: 25 USD a month, credits and refunds excluded, alerts at 5, 10 and 25 USD to one email address.
- [x] Confirmation email accepted on 2026-12-15: AWS User Notifications shows the address as `active`. AWS Budgets sends no alerts to an address until it is verified. A verification link is valid for 12 hours, and the links sent during the apply had expired. The owner therefore requested a new link from the budget's page in the Budgets console. The link opens the AWS console: sign in there through AWS Builder ID, not as root, because root has no MFA (Phase 0).
- [x] `bootstrap/terraform.tfstate` exists locally, is gitignored, and has an identical copy outside the repository.
- [x] The five repository variables are set (2026-12-15), and their values match the bootstrap outputs. Checked with `gh api`, comparing the values without printing them. There are no environment variables and no secrets.

### Phase 3 — Terraform modules, environment, tests (local plan first)
**`infra/modules/network`**
- `aws_vpc` (10.42.0.0/16, DNS hostnames on), one `aws_subnet` (public, `map_public_ip_on_launch = true`), `aws_internet_gateway`, `aws_route_table` + default route + association.
- `aws_security_group` with **`ingress = []` written explicitly** and one inline `egress` block (all traffic). Not `aws_vpc_security_group_egress_rule`: its in-place updates call `ModifySecurityGroupRules`, which `gha-apply` is denied. The explicit empty list makes the value known at plan time, so the test can assert on it; without it the attribute is unknown and the assertion errors.
- Outputs: `vpc_id`, `subnet_id`, `security_group_id`.

**`infra/modules/k3s-node`**
- `data "aws_ssm_parameter" "ubuntu"` (public parameter above).
- `aws_iam_role` (trust `ec2.amazonaws.com`) + `aws_iam_role_policy_attachment` to `arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore` + `aws_iam_instance_profile`, role and profile both named exactly `lab-node` (the only name `gha-apply` may write). Not under `count`: they cost nothing and stay in state, so the weekly drift check watches the trust policy.
- The node is only created and destroyed, never changed in place: `gha-apply` is denied `ModifyInstanceAttribute`, `ModifyInstanceMetadataOptions`, `ModifyVolume` and `StopInstances`. If the first apply fails on one of these, check which attribute the provider tried to change after `RunInstances`.
- `aws_instance.this` with `count = var.node_enabled ? 1 : 0`, `instance_type = "m7i-flex.large"`, `root_block_device { volume_type = "gp3", volume_size = 30, encrypted = true, delete_on_termination = true }`, `metadata_options { http_endpoint = "enabled", http_tokens = "required", http_put_response_hop_limit = 1 }`, `user_data_replace_on_change = true`, `user_data = templatefile("user_data.sh.tftpl", { k3s_version = var.k3s_version })`.
- `user_data.sh.tftpl`: `curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=${k3s_version} sh -s - server --disable traefik --disable servicelb --write-kubeconfig-mode 0644`. Nothing else.
- Variables: `node_enabled` (bool), `k3s_version` (string, pinned default), `subnet_id`, `security_group_id`, `tags`.
- Outputs: `instance_id = try(aws_instance.this[0].id, null)`.

**`infra/envs/lab`**
- `backend.tf`: `bucket`, `key = "envs/lab/terraform.tfstate"`, `region`, `encrypt = true`, `use_lockfile = true`.
- Wires both modules, `output "instance_id"`.
- `lab.tfvars`: `node_enabled = false`, `k3s_version = "..."`.

**Tests (`command = plan`)** — use `mock_provider "aws" {}` with `override_data` for the SSM parameter, so tests need no AWS credentials and run before `plan` in the pipeline:
- `network.tftest.hcl`: `length(aws_security_group.this.ingress) == 0`.
- `k3s_node.tftest.hcl` with `variables { node_enabled = true }`:
  `aws_instance.this[0].metadata_options[0].http_tokens == "required"`,
  `aws_instance.this[0].metadata_options[0].http_put_response_hop_limit == 1`,
  `aws_instance.this[0].root_block_device[0].encrypted == true`,
  `aws_instance.this[0].root_block_device[0].volume_type == "gp3"`.
- Optional negative test: `node_enabled = false` → `length(aws_instance.this) == 0`.

**Checkpoint:** locally with `tf-admin` (or `claude-ro` with `-lock=false`, since a read-only user cannot write the lock file): `terraform fmt -check`, `validate`, `test` (≥ 3 assertions pass), `trivy config infra` (HIGH/CRITICAL clean or justified in `.trivyignore`), `terraform plan -var-file=lab.tfvars` shows VPC + networking + IAM, **zero instances**. Do **not** apply locally — the first apply goes through the pipeline so the role permissions get tested.

**Implementation (2026-12-15).** What differs from the list above, and why:
- **Partial backend configuration.** `backend.tf` has no `bucket`: the bucket name is never committed. `terraform init` gets it with `-backend-config="bucket=..."`, in CI from the repository secret `TF_STATE_BUCKET` and locally from the bootstrap output `state_bucket_name` (commands in `infra/README.md`). Until Phase 4 it was a repository variable, read locally with `gh variable get`; a secret cannot be read back. Later `init` runs reuse it from `.terraform/`, which is gitignored. `.gitignore` also covers `*.tfbackend`, so a settings file holding the name cannot be committed by mistake.
- **Tags on each resource, no provider `default_tags`.** In a plan with a mocked provider `tags_all` stays unknown, so only explicit `tags` can be tested. The k3s-node module rejects tags without `Project`, because the reaper can terminate only tagged instances. The root volume gets the same tags through `volume_tags`.
- **k3s `v1.37.3+k3s1`**, the stable channel on 2026-12-15, pinned in `lab.tfvars` only (the module variable has no default, so a bump is one line). The installer comes from the same release tag (`raw.githubusercontent.com/k3s-io/k3s/<tag>/install.sh`) instead of `get.k3s.io`, which always serves the newest script; it checks the binary against the release's sha256 file. `user_data` runs under `bash` with `set -euo pipefail`, so a failed download fails cloud-init visibly. `--write-kubeconfig-mode 0644` is left out: the kubeconfig stays readable by root only, and Phase 5 reads it with `sudo` anyway.
- `lifecycle { ignore_changes = [ami] }`: a newer Ubuntu AMI is used from the next session on and never replaces a running node.
- The network module's `subnet_id` output depends on the default route and its association, so the node cannot boot, and run its one-time k3s install, before the subnet reaches the internet.
- Variable `name_prefix` (default `lab`, may not start with `gha`), like `infra_name_prefix` in `bootstrap/`; the role and instance profile are `<prefix>-node`, so `lab-node`.
- Lock files are committed in `envs/lab` and in both module directories, because the tests run there as root modules. AWS provider 6.75.0, the same as `bootstrap/`. They hold `zh:` hashes for all platforms and an `h1:` hash for Windows only; the first `init` on Linux (CI) checks the package against `zh:` and adds its own `h1:` hash.
- **Trivy evaluates `count`.** With `node_enabled = false` the instance does not exist for Trivy, so its IMDS and encryption checks silently do not run: a copy with IMDSv1 and an unencrypted root volume passed with exit code 0. Every scan therefore passes `--tf-vars infra/trivy.tfvars`, which only sets `node_enabled = true`. The `public-repo-security` gate scans the same way, and runs Trivy in WSL when it is not on the Windows PATH. `.trivyignore` accepts three findings in `infra/`, each with its reason: `AWS-0104` (all egress), `AWS-0164` (public IP on launch) and `AWS-0178` (no flow logs, MEDIUM). A scan of the whole repository also reports `AWS-0132` (HIGH) for the bootstrap state bucket, which uses SSE-S3 by the Phase 2 decision; it is accepted with its reason as well. Trivy 0.76 names the findings `AWS-xxxx`, not `AVD-AWS-xxxx`.

**Checkpoint passed on 2026-12-15**, locally with Terraform 1.17.0 (Windows) and Trivy 0.76.1 (WSL). `.terraform-version` pins 1.17.3, which is not installed locally.
- [x] `terraform fmt -check -recursive infra`: clean.
- [x] `terraform validate` in `envs/lab` and in both modules: valid.
- [x] `terraform test`: 5 runs in `network`, 8 in `k3s-node`, all pass: 29 assertions and 5 rejected inputs. A deliberately broken copy (IMDSv1, hop limit 2, unencrypted gp2, servicelb enabled, an SSH rule from `0.0.0.0/0`) failed exactly the matching assertions.
- [x] `trivy config --severity HIGH,CRITICAL --exit-code 1 --tf-vars infra/trivy.tfvars infra`: exit code 0. Also clean at all severities with the three accepted findings, and the whole repository (`.` instead of `infra`) is clean at HIGH and CRITICAL.
- [x] `terraform plan -var-file=lab.tfvars -lock=false` as `claude-ro`: 10 to add (VPC, subnet, internet gateway, route table, route, association, security group; role, policy attachment, instance profile), **no instance**. A second plan with `-var=node_enabled=true` added exactly one instance with the settings above (11 to add), so the real provider accepts the instance definition, not only the mock. Nothing was applied.

### Phase 4 — PR pipeline and first apply
`terraform.yml`:
- Triggers: `pull_request` (paths `infra/**`, `.github/workflows/terraform.yml`) and `push` to `main` (same paths). `concurrency: terraform-lab` (no cancel) so two runs never race on the state.
- Job `check` (no AWS): `setup-terraform` with `terraform_wrapper: false`, `fmt -check -recursive`, `init -backend=false`, `validate`, `terraform test` in both module dirs, Trivy config scan (`exit-code: 1`, `severity: HIGH,CRITICAL`, `trivyignores: .trivyignore`, `--tf-vars infra/trivy.tfvars`, see Phase 3). The allowed actions (section 2) do not include `aquasecurity/*`: either install a pinned Trivy release and check its checksum, or the owner extends the allow-list.
- Job `plan` (needs `check`): `permissions: id-token: write, contents: read, pull-requests: write`; `aws-actions/configure-aws-credentials` with `role-to-assume: arn:aws:iam::${{ secrets.ACCOUNT_ID }}:role/gha-plan`; `terraform init -backend-config="bucket=$TF_STATE_BUCKET"` (partial backend configuration, Phase 3); `terraform plan -var-file=lab.tfvars -out=tfplan -no-color -detailed-exitcode`; on PR post `terraform show -no-color tfplan` as a sticky comment (truncate to 60 000 chars, link to the run); write the same into `$GITHUB_STEP_SUMMARY`; on `main` upload `tfplan` as an artifact (retention 1 day).
- Job `apply` (only on `main`, needs `plan`, `environment: prod`): assume `gha-apply`, `terraform init` with the same `-backend-config`, download `tfplan`, `terraform apply tfplan`. The environment gate pauses here until the owner approves.
- Fork PRs get no `id-token`, so the plan job fails for forks. Acceptable for a solo repo; never switch to `pull_request_target`.
- Public outputs. The repository is public: run logs, job summaries, the PR comment and the drift issue (Phase 6) are public, and any signed-in GitHub user can download the `tfplan` artifact. AWS does not treat the account ID as a secret, but targeted probing of an account starts with it, and this repository keeps it out of everything public, not only out of commits. The PR comment, the job summaries and the drift issue never show it; the run log follows the decision below; the `tfplan` artifact is the one accepted exception (last point).
  - Text the workflow posts itself (the PR comment, `$GITHUB_STEP_SUMMARY`, the drift issue) goes through one shared redaction step that replaces the account ID with `<account-id>`. `::add-mask::` does not help there: it masks the run log only, not text sent through the API.
  - The run log: GitHub prints a repository variable unmasked wherever a step uses it (`with:` inputs, `env:` values, expanded `run:` scripts). With the role ARNs as variables, the account ID therefore appears in the first step that uses one, before any `::add-mask::` can run. **Decision (owner, 2026-12-15): (b).** The account ID is the repository secret `ACCOUNT_ID`, which GitHub masks from the first line of every job, and the workflows build the role ARNs from it. The rejected option (a) kept the role ARNs as variables and accepted the account ID in the header of the first step that uses one, which registers it with `::add-mask::` for the rest of the job. The secret is not a credential, so access stays OIDC only, and no secret name contains `AWS`. The same pull request changed CLAUDE.md (an explicit exception for the two secrets), the security agent (section A looks for the bucket name, section B allows exactly these two secrets, section D expects them) and the bootstrap output `github_variable_commands`, now `github_settings_commands`.
  - The state bucket's name is in the same position: every `terraform init` needs it (`-backend-config`, Phase 3), and as a repository variable it prints unmasked in the run log. It went the same way: the repository secret `TF_STATE_BUCKET`, which the redaction step replaces with `<state-bucket>`.
  - The `tfplan` artifact is the accepted exception: it holds the whole plan in plain text and cannot be redacted. A saved plan always contains the state bucket's name, because it records the backend settings, and it contains the account ID in the ARN of every resource that already exists. The first one, from Phase 4, held the bucket name once and no account ID, because every ARN in it was still unknown (checked in Phase 7). It stays because the approved apply must run exactly the reviewed plan (decision table, *Approval gate*). Upload it only on `main`, with retention 1 day; nothing secret ever goes into the plan, the state or `user_data`. Since 2026-12-16 the job `delete-plan` deletes it as soon as the apply job has ended (Phase 7, *Plan artifact*).

**Implementation (2026-12-15).** What differs from the list above, and why:
- The triggers also cover `.trivyignore` and `.terraform-version`, the other two inputs of the `check` job.
- Every job takes the Terraform version from `.terraform-version` (1.17.3), so it is pinned in one file.
- Trivy 0.76.1 is downloaded with `curl` and checked against its SHA-256 from the release's checksums file before it runs, because the allow-list has no `aquasecurity/*` action. `--skip-check-update` uses the checks built into that release instead of the newest bundle from the registry, so the verdict changes only with a commit; a Trivy update brings new checks. The scan covers `infra`, as in Phase 3. The security gate scans the whole repository, `bootstrap/` included.
- `configure-aws-credentials` gets `allowed-account-ids` from the secret, so it rejects credentials for any other account, and a role session name with the run ID, so CloudTrail shows which run made a call. That helps with every `AccessDenied`.
- One step in the `plan` job writes the comment and the job summary from `terraform show`. It replaces the account ID with `<account-id>` and the bucket name with `<state-bucket>`; if either is still in the text, the step fails and nothing is posted.
- The sticky comment is found by a hidden marker (`<!-- terraform-plan -->`) and edited with `gh api`, so no third-party action is needed.
- `tfplan` is uploaded, and `apply` runs, only on `main` and only when the plan has changes (exit code 2). A plan without changes asks for no approval.
- `concurrency` is set for the whole workflow. While an apply waits for approval, every other run in the group waits too, and GitHub keeps only the newest pending run per group: a newer pending run cancels an older one. Since 2026-12-16 only runs on `main` use `terraform-lab`; a pull request run has a group of its own (Phase 7, *Required check*).
- The owner created the two secrets on 2026-12-15, piped from the bootstrap outputs after an apply that changed only the outputs. The owner then deleted the old repository variables `TF_STATE_BUCKET`, `ROLE_PLAN_ARN`, `ROLE_APPLY_ARN` and `ROLE_CLEANUP_ARN`; `AWS_REGION` is the only variable left.

Steps:
1. Open the PR with Phase 3 code. Expect: checks green, plan comment appears, merge blocked until review.
2. Merge. Expect: plan on `main` → apply waits for approval → approve → apply creates network + IAM, no instance.

**Checkpoint:** acceptance check 1 passes (plan comment, approval wait, successful apply). The PR comment and the job summary show `<account-id>` instead of the account ID, and the run log shows it nowhere beyond what the decision above accepts. Fix every `AccessDenied` by adding the exact action to the role in `bootstrap/` and re-applying bootstrap locally — that is how the policy becomes least-privilege by evidence, not by guessing.

**Checkpoint passed on 2026-12-15.**
- [x] Pull request 9 ([run 49562766811](https://github.com/pdobesh/projekt41/actions/runs/49562766811)): `check` and `plan` green. The plan comment showed `Plan: 10 to add, 0 to change, 0 to destroy.` and no instance, and `apply` was skipped, as on every pull request. The merge itself was not blocked, because the ruleset requires 0 approvals (section 2); the approval gate is the `prod` environment of `apply`.
- [x] Rebase merge as e6c5a7e (noreply author and committer), then [run 49563577238](https://github.com/pdobesh/projekt41/actions/runs/49563577238) on `main`: the plan showed the same 10 resources, `tfplan` was uploaded with 1-day retention, `apply` waited for the owner's approval in `prod`, then reported `Apply complete! Resources: 10 added, 0 changed, 0 destroyed.`
- [x] No `AccessDenied`. `gha-plan` (for `pull_request` and for `ref:refs/heads/main`) and `gha-apply` needed no permission beyond the bootstrap policies. The instance actions are first used in Phase 5.
- [x] Checked read-only with `claude-ro` after the apply:
  - the VPC `10.42.0.0/16` with DNS hostnames;
  - the subnet `10.42.1.0/24` with public IPv4 on launch;
  - the internet gateway, and the route `0.0.0.0/0` to it with one subnet association;
  - the security group `lab-node` with no inbound rule and one outbound rule;
  - the role `lab-node`, trusted by `ec2.amazonaws.com`, with only `AmazonSSMManagedInstanceCore`, and the instance profile `lab-node`;
  - no instance tagged `Project = lab`;
  - the state object `envs/lab/terraform.tfstate`, encrypted with SSE-S3 and versioned, and no lock file left behind.
- [x] Public outputs. The PR comment and both run logs were searched for the real account ID and bucket name without printing them, and neither appears. The logs show `***` where a secret was used. The comment held no `<account-id>` either: in a first plan every ARN and owner ID is still `(known after apply)`, so there was nothing to replace. The job summary is written from the same text as the comment. The replacement itself was tested locally with fake values; plans of existing resources (Phases 5 and 6) will be its first real use.

### Phase 5 — Session on/off and access
`session.yml`: `workflow_dispatch` with input `action` (`start` | `stop`), `environment: prod`, `concurrency: terraform-lab`, assume `gha-apply`, `terraform apply -var-file=lab.tfvars -var="node_enabled=<true|false>" -auto-approve`, then print `terraform output instance_id` into the step summary.

`docs/access.md`:
1. `aws ssm describe-instance-information` → the node is `Online` (allow ~2 min after launch for the agent + k3s).
2. Fetch the kubeconfig once per session through an SSM shell: `aws ssm start-session --target <id>` → `sudo cat /etc/rancher/k3s/k3s.yaml`; save as `~/.kube/lab-k3s.yaml`, replace `127.0.0.1` server address only if needed (k3s already issues the cert for `127.0.0.1`/`localhost`, so the port-forward target matches). Never inside the repo; `.gitignore` covers `kubeconfig*` and `k3s.yaml`.
3. `aws ssm start-session --target <id> --document-name AWS-StartPortForwardingSession --parameters '{"portNumber":["6443"],"localPortNumber":["6443"]}'`.
4. `KUBECONFIG=~/.kube/lab-k3s.yaml kubectl get nodes` → `Ready`.
5. Stop with `session.yml stop`. A new session gets a **new instance ID**; the kubeconfig's CA changes too, so step 2 repeats every session.

**Implementation (2026-12-15).** What differs from the list above, and why:
- **The owner approves an action, not a plan.** The job applies with `-auto-approve` once the owner approves it in `prod`; unlike `terraform.yml`, there is no saved plan. The run name, `session: start` or `session: stop`, shows on the approval page what is approved, and the plan is in the run log. Like every apply, it also brings anything else in `infra/` back to the code on `main`, without a separate review.
- **Only from `main`.** `prod` accepts deployments only from `main`, and the job's condition `github.ref == 'refs/heads/main'` keeps that rule in the repository too. The input reaches the shell only through `env:`; anything other than `start` or `stop` fails.
- **Instance ID.** Terraform keeps no null output in the state, so while the node is off `instance_id` is missing (checked with Terraform 1.17.1), and `terraform output -raw` fails on a missing output once the state holds any other output. The workflow reads `terraform output -json` with `jq`. It fails if `start` leaves no instance in the state or `stop` leaves one.
- **Job summary.** It goes through the same redaction as in `terraform.yml`. It is written after a failure too, and then says that a node may still be running, because a failed `stop` leaves it on.
- **Kubeconfig without the clipboard.** `docs/access.md` fetches it through the session document `AWS-StartNonInteractiveCommand` (no pseudo terminal) with `sudo base64`, and decodes it straight into `~/.kube/lab-k3s.yaml`, readable by the owner only. Copying it out of an interactive shell would pass the cluster's admin key through the clipboard, which Windows can keep in its history, and through the terminal's scrollback. `cloud-init status --wait` before it waits for the k3s install. `.gitignore` covers `*k3s.yaml`, which includes that file name.
- kubectl is pinned to v1.37.3, the Kubernetes version of k3s `v1.37.3+k3s1`.

**Checkpoint:** acceptance checks 2 and 5 pass (SSM lists the node, `kubectl get nodes` Ready through SSM, no running instance after stop). Note the real wall-clock time from `start` to `Ready` in the learning log.

**Checkpoint passed on 2026-12-15.**
- [x] Pull request 11 added `session.yml` and `docs/access.md`. It was merged as 10ade1b with a noreply author and committer, and started no workflow run.
- [x] The first `start` ([run 49574297846](https://github.com/pdobesh/projekt41/actions/runs/49574297846)) planned exactly the instance, and its `RunInstances` was explicitly denied by the guardrail `DenyAmisFromOtherOwners` on the Ubuntu AMI. The owner decoded the authorization message with `tf-admin`: for Canonical's AMIs `ec2:Owner` is `amazon`, not Canonical's ID (`docs/learning-log.md`). Nothing was created.
  - The fix allows `amazon` next to Canonical's ID in `allowed_ami_owners`. Marketplace AMIs and other accounts stay denied, and `bootstrap/README.md` lists the accepted risk.
  - The 12 bootstrap tests passed. The owner re-applied `bootstrap/` from WSL: 1 changed, the policy `gha-apply/guardrails`.
- [x] The second `start` ([run 49579349009](https://github.com/pdobesh/projekt41/actions/runs/49579349009)) created the node. Checked with `claude-ro`:
  - `m7i-flex.large` with IMDSv2 required and hop limit 1;
  - an encrypted gp3 root volume of 30 GiB at 3000 IOPS and 125 MiB/s;
  - the instance profile `lab-node` and the tag `Project = lab`.

  CloudTrail lists 40 calls of the run and no denied one. `gha-apply` needed nothing beyond the fixed guardrail.
- [x] Acceptance check 2. SSM listed the node as `Online` (Ubuntu 24.04, agent 3.3.4793.0), checked with `claude-ro` in place of step 1 of `docs/access.md`. The owner then ran steps 2 to 4 in WSL, as written:
  - `cloud-init status --wait` returned `status: done`;
  - the kubeconfig arrived with the server `https://127.0.0.1:6443`;
  - through the port forwarding of 6443, `kubectl get nodes` showed the node `Ready`, `v1.37.3+k3s1`.
- [x] Time from `start` to `Ready`, in UTC:

  | Event | Time |
  |---|---|
  | `start` dispatched | 15:42:05 |
  | Approved; the job started | 15:42:30 |
  | Instance launched | 15:43:00 |
  | SSM lists the node as `Online` | by 15:43:18 |
  | Node `Ready` (the condition's `lastTransitionTime`) | 15:43:27 |

  That is 82 s from the dispatch, 57 s from the approval and 27 s from the launch. The plan expected about three minutes.
- [x] The `stop` ([run 49584978297](https://github.com/pdobesh/projekt41/actions/runs/49584978297)) destroyed the instance in 30 s. Its only write call in CloudTrail is `TerminateInstances`, and no call was denied. The node ran for about 26 minutes, under 0.05 USD.
- [x] Acceptance check 5, checked with `claude-ro` right after the stop:
  - no instance tagged `Project = lab` in any state but `terminated`;
  - no volume with that tag;
  - SSM no longer lists the node;
  - the state bucket holds only the state, no lock file.

  The account also runs an instance of another project, so the check now filters by the tag (section 8).
- [x] Public outputs. The three run logs were searched for the real account ID and bucket name without printing them. Neither appears; GitHub masked them as `***`. The job summaries passed the redaction step, which fails if either value is left.

### Phase 6 — Reaper and drift
`reaper.yml`: `schedule: cron '0 23 * * *'` (UTC, i.e. midnight/1 am Prague) + `workflow_dispatch`, `environment: cleanup`, `concurrency: terraform-lab`, assume `gha-cleanup`, `terraform apply -var-file=lab.tfvars -var=node_enabled=false -auto-approve`. When the node is already off this is a no-op. If anything else drifted, the apply fails loudly because the role cannot create — that is intended; fix through a PR.

`drift.yml`: `schedule: cron '0 6 * * 1'` + `workflow_dispatch`, assume `gha-plan`, `terraform plan -refresh-only -detailed-exitcode -var-file=lab.tfvars`; on exit code 2, `permissions: issues: write` and `actions/github-script` opens an issue labelled `drift` with the plan output, redacted as in Phase 4, unless an open `drift` issue already exists (then comment on it).

**Implementation (2026-12-15).**
- Both workflows join `terraform-lab` (section 6), so the drift check never refreshes while an apply changes the lab: a node being terminated would look like drift. A newer waiting run replaces an older one (Phase 4). So a run queued around 23:00 UTC can replace a waiting reaper run, and the reaper ends a session started shortly before 23:00 UTC.
- The reaper passes `-var=node_enabled=false` itself, whatever `lab.tfvars` says. It fails if the state still holds an instance, and it writes a redacted job summary after a failure too.
  - `gha-cleanup` has the read permissions of `gha-plan` and may terminate tagged instances.
  - The Phase 5 stop made no write call other than `TerminateInstances` (CloudTrail), so the reaper's apply should need nothing more. The checkpoint shows it.
- The drift issue holds `terraform show` of the saved refresh-only plan. It goes through the shared redaction and is cut at 60,000 characters, like the PR comment. Checked locally with Terraform 1.17.1: after a change outside Terraform the refresh-only plan exits with 2, and `terraform show` lists the change under "Objects have changed outside of Terraform".
- Drift is decided by the list `resource_drift` in `terraform show -json`, not by the exit code, which is 2 for this lab even without a change (section 10, issue 17). The exit code only tells an error (1) from a finished plan. An entry counts unless its action is `no-op`, which is a move without a change.
- The `gh` CLI instead of `actions/github-script`. The CLI is preinstalled on the runner, and `terraform.yml` already posts its comment with it, so no action is added.
  - Only the report job may write issues. It has no AWS access and no checkout, and it gets the redacted report as an artifact (1 day).
  - It creates the label `drift` on first use. While a `drift` issue is open, later runs comment on it.
- GitHub may start scheduled runs late, and it disables the schedule of a public repository after 60 days without activity.
- The workflows' shell steps were tested locally as GitHub runs a step without an explicit shell: `bash -e`, without `pipefail`. The tests used fake `terraform`, `gh` and secrets and the real `jq`. They cover the redaction, the drift decision (exit code 2 without drift included), the cut, the label and the choice between a new issue and a comment. Every step with a pipe sets `pipefail` itself.

**Checkpoint:** run the reaper manually while the node is on → node gone. Run drift manually → exit 0, no issue. Create drift by hand (add a tag in the console) → issue opened. Remove the manual change.

**Checkpoint passed on 2026-12-15.** All times are UTC.
- [x] Pull request 14 added `reaper.yml` and `drift.yml`. It was merged as cf200a6 with a noreply author and committer, and started no run. GitHub then listed both workflows as active.
- [x] The owner started a session ([run 49609478518](https://github.com/pdobesh/projekt41/actions/runs/49609478518)). The node was launched at 18:01:39.
- [x] The first manual reaper run never ran, an example of section 10, issue 18:
  - `start` had been dispatched twice, 16 s apart. The second run waited for its approval in `prod` and held `terraform-lab`.
  - The reaper run 49610010779 queued behind it. It was cancelled at 18:06:14, two seconds after the drift run 49610690352 joined the queue, and no job of it ran.
  - With the owner's yes, Claude cancelled the waiting drift run first, then the second `start`, so that the drift check would not run with the node on.
- [x] The reaper, by hand with the node on ([run 49612217216](https://github.com/pdobesh/projekt41/actions/runs/49612217216)): `Plan: 0 to add, 0 to change, 1 to destroy`, then `1 destroyed`. The instance was terminated at 18:14:09, after about 12 minutes, under 0.03 USD.
  - CloudTrail lists 44 calls of the session `reaper-49612217216`. The only write call is `TerminateInstances`, and no call was denied, so `gha-cleanup` needs nothing more.
  - With `claude-ro`: no instance tagged `Project = lab` in any state but `terminated`, and no volume with that tag.
- [x] Drift by hand without a change. The first run ([run 49612607174](https://github.com/pdobesh/projekt41/actions/runs/49612607174)) printed "No changes" but exited with 2. It opened issue #15, which reported drift that was not there (section 10, issue 17). Pull request 16 (c2084b7) made `drift.yml` decide by `resource_drift`, and its merge closed #15. Claude then dispatched drift with the owner's agreement ([run 49621505254](https://github.com/pdobesh/projekt41/actions/runs/49621505254)): exit code 2, 0 changed objects, the report job skipped, no issue.
- [x] Drift made by hand. The owner added the tag `DriftTest = 1` to `lab-vpc`, and Claude saw it with `claude-ro` at 19:19:40. Drift ([run 49625895907](https://github.com/pdobesh/projekt41/actions/runs/49625895907)) found 1 changed object, `module.network.aws_vpc.this` with the new tag in `tags` and `tags_all`, and opened issue #17.
- [x] The owner removed the tag; it was gone at 19:25:50. Drift ([run 49627168448](https://github.com/pdobesh/projekt41/actions/runs/49627168448)) found 0 changed objects and added nothing to #17.
- [x] `gha-cleanup` cannot create (section 8). The IAM policy simulator, as `claude-ro`, with `aws:RequestedRegion = eu-north-1`:
  - explicit deny for `ec2:RunInstances`, `ec2:StartInstances`, `ec2:CreateSecurityGroup`, `ec2:CreateTags`, `iam:PassRole` and `iam:CreateRole`;
  - implicit deny for `ec2:ModifyInstanceAttribute` and `ec2:DeleteTags`;
  - `ec2:TerminateInstances` allowed only on an instance tagged `Project = lab`.

  Without the region, the organization's SCP denies everything, so a simulation needs it.
- [x] Public outputs. The logs of all runs above and the text of issues #15 and #17 were searched for the real account ID and bucket name without printing them. Neither appears.
- [x] The first scheduled reaper run ([run 49770046133](https://github.com/pdobesh/projekt41/actions/runs/49770046133)) was due at 23:00 on 2026-12-15 but started 11 hours late, at 10:00:32 on 2026-12-16 (learning log). The GitHub status page listed no incident that night. With the node off, it reported `Apply complete! Resources: 0 added, 0 changed, 0 destroyed.`, and every step passed.
  - Its log was searched without printing for the account ID and the bucket name, and holds neither.
  - CloudTrail lists 23 calls of the session `reaper-49770046133`, all read-only, none denied.

### Phase 7 — Hardening, documentation, acceptance
- Delete `oidc-claims.yml` (or keep it `workflow_dispatch`-only and documented as a debugging tool).
- Review the three roles: every statement broader than a single resource gets a comment with the reason (brief requirement).
- `docs/adr/0001-k3s-not-eks.md`: EKS control plane ≈ 0.10 USD/h ≈ 73 USD/month alone; the brief proves Terraform/CI/IAM, not managed Kubernetes; k3s on one node is enough for Brief 2.
- `docs/adr/0002-oidc-roles.md`: why three roles instead of one, what each trust policy pins (`aud`, `sub` with environment), why the reaper runs unattended with a destroy-only role.
- `README.md`: architecture picture, workflow table, how to start/stop a session, cost note, link to access.md.
- Run the full acceptance list (section 8). Do the understanding check aloud (section 9).

**Done on 2026-12-16.**
- **The OIDC probe is deleted** (the owner's decision). `oidc-claims.yml` had confirmed the four `sub` values in Phase 1 and was not needed since. Both its jobs requested an ID token (`id-token: write`) without assuming a role, which the security gate reported as WARN. Now every job with `id-token: write` assumes a role.
  - If GitHub changes the `sub` format again, restore the probe through a pull request: `git checkout e2742ef -- .github/workflows/oidc-claims.yml`.
  - Its run on that pull request shows the `pull_request` value. After the merge, a manual run on `main` shows the other three; the `prod` job waits for the owner's approval.
- **Broad IAM statements.** In `bootstrap/iam_policies.tf`, every statement whose `Resource` is broader than one resource has a comment above it with the reason, and the header lists the broad Allow statements.
  - The guardrails' comments say why a Deny without a condition uses `"*"`, and why a Deny with a condition key names only that key's resource type: on `"*"`, a negated condition would also match the other resources of `RunInstances` and deny every launch.
  - Only comments changed: the diff has no other line, and the 13 bootstrap tests pass. So `bootstrap/` needs no apply.
  - The review found no statement that must change. Still open as an accepted risk (`bootstrap/README.md`): an allow-list of the EC2 actions that CloudTrail shows, instead of `ec2:*`. That would need a bootstrap apply by the owner.
- **ADRs.** Both are accepted.
  - 0001 has the measured start time, the instance, IPv4 and gp3 prices from the AWS Price List API, and the EKS price.
  - 0002 has the CloudTrail evidence: 12 `AssumeRoleWithWebIdentity` calls for the three roles, all successful, each role only with its own `sub`.
- **README.** An architecture picture (Mermaid, which GitHub renders), the workflow table, how to start and stop a session, the costs, and links to `docs/access.md` and the ADRs.
- **Acceptance list** (section 8): every item passed, with its evidence next to it. Items 1 and 2 passed in Phases 4 and 5 and were not repeated, because they need an apply and a session, each approved by the owner.
- **Understanding check** (section 9): the owner's, aloud. The answers are deliberately not written down.

**Required check (2026-12-16).** The last open item of section 2: the ruleset requires one status check, the job `gate` of `terraform.yml`.
- A required check has to report on every pull request, or the merge stays blocked. So `pull_request` has no paths filter any more. The first job, `changes`, reads the pull request's changed files from the API and checks out no code. It uses the same paths as the `push` trigger, and `check` and `plan` run only if one of them changed.
- Why `gate` and not `plan`: GitHub counts a skipped job as passed for a required check, and a job whose needed job failed is skipped. With only `plan` required, a pull request whose `check` failed would pass. `gate` runs last on every pull request, also after a failure. It passes only if `changes` passed and `check` and `plan` both passed, or were both skipped because no Terraform input changed.
- Pull request runs left `terraform-lab`. Each pull request has a concurrency group of its own, and its plan reads the state without the lock (`-lock=false`): a pull request plan is never applied, so the lock protects nothing there. A pull request no longer waits for an approval in `prod`, never replaces a waiting run of the group (section 10, issue 18), and never makes a run that changes the state fail on the lock. Runs on `main` keep `terraform-lab` and the lock.
- Checked on 2026-12-16. Pull request 20 changed the workflow itself, so its run ([49808231423](https://github.com/pdobesh/projekt41/actions/runs/49808231423)) took the full path: `changes`, `check`, `plan` and `gate` passed. The plan had no changes, and its comment held neither the account ID nor the bucket name. After the rebase merge, the run on `main` ([49810286156](https://github.com/pdobesh/projekt41/actions/runs/49810286156)) planned with the lock, found no changes and asked for no approval. `gate` was skipped there, as on every push.
- At 13:44 UTC Claude added the status check `gate`, from the source GitHub Actions (integration 15368), to the ruleset `main-protection`, at the owner's request. The other rules are unchanged, and the ruleset still has no bypass. The pull request that records this changes only documentation, so it tests the other path: its `check` and `plan` should be skipped, and it can be merged only once `gate` has passed.
- Dependabot pull requests get no repository secrets. If one changes a Terraform input, such as an action pin in `terraform.yml`, `plan` fails, `gate` blocks the merge, and the ruleset has no bypass. Push the same change on a branch of your own and open a pull request from it.

**Plan artifact (2026-12-16).** The security review of 2026-12-16 found no problem. It noted that the `tfplan` artifact of the Phase 4 apply could still be downloaded almost a day later, until its retention ended (Phase 4, *Public outputs*).
- The job `delete-plan` of `terraform.yml` deletes the run's `tfplan` artifact as soon as the job `apply` has ended: after an apply, a failed apply, a rejected approval or a cancelled run.
- The job needs `plan` and `apply`, runs with `if: always()` on the upload's condition, and holds only `actions: write`. It has no checkout and no AWS access.
- The artifact is now public only while the apply waits for its approval and runs. Retention stays at 1 day.
- To retry a failed apply, re-run all jobs. A re-run of only the failed jobs finds no plan to download, and a saved plan applies only to the state it was made from anyway.
- Tested locally with a stub `gh`. The job first runs for real at the next push to `main` whose plan has changes. Check then that the run lists no artifact.
- To give it that run, a pull request of 2026-12-17 adds the tag `Repo` to every lab resource. The plan on `main` then only updates tags in place and creates nothing; the owner approves the apply in `prod` as usual.
- **First real run (2026-12-17, run 50044640625 of `terraform.yml` on `main`, commit e230ce7).** The plan had 0 to add, 7 to change and 0 to destroy. The owner approved the apply in `prod`; it finished with "0 added, 7 changed, 0 destroyed". `delete-plan` then ended with success, the log says it deleted the `tfplan` artifact, and the run lists no artifact. The artifact was public from its upload at 11:43 UTC until its deletion at 13:00 UTC, about 77 minutes, almost all of it waiting for the approval; the apply itself took 33 seconds. Checked afterwards with the read-only profile: the tag `Repo` is on the VPC, subnet, internet gateway, route table, security group, IAM role and instance profile, and no lab instance exists.

---

## 5. IAM design (bootstrap)

| Role | Trust: `aud` = `sts.amazonaws.com` and `sub` like… | Permissions |
|---|---|---|
| `gha-plan` | `repo:OWNER@ID/REPO@ID:pull_request`, `repo:OWNER@ID/REPO@ID:ref:refs/heads/main` | `ec2:Describe*` with condition `aws:RequestedRegion = eu-north-1`; `iam:GetRole`, `iam:GetRolePolicy`, `iam:ListRolePolicies`, `iam:ListAttachedRolePolicies`, `iam:ListInstanceProfilesForRole`, `iam:ListRoleTags`, `iam:GetInstanceProfile`, `iam:ListInstanceProfileTags` on `role/lab-*` and `instance-profile/lab-*`; `ssm:GetParameter(s)` on `arn:aws:ssm:eu-north-1::parameter/aws/service/canonical/ubuntu/*`. State: `s3:ListBucket` on the bucket; `s3:GetObject` on `envs/lab/terraform.tfstate`; `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on `envs/lab/terraform.tfstate.tflock`. |
| `gha-apply` | `repo:OWNER@ID/REPO@ID:environment:prod` | Everything `gha-plan` has, plus: `ec2:*` with condition `aws:RequestedRegion = eu-north-1` (documented as the one broad statement; EC2 has no sane per-resource split for first-time creation); `iam:CreateRole`, `DeleteRole`, `TagRole`, `CreateInstanceProfile`, `DeleteInstanceProfile`, `AddRoleToInstanceProfile`, `RemoveRoleFromInstanceProfile` on exactly `arn:aws:iam::ACCOUNT:role/lab-node` and `instance-profile/lab-node`; `AttachRolePolicy`/`DetachRolePolicy` there only for `AmazonSSMManagedInstanceCore`; `iam:PassRole` on `role/lab-node` with `iam:PassedToService = ec2.amazonaws.com`; `s3:PutObject` on the state key. Explicit `Deny` guardrails for cost, instance and volume settings, inbound rules, disk copies, identities and the `gha-*` roles: see `bootstrap/README.md`. |
| `gha-cleanup` | `repo:OWNER@ID/REPO@ID:environment:cleanup` | Everything `gha-plan` has (refresh needs to read every resource in state), plus `ec2:TerminateInstances` on instances in eu-north-1 with condition `aws:ResourceTag/Project = lab`, and `s3:PutObject` on the state key (the apply must record the removal). No `RunInstances`, no `iam:Create*`, no `Create*` of any kind. |

Notes
- AWS IAM can only condition on `sub` and `aud` (plus a few standard OIDC keys) for this provider — not on `repository_id`. That is why the trust policy must be built from the real `sub` string, which for new repositories carries the numeric IDs. Pin the full prefix, never `repo:*`.
- If GitHub ever changes the format again, the probe workflow from Phase 1 is the diagnostic: restore it from the history as Phase 7 describes. Keep the learning-log entry.
- Enable CloudTrail is **not** in scope, but the default 90-day event history is enough to see which action was denied.

---

## 6. Workflow summary

| Workflow | Trigger | Environment | Role | Does |
|---|---|---|---|---|
| `terraform.yml` | PR, push to `main` | `prod` for apply only | plan → `gha-plan`, apply → `gha-apply` | fmt, validate, test, Trivy, plan + PR comment; on `main` plan → approval → apply of the saved plan, then `delete-plan` deletes the plan artifact. On a PR, the job `gate` is the required check. |
| `session.yml` | manual (`start`/`stop`) | `prod` | `gha-apply` | `node_enabled = true|false`. |
| `reaper.yml` | nightly + manual | `cleanup` | `gha-cleanup` | `node_enabled = false`, unattended. |
| `drift.yml` | weekly + manual | none | `gha-plan` | `plan -refresh-only -detailed-exitcode`; opens/updates a `drift` issue. |

Common to all: `permissions` declared per job (default none), `id-token: write` only where a role is assumed, `concurrency: terraform-lab` (for `terraform.yml` only on `main`), every action pinned to a full-length commit SHA with its version in a comment (the repository requires SHA pinning since 2026-12-15, so a tag pin fails), `TF_IN_AUTOMATION=1`, `TF_INPUT=0`, and `terraform init -backend-config="bucket=$TF_STATE_BUCKET"` wherever the state is used (the bucket name is not in `backend.tf`). Roles are assumed by `arn:aws:iam::${{ secrets.ACCOUNT_ID }}:role/<name>` in the region `vars.AWS_REGION`; `TF_STATE_BUCKET` comes from the secret of that name. Text a workflow posts itself goes through the redaction of Phase 4.

---

## 7. Cost model and controls

| Item | Price (eu-north-1, on-demand, approx.) | When billed |
|---|---|---|
| EC2 `m7i-flex.large` | ≈ 0.102 USD/h | only while the node is on |
| gp3 root 30 GB | ≈ 0.08–0.10 USD/GB-month → ≈ 0.10 USD/day | only while the instance exists |
| Public IPv4 | 0.005 USD/h | only while the node is on |
| S3 state, SSM, IAM, OIDC, Budgets (1) | ≈ 0 | always |
| VPC, subnet, IGW, SG | 0 | always |

Two hours a day ≈ 0.22 USD/day ≈ 6–7 USD/month. A node forgotten for a month ≈ 80 USD — that is what the reaper and the 5/10/25 USD alerts exist for. Account is on the free plan: usage is paid from the credit, the budget tracks gross usage (`include_credit = false`), the whole lab has to be finished before the 6-month plan expiry.

---

## 8. Acceptance checklist (from the brief)

- [x] A pull request shows the plan as a comment; the merge waits for approval; the apply succeeds. *Passed 2026-12-15 (Phase 4): the apply after the merge waited for approval in `prod`.*
- [x] `aws ssm describe-instance-information` lists the node; `kubectl get nodes` shows `Ready` through SSM port forwarding. *Passed 2026-12-15 (Phase 5).*
- [x] `git grep -nE "AKIA|aws_secret_access_key"` finds nothing; the repository has no AWS credentials in GitHub Secrets (the list holds only `ACCOUNT_ID` and `TF_STATE_BUCKET`, which are not credentials; Phase 4). *Passed 2026-12-15 (Phase 7).*
  - The command matches only text that quotes it: this line, and the patterns in `.claude/agents/public-repo-security.md`. That holds for the working tree and for all 42 commits of all branches.
  - The access key pattern `(AKIA|ASIA)[0-9A-Z]{16}`, and `aws_secret_access_key` or `aws_session_token` with a value, match nothing in the tree or the history.
  - GitHub lists the repository secrets `ACCOUNT_ID` and `TF_STATE_BUCKET` and no other. The environments `prod` and `cleanup`, Dependabot and Codespaces have none. Secret scanning and push protection are on, with no open alert.
- [x] `terraform test` passes with at least three assertions. *Passed 2026-12-15 (Phase 7), locally with Terraform 1.17.0: 5 runs in `infra/modules/network`, 8 in `infra/modules/k3s-node` and 13 in `bootstrap`, together 58 assertions and 11 rejected inputs, all pass. CI runs the module tests with 1.17.3 in the `check` job of `terraform.yml` (last on 2026-12-15, [run 49563577238](https://github.com/pdobesh/projekt41/actions/runs/49563577238)).*
- [x] After `session.yml stop`, `aws ec2 describe-instances --filters Name=tag:Project,Values=lab Name=instance-state-name,Values=running` returns no instance. *Passed 2026-12-15 (Phase 5). The tag filter was added then, because the same account also runs another project's instance. Checked again with `claude-ro` in Phase 7: no instance tagged `Project = lab` in any state but `terminated`, and no volume with that tag.*
- [x] `docs/adr/0001-k3s-not-eks.md` and `docs/adr/0002-oidc-roles.md` exist; `docs/learning-log.md` has the OIDC `sub` entry. *Passed 2026-12-15 (Phase 7): both ADRs are accepted, with the measured numbers and the CloudTrail evidence. The learning log's entry of 2026-12-13 holds the expected and the observed `sub` values.*

Additional checks worth doing
- [x] `gha-cleanup` cannot `RunInstances` (test with the role's permission simulator or by a deliberately wrong `-var node_enabled=true` in a manual reaper run — it must fail). *Passed 2026-12-15 (Phase 6), with the simulator: an explicit deny, as for every create call. Only `TerminateInstances` on an instance tagged `Project = lab` is allowed.*
- [x] The state bucket rejects `--no-verify-ssl` / plain HTTP access. *Passed 2026-12-15 (Phase 7) for plain HTTP; `--no-verify-ssl` cannot be rejected by any server.*
  - As `claude-ro`, `ListObjectsV2` and `GetObject` of the state object over `http://s3.eu-north-1.amazonaws.com` were denied "with an explicit deny in a resource-based policy": the statement `DenyInsecureTransport`. The same listing over HTTPS worked and showed only the state object.
  - `--no-verify-ssl` only turns off the client's check of the server certificate. The request still travels over TLS, so `aws:SecureTransport` is true, and the bucket cannot tell it from any other request. The protection is not to use the flag.
  - TLS below 1.2 is denied by `DenyOldTls` (policy checked in Phase 2); not tested live.
- [x] Trivy config scan is green or every suppression in `.trivyignore` has a justification. *Passed 2026-12-15 (Phase 7), with Trivy 0.76.1 in WSL.*
  - The pipeline's scan, `trivy config --severity HIGH,CRITICAL --exit-code 1 --skip-check-update --tf-vars infra/trivy.tfvars infra`, exits with 0, and so does the same scan of the whole repository. `infra` is clean at all severities too, apart from the accepted findings.
  - Each of the four entries in `.trivyignore` has its reason.
  - The whole repository at all severities also reports `AWS-0089` (LOW): the state bucket has no access logging. It is below the pipeline's threshold and is not suppressed.

---

## 9. Understanding check (owner, aloud, in English, no notes)

Answers are deliberately not written here. The owner did the check alone and reported it as done on 2026-12-17.

1. How does GitHub Actions get AWS credentials without a stored key?
2. What exactly does the trust policy of `gha-apply` check?
3. What does `use_lockfile` do, and what happens when two runs start at the same time?
4. Why is there no inbound rule and no NAT gateway, and how do you still reach the node?
5. What would you change for production?

---

## 10. Risks and known pitfalls

| # | Risk | Mitigation |
|---|---|---|
| 1 | **New OIDC `sub` format.** Repositories created (or renamed / transferred) after 15 Jul 2026 send `repo:OWNER@OWNER-ID/REPO@REPO-ID:...`. Name-only trust policies fail with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. | Phase 1 probe; build trust policies from the real string; check `aud`. |
| 2 | `.tflock` permissions missing → `init`/`plan` fails on lock acquisition. | `GetObject`, `PutObject`, `DeleteObject` on the `.tflock` key for all three roles. |
| 3 | Low EC2 vCPU quota on a new account. | Check Service Quotas in Phase 0, request increase early. |
| 4 | Free plan ends after 6 months or when credits run out; the account closes. | Timebox the brief; budgets with `include_credit = false`; nothing persistent lives in the account. |
| 5 | Trivy flags the public IP, missing VPC flow logs, open egress. | `.trivyignore` with one-line justifications; these are deliberate design choices documented in the README. |
| 6 | `terraform test` fails with "unknown value" on the SG ingress. | Write `ingress = []` explicitly; use `mock_provider`. |
| 7 | Merge to `main` turns the node off (default `false`), and a PR plan opened while the node runs shows "1 to destroy". | Documented behaviour; start a session after the merge. Optional later improvement: keep the desired state in a repository variable that `session.yml` updates and all workflows read. |
| 8 | Saved plan rejected by `apply` ("plan was created with a different version"). | Pin one Terraform version in `.terraform-version` and `setup-terraform`. Plan artifact retention 1 day; `delete-plan` deletes it after the apply job, so retry a failed apply with a re-run of all jobs. |
| 9 | `user_data` change → instance replacement. | Accepted (brief); `user_data_replace_on_change = true` makes it explicit. |
| 10 | IMDSv2 hop limit 1 means pods cannot reach the instance metadata. | Intended; nothing in scope needs IMDS from inside a pod. Note it in access.md. |
| 11 | Reaper runs unattended with apply rights. | Role can only terminate tagged instances and update state; any other change fails. |
| 12 | Fork PRs cannot assume the plan role (no ID token). | Accepted for a solo public repo; never use `pull_request_target`. |
| 13 | Two workflows running at once (e.g. reaper during a session apply). | `concurrency: terraform-lab` in every workflow plus the S3 lock file. Pull request plans of `terraform.yml` are the exception: they are never applied and read the state without the lock (Phase 7, *Required check*). |
| 14 | `gha-apply` drifting towards `AdministratorAccess` during debugging. | Add actions one `AccessDenied` at a time; the single broad statement (`ec2:*` in-region) is documented. |
| 15 | Trivy evaluates `count`: with `node_enabled = false` it never checks the instance and still passes. | Every scan passes `--tf-vars infra/trivy.tfvars` (`node_enabled = true`). Found in Phase 3 with a deliberately broken copy. |
| 16 | A condition key holds a different value than the API shows. For Canonical's Ubuntu AMIs, `describe-images` gives the owner ID `099720109477`, but `ec2:Owner` is `amazon`. Plan-mode tests check only the policy text. | Only a real call proves a guardrail. Decode the authorization message of a denied call with `tf-admin` (`sts:DecodeAuthorizationMessage`; `claude-ro` may not). Found in Phase 5. |
| 17 | A refresh-only plan exits with 2 although no object changed. For this lab, Terraform 1.17 prints "No changes", and `terraform show -json` gives `applyable: true` and an empty `resource_drift`. The cause is any data source, here `aws_ssm_parameter.ubuntu`. Each managed resource refreshed alone exits with 0. A local configuration without a data source exits with 0, and adding `data "local_file"` makes it exit with 2. | `drift.yml` counts the `resource_drift` entries and uses the exit code only to stop on an error. Found in the Phase 6 checkpoint: issue #15 reported drift that was not there. |
| 18 | A run that waits for its approval in `prod` holds `terraform-lab`, and a newer waiting run replaces an older one. In the Phase 6 checkpoint an accidental second `start` waited for approval. The manual reaper run queued behind it was cancelled when a drift run joined. The nightly reaper can be replaced the same way. | Dispatch once, then check the Actions list. Approve or cancel a waiting run before starting another. To clear a queue, cancel the waiting runs before the one that holds the group, or the next waiting run starts at once. The reaper is a safety net, not a guarantee: stop the node yourself. Pull request runs are not in the group since 2026-12-16. |

---

## 11. Out of scope (Brief 2 and later)

Application workloads, Flux / GitOps, monitoring, ingress, persistent storage, multiple nodes, a second environment.

---

## Sources checked on 2026-12-13

- GitHub changelog, immutable subject claims for Actions OIDC tokens (2026-04-23; default for new repos from 2026-07-15): https://github.blog/changelog/2026-04-23-immutable-subject-claims-for-github-actions-oidc-tokens/
- Terraform S3 backend, `use_lockfile` permissions: https://developer.hashicorp.com/terraform/language/backend/s3
- AWS Free Tier FAQ (credit-based plan, 6 months): https://aws.amazon.com/free/faqs/
- EC2 free-tier-eligible instance types for accounts created on or after 2025-07-15 (includes `m7i-flex.large`): https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-free-tier-usage.html
- `m7i-flex.large` on-demand price, eu-north-1 ≈ 0.102 USD/h (third-party price lists, checked 2026-12-13): https://www.devzero.io/instances/aws/m7i-flex.large and https://aws-pricing.com/m7i-flex.large.html (verify in the AWS pricing calculator and with `describe-instance-type-offerings` on the account)
