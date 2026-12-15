# Learning log

Newest entry first. Each entry: what happened, why, what changed.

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

**What changed.** The trust policies in `bootstrap/` are built from the observed values, not from documentation examples. The probe workflow stays available for debugging.

## 2026-12-13: A GitHub merge commit exposed the account email

**What happened.** The first pull request was merged on GitHub with the merge-commit method. GitHub authored that commit with the account's primary email, although every local commit used the noreply address.

**Why.** GitHub creates merge and squash commits itself and uses the account email unless the account keeps its email private. The pre-push security review cannot see this commit, because it does not exist until after the merge.

**What changed.**

- The repository was deleted and created again, so the commit is gone. Its ID changed, so the expected OIDC `sub` changed too.
- The account now keeps its email private and blocks command-line pushes that expose it.
- The ruleset `main-protection` allows only rebase merges, which keep each commit's own author.
- After every merge, the new commits' author emails are checked.
