# projekt41: Platform without keys

A Terraform-managed AWS base and a GitHub Actions pipeline that never stores an AWS key. Pull requests get a Terraform plan as a comment; changes reach AWS only after an approval in the GitHub environment `prod`. Workflows log in to AWS with OpenID Connect (OIDC), so there is no AWS key in this repository or in GitHub Secrets. One k3s node can be switched on and off, and a nightly job switches it off.

The full plan, phases, decisions and acceptance checks are in [PLAN.md](PLAN.md).

## Status

| Phase | State |
|---|---|
| 0. Prerequisites | done: AWS account and GitHub settings |
| 1. Repository skeleton and OIDC claims probe | done: all four `sub` values confirmed |
| 2. Bootstrap (state bucket, OIDC roles, budget) | applied 2026-12-14; checkpoint passed 2026-12-15 |
| 3. Terraform modules, environment, tests | done 2026-12-15: tests, Trivy and a local plan pass |
| 4. Pipeline and first apply | done 2026-12-15: plan comment, approval in `prod`, apply of the saved plan |
| 5. Session on/off and SSM access | done 2026-12-15: one start/stop cycle; the node was `Ready` 82 s after the start |
| 6. Reaper and drift | done 2026-12-15: the reaper ended a running node; drift found a tag added by hand and opened an issue |
| 7. Hardening, documentation, acceptance | not started |

## Layout

| Path | Purpose |
|---|---|
| `bootstrap/` | Applied once by the owner: state bucket, OIDC provider, the three pipeline roles, budget alerts. See its README |
| `infra/` | The lab: network and k3s-node modules with plan-mode tests, and the environment `lab`. Applied only by the pipeline (Phase 4). See its README |
| `.trivyignore` | Accepted Trivy findings, each with its reason |
| `.github/workflows/terraform.yml` | Pull requests: checks and the plan as a comment. `main`: the plan, the owner's approval, then the apply of exactly that plan |
| `.github/workflows/session.yml` | Manual start and stop of the k3s node, approved by the owner |
| `.github/workflows/reaper.yml` | Every night at 23:00 UTC: switches the node off, unattended, with a role that can only terminate it |
| `.github/workflows/drift.yml` | Every Monday: a refresh-only plan; on drift it opens or updates an issue labelled `drift` |
| `.github/workflows/oidc-claims.yml` | Temporary probe that prints the decoded OIDC token claims (never the token) |
| `docs/access.md` | How to reach the node over SSM only: kubeconfig, port forwarding, `kubectl` |
| `docs/learning-log.md` | What went wrong or surprised, and what changed because of it |
| `docs/adr/` | Architecture decision records |
| `.claude/agents/public-repo-security.md` | Read-only security review run before every push (see `CLAUDE.md`) |

## Rules for this public repository

- No AWS keys, tokens, Terraform state, plan files or kubeconfig in any commit.
- `main` changes only through pull requests, merged with the rebase method.
- Every apply is approved by the owner in the `prod` environment.
