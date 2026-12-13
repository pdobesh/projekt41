# ADR 0002: Three OIDC roles instead of stored keys or one role

- Status: Proposed (finalize in Phase 7 after the trust policies are tested)
- Date: 2026-12-13

## Context

GitHub Actions has to plan, apply and clean up AWS resources. The brief forbids AWS keys in the repository and in GitHub Secrets. The repository is public, so workflow logs are public and any pull request can run workflow code once approved. The nightly reaper runs without a human approval.

## Decision

Use the GitHub OIDC provider in AWS IAM and three roles, each trusted for one exact `sub` and `aud = sts.amazonaws.com`:

| Role | Trusted `sub` | Can do |
|---|---|---|
| `gha-plan` | `...:pull_request` and `...:ref:refs/heads/main` | read everything Terraform refreshes; read and lock the state |
| `gha-apply` | `...:environment:prod` | change what `infra/` manages, in one Region; write the state |
| `gha-cleanup` | `...:environment:cleanup` | terminate the tagged node and write the state; nothing that creates |

The `sub` values use the new format with numeric owner and repository IDs (see the learning log).

## Consequences

- No long-lived AWS credential exists anywhere. A leaked workflow log or a malicious pull request gets at most a one-hour session of `gha-plan`, which is read-only.
- `gha-apply` is reachable only from a job in environment `prod`, which needs the owner's approval and accepts only branch `main`.
- The reaper needs no approval because its role cannot create anything.
- Three trust policies must be kept in step with GitHub's `sub` format. If GitHub changes it again, every role fails until the policies are updated; the `oidc-claims` workflow shows the real values.
- Adding a new kind of resource to `infra/` usually means adding permissions to `gha-apply` first.
