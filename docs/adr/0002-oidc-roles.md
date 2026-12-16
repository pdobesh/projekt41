# ADR 0002: Three OIDC roles instead of stored keys or one role

- Status: Accepted
- Date: 2026-12-13 (proposed), 2026-12-16 (accepted in Phase 7, after every trust policy was used by its workflows)

## Context

GitHub Actions has to plan, apply and clean up AWS resources. The brief forbids AWS keys in the repository and in GitHub Secrets. The repository is public, so workflow logs are public, and every pull request from a branch of this repository runs workflow code. The nightly reaper runs without a human approval.

AWS checks only the claims of the GitHub token that IAM offers as condition keys for this provider: `aud` and `sub` (PLAN.md, section 5). The `sub` says how a job was started: `pull_request`, `ref:refs/heads/main`, or `environment:<name>` for a job in an environment. A pull request's `sub` names no branch and no pull request number, and an environment's `sub` names no branch.

## Decision

Use GitHub's OIDC provider in AWS IAM, with the client ID `sts.amazonaws.com`, and three roles. Each trust policy checks with `StringEquals`:

- `token.actions.githubusercontent.com:aud` = `sts.amazonaws.com`, so the token was issued for AWS STS;
- `token.actions.githubusercontent.com:sub` = exact values, without wildcards. They start with `repo:pdobesh@354404008/projekt41@1495127247:`, the new format with the numeric owner and repository IDs (see the learning log), so a repository created again under the same name does not match.

Sessions last at most one hour.

| Role | Trusted `sub` (after the prefix) | Used by | Can do |
|---|---|---|---|
| `gha-plan` | `pull_request`, `ref:refs/heads/main` | `terraform.yml` (plan), `drift.yml` | read what `infra/` manages; read the state and write its lock file |
| `gha-apply` | `environment:prod` | `terraform.yml` (apply), `session.yml` | change EC2 in eu-north-1 within the guardrails, manage the role and instance profile `lab-node`, write the state |
| `gha-cleanup` | `environment:cleanup` | `reaper.yml` | terminate instances tagged `Project = lab` and write the state; nothing that creates |

### Why three roles and not one

- One role would have to trust every `sub` the workflows use, `pull_request` included. Every pull request from a branch could then change or destroy the lab before anyone reviewed it. With three roles, a pull request gets only `gha-plan`, which can change nothing but the lock file.
- Changes need an environment. Only a job in `prod` gets a token with `environment:prod`, and `prod` waits for the owner's approval and accepts only `main`. Only a job in `cleanup` gets `gha-cleanup`.
- Each role fits one job, so a mistake in one workflow is limited to what that job's role allows.

### What the trust policies cannot pin

The branch of an environment job. Its `sub` has no branch, so "only from `main`" is enforced by the deployment-branch policies of the environments in GitHub, and by the condition `github.ref == 'refs/heads/main'` in the workflows. A custom `sub` template with the ref would move that check into AWS; `bootstrap/README.md` lists it under "Accepted risks".

### Why the reaper runs unattended, with a role that can only destroy

- It exists for a node left running at night, when no one is there to approve. An approval in `cleanup` would make the safety net depend on the owner being awake.
- `gha-cleanup` may terminate only instances tagged `Project = lab` and write the state. An explicit Deny covers every EC2 create, start, import, request and purchase action, IAM writes and `iam:PassRole`, so a later mistaken Allow cannot give it more.
- A reaper run that tries anything else fails, and the failed run is the signal (`reaper.yml`). The most a broken run can do is terminate a lab instance, which the reaper does every night anyway, or overwrite the state, whose earlier versions the bucket keeps for 90 days.

## Evidence (2026-12-15)

- The Phase 1 probe showed the four `sub` values exactly as expected, each with `aud = sts.amazonaws.com` (learning log).
- CloudTrail in eu-north-1 lists 12 `AssumeRoleWithWebIdentity` calls for the three roles. All succeeded, and each role was assumed only with its own `sub`:

  | Role | `sub` context | Calls | Runs |
  |---|---|---|---|
  | `gha-plan` | `pull_request` | 1 | plan of pull request 9 |
  | `gha-plan` | `ref:refs/heads/main` | 5 | 1 plan on `main`, 4 drift checks |
  | `gha-apply` | `environment:prod` | 5 | 1 apply of a reviewed plan, 4 session runs |
  | `gha-cleanup` | `environment:cleanup` | 1 | the reaper |

- No run needed a permission beyond the bootstrap policies. The one denied call, the first `RunInstances` in Phase 5, came from a guardrail that expected the wrong value of `ec2:Owner` (PLAN.md, section 10, issue 16).
- The IAM policy simulator showed an explicit deny for every create call of `gha-cleanup`, and `ec2:TerminateInstances` allowed only on an instance tagged `Project = lab` (Phase 6).
- Not tested live: a token with the wrong `sub`, for example a pull request job asking for `gha-apply`. The plan-mode tests in `bootstrap/tests/` check that each trust policy holds exactly its values with `StringEquals`.

## Consequences

- No long-lived AWS credential is stored in the repository or in GitHub. A leaked run log or a malicious pull request from a branch gets at most a one-hour session of `gha-plan`: it can read the lab's resources, the state and `user_data`, and hold or break the state lock. Fork pull requests get no OIDC token at all.
- The account ID and the state bucket name are not credentials, but they stay out of everything public (PLAN.md, Phase 4, decision (b)).
- The three trust policies must follow GitHub's `sub` format. If GitHub changes it again, every role fails with `Not authorized to perform sts:AssumeRoleWithWebIdentity` until the policies are updated. The Phase 1 probe shows the real values; it was deleted in Phase 7 and can be restored from the history (PLAN.md, Phase 7).
- A new kind of resource in `infra/` usually needs new permissions for `gha-apply` first, through a bootstrap change that the owner applies.
