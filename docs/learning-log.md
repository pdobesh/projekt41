# Learning log

Newest entry first. Each entry: what happened, why, what changed.

## 2026-12-16: A skipped job passes a required status check

**What happened.** The last unchecked item of PLAN.md was a required status check. `terraform.yml` ran only for pull requests that change its paths. A pull request that changes only documentation would never report the check, and a required check that never reports blocks the merge.

**Why.** The obvious fix has a hole: require `plan`, and skip it when nothing changed. GitHub counts a skipped job as passed for a required check, and a job whose needed job failed is skipped as well. With `plan` required, a pull request whose `check` failed (format, validation, tests or Trivy) could have been merged.

**What changed.**
- `terraform.yml` runs on every pull request. Its first job, `changes`, reads the changed files from the API, and `check` and `plan` run only when a Terraform input changed.
- The ruleset requires one check, `gate`, the last job. It runs even after a failure. It passes only if `changes` passed and `check` and `plan` did what `changes` decided: both passed, or both were skipped.
- Pull request runs left the concurrency group `terraform-lab`. Their plans read the state without the lock, because they are never applied.

Two limits remain. A pull request that edits `terraform.yml` runs its own version of `gate`, so the owner's review of a workflow change stays the real boundary. And a Dependabot pull request that changes a Terraform input cannot pass `gate`, because it gets no secrets.

## 2026-12-16: The first scheduled reaper run started 11 hours late

**What happened.** `reaper.yml` runs on the schedule `0 23 * * *`, so its first scheduled run was due at 23:00 UTC on 2026-12-15, about six hours after the workflow reached `main`. GitHub created it at 10:00:32 UTC on 2026-12-16 ([run 49770046133](https://github.com/pdobesh/projekt41/actions/runs/49770046133)), and no other reaper run that night. The node was off, so the run changed nothing: `0 added, 0 changed, 0 destroyed`.

**Why.** GitHub does not promise the time of a scheduled run. Its documentation says that a run can be delayed, or dropped, when Actions is busy, that the start of every hour is a busy time, and that another minute of the hour makes a delay less likely. The GitHub status page listed no incident that night, so the cause of this delay is not visible from outside.

**What changed.** The workflow did not change. README already said not to rely on the reaper and now gives this delay as the example. With a node left on, the 11 hours would have cost about 1.20 USD. Stop every session with `session.yml stop`; the reaper and the budget alerts are the safety nets.

## 2026-12-15: A bucket cannot reject `--no-verify-ssl`

**What happened.** The acceptance list (PLAN.md, section 8) asked that the state bucket reject `--no-verify-ssl` and plain HTTP. In Phase 7, `claude-ro` listed the bucket and read the state object over `http://`. Both calls were denied "with an explicit deny in a resource-based policy", while the same listing over HTTPS worked. `--no-verify-ssl` was not tried, because no server can see it.

**Why.** `--no-verify-ssl` only turns off the client's check of the server certificate. The request still travels over TLS, so the condition key `aws:SecureTransport` is true, and the bucket policy cannot tell it from any other request. What the flag gives up is the client's proof that it talks to AWS: a man in the middle could read the response or answer in AWS's place.

**What changed.** Section 8 records plain HTTP as rejected by the bucket policy, and `--no-verify-ssl` as a client-side rule: never use the flag.

## 2026-12-15: The first drift run reported drift that was not there

**What happened.** In the Phase 6 checkpoint the reaper ended the node, and the drift check ran right after it. Its refresh-only plan printed "No changes" but exited with 2. `drift.yml` took exit code 2 as drift, as PLAN.md said, and opened issue #15 with a report that said nothing had changed.

**Why.** Terraform 1.17 counts a refresh-only plan as applyable when the configuration has a data source, although no object changed. A local plan as `claude-ro` showed the same: exit code 2, `applyable: true` and an empty `resource_drift` in `terraform show -json`. The two state snapshots inside the plan file were identical object by object. Refreshed alone with `-target`, each of the ten managed resources exits with 0, and the data source `aws_ssm_parameter.ubuntu` alone exits with 2. Locally, a configuration with only a `local_file` exits with 0, and adding `data "local_file"` makes it exit with 2. The local check before the merge had no data source, so it could not show this.

**What changed.** `drift.yml` counts the entries of `resource_drift` whose action is not `no-op`. It uses the exit code only to stop on an error. The step tests now cover a plan that exits with 2 without drift. They also run the steps with `bash -e`, as GitHub runs a step without an explicit shell. Before, they ran with `pipefail`, which GitHub adds only for an explicit `shell: bash`. Every step with a pipe sets `pipefail` itself, and a test checks that.

## 2026-12-15: A second start held the queue, and the reaper run was replaced

**What happened.** In the Phase 6 checkpoint `session.yml start` was dispatched twice, 16 s apart. The first run created the node, and the second waited for its approval in `prod`. The manual reaper run queued behind it. Four minutes later a drift run joined the queue, and GitHub cancelled the waiting reaper run. The node kept running.

**Why.** A run that waits for an environment approval holds its concurrency group, and a group keeps only its newest waiting run (PLAN.md, Phase 4). Each click on **Run workflow** starts a run of its own.

**What changed.** With the owner's yes, Claude cancelled the waiting drift run first and the second `start` after it. In the other order the drift run would have started at once, with the node on. The reaper then ran alone and ended the node. PLAN.md, section 10, issue 18 and a troubleshooting row in `docs/access.md` describe the case. The nightly reaper can be replaced the same way, so it is a safety net, not a way to stop the node.

## 2026-12-15: A local bootstrap apply printed the account ID

**What happened.** In Phase 5 the owner re-applied `bootstrap/` for the AMI guardrail fix. At the end the apply printed its outputs, among them the account ID, the state bucket name and the role ARNs. Claude read that terminal panel to follow the steps, so the values entered the conversation. Nothing reached the repository or GitHub.

**Why.** The outputs were not sensitive. The workflows keep both values out of the public run log (Phase 4, decision (b)), but every local apply and every plain `terraform output` printed them. A terminal can end up in a screenshot, a pasted log or an AI assistant's context.

**What changed.** `account_id`, `state_bucket_name` and `role_arns` are sensitive outputs, so an apply and a plain `terraform output` show `<sensitive>`. `terraform output -raw <name>` still prints the value, so the pipes in `github_settings_commands` and the `init` command in `infra/README.md` keep working. A test checks the three outputs with `issensitive()`; it failed whenever one of them lost `sensitive`. This covers only the outputs. The progress lines of a plan or an apply, such as `Refreshing state... [id=...]`, still show IDs that contain the bucket name or the account ID, and Terraform 1.17 has no display option that hides them. So the terminal output of `bootstrap/` stays private.

## 2026-12-15: The first session was `Ready` 82 seconds after the start

**What happened.** The first complete session ran `session.yml start`, steps 2 to 4 of `docs/access.md` in WSL, and `session.yml stop`. The node was `Ready` 82 seconds after the start was dispatched:

| Stretch | Seconds |
|---|---|
| Dispatch until the job started, the approval in `prod` included | 25 |
| Job start until the instance launched (setup, `init`, `apply`) | 30 |
| Launch until k3s reported `Ready` | 27 |

SSM listed the node within 18 seconds of the launch. The stop's apply took 30 seconds. The node ran for about 26 minutes.

**Why it matters.** PLAN.md expected about three minutes for a fresh install. Each session gets a new node, and that costs less than half a minute after the launch. So the node can be off between sessions, as the `count = 0|1` design intends: switching it on is cheap.

**What changed.** `docs/access.md` now gives the measured times; its commands needed no change. In steps 2 to 4 the kubeconfig came through `AWS-StartNonInteractiveCommand` with `base64`, and `kubectl` reached the API through the port forwarding, as written. Step 1 was checked with `claude-ro` this time, not by the owner.

## 2026-12-15: Canonical's Ubuntu AMI reports `ec2:Owner = amazon`

**What happened.** The first `session.yml start` ([run 49574297846](https://github.com/pdobesh/projekt41/actions/runs/49574297846)) planned exactly one instance. `RunInstances` then failed with an explicit Deny on the image `ami-0c493332ee719c860`. The decoded authorization message named the guardrail `DenyAmisFromOtherOwners`, which allowed only `ec2:Owner = 099720109477`, Canonical's owner ID. In the request context, `ec2:Owner` was `amazon`; Canonical's ID appeared only as the image's account.

**Why.** `describe-images` shows this AMI with `OwnerId = 099720109477` and `ImageOwnerAlias = amazon`. For an AMI with that alias, the condition key carries the alias, not the owner ID. The EC2 user guide's example policy says the same: `ec2:Owner = amazon` covers AMIs "owned by Amazon, or certain trusted and verified partners". The guardrail was written from the owner ID. The plan-mode tests check the policy text, not the value AWS puts into the key, so only a real `RunInstances` could show the mistake. The alias was visible before the run, and the Deny was expected.

**What changed.** The guardrail allows `ec2:Owner` `amazon` and Canonical's ID. Marketplace AMIs and AMIs from other accounts stay denied, and a test rejects `aws-marketplace` in `allowed_ami_owners`. `bootstrap/README.md` lists the new accepted risk: the key cannot tell Canonical's AMIs from Amazon's own or from other verified providers', and some of those bill a licence fee by the hour. The denied run created nothing. Only the owner's `tf-admin` could decode the message: `claude-ro` (`ReadOnlyAccess`) may not call `sts:DecodeAuthorizationMessage`.

## 2026-12-15: A repository variable prints in the public run log, a secret does not

**What happened.** The Phase 4 workflow needs the AWS account ID, inside the role ARNs, and the state bucket's name, for `terraform init`. As repository variables, both would print unmasked in the public run log. GitHub prints a variable wherever a step uses it, before any `::add-mask::` can run.

**Why it matters.** The account ID is not a credential, but targeted probing of an account starts with it, and this repository keeps it out of everything public. Masking also covers only the run log. Text that a workflow posts itself, such as a pull request comment or the job summary, is never masked.

**What changed.** The two values became the repository secrets `ACCOUNT_ID` and `TF_STATE_BUCKET`. GitHub masks secrets from the first line of every job, and the workflow builds the role ARNs from `ACCOUNT_ID`. A redaction step replaces both values in the comment and the job summary, and fails if either value is still there. The first runs, on pull request 9 and the apply on `main`, show neither value in the comment or the logs.

## 2026-12-15: A new Terraform output needs an apply

**What happened.** After `bootstrap/outputs.tf` gained `github_settings_commands`, `terraform output -raw github_settings_commands` failed with `Output "github_settings_commands" not found`. The `terraform plan` just before had listed the new output.

**Why.** `terraform output` reads the state, not the configuration. A plan only shows new outputs; an apply saves them, even when no resource changes and the plan shows only "Changes to Outputs".

**What changed.** `bootstrap/README.md` says so next to the commands. The apply that followed changed no resource.

## 2026-12-15: Trivy skips a resource whose `count` is 0

**What happened.** In Phase 3, `trivy config infra` passed without checking the instance at all. `infra/envs/lab` keeps `node_enabled = false`, so Trivy evaluates `count = 0` and the instance does not exist for it. A copy of `infra/` with IMDSv1 and an unencrypted root volume passed with exit code 0.

**Why it matters.** A green scan looked like proof that the node is hardened, while the checks for it never ran. The same would happen in the pipeline.

**What changed.** Every scan passes `--tf-vars infra/trivy.tfvars`, which sets `node_enabled = true` for the scan only. With it, the broken copy fails with `AWS-0028` (IMDS) and `AWS-0131` (encryption), and the real code passes. The `public-repo-security` agent scans the same way. Until then it had looked for Trivy only on the Windows PATH, so it reported the scan as NOT CHECKED.

## 2026-12-13: OIDC `sub` claim uses numeric IDs for this repository

**What happened.** GitHub changed the format of the OIDC `sub` claim. Repositories created, renamed or transferred after 15 July 2026 send the owner and repository with their numeric IDs, for example `repo:OWNER@OWNER-ID/REPO@REPO-ID:ref:refs/heads/main`. Older repositories keep `repo:OWNER/REPO:...` unless they opt in. This repository was created on 2026-12-13, so it gets the new format.

**Why it matters.** An AWS trust policy matches the `sub` string. A policy written in the old name-only shape rejects every token from this repository with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. The IDs also mean that a deleted and recreated repository with the same name gets a different `sub`, so a policy cannot be hijacked by someone who later takes over a freed repository name.

**Expected values** (from the GitHub API):

```
repo:pdobesh@354404008/projekt41@1495127247:pull_request
repo:pdobesh@354404008/projekt41@1495127247:ref:refs/heads/main
repo:pdobesh@354404008/projekt41@1495127247:environment:prod
repo:pdobesh@354404008/projekt41@1495127247:environment:cleanup
```

`aud` must be `sts.amazonaws.com`.

**Observed values.** All four match the expected values exactly. Every token had `aud = sts.amazonaws.com` and `iss = https://token.actions.githubusercontent.com`. No run log contains the token.

| Run | Trigger | `sub` |
|---|---|---|
| [49124398110](https://github.com/pdobesh/projekt41/actions/runs/49124398110) | pull request 2 | `repo:pdobesh@354404008/projekt41@1495127247:pull_request` |
| [49124498903](https://github.com/pdobesh/projekt41/actions/runs/49124498903) | manual on `main`, no environment | `repo:pdobesh@354404008/projekt41@1495127247:ref:refs/heads/main` |
| same run | environment `prod`, after the owner's approval | `repo:pdobesh@354404008/projekt41@1495127247:environment:prod` |
| same run | environment `cleanup` | `repo:pdobesh@354404008/projekt41@1495127247:environment:cleanup` |

Two details worth remembering. A job with an environment gets the `environment:` form of `sub`, not the `ref:` form, even though it runs on `main`; the branch is only visible in the separate `ref` claim. And the pull request token says `pull_request` without the branch or pull request number, so a trust policy cannot tell pull requests apart by `sub`.

**What changed.** The trust policies in `bootstrap/` are built from the observed values, not from documentation examples. The probe workflow stayed available for debugging until Phase 7 deleted it; PLAN.md, Phase 7 says how to restore it.

## 2026-12-13: A GitHub merge commit exposed the account email

**What happened.** The first pull request was merged on GitHub with the merge-commit method. GitHub authored that commit with the account's primary email, although every local commit used the noreply address.

**Why.** GitHub creates merge and squash commits itself and uses the account email unless the account keeps its email private. The pre-push security review cannot see this commit, because it does not exist until after the merge.

**What changed.**

- The repository was deleted and created again, so the commit is gone. Its ID changed, so the expected OIDC `sub` changed too.
- The account now keeps its email private and blocks command-line pushes that expose it.
- The ruleset `main-protection` allows only rebase merges, which keep each commit's own author.
- After every merge, the new commits' author emails are checked.
