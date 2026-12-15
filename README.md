# projekt41: Platform without keys

A Terraform-managed AWS base and a GitHub Actions pipeline that never stores an AWS key. Pull requests get a Terraform plan as a comment; changes reach AWS only after an approval in the GitHub environment `prod`. Workflows log in to AWS with OpenID Connect (OIDC), so there is no AWS key in this repository or in GitHub Secrets. One k3s node can be switched on and off, and a nightly job switches it off.

The full plan, phases, decisions and acceptance checks are in [PLAN.md](PLAN.md).

## Status

| Phase | State |
|---|---|
| 0. Prerequisites | done: AWS account and GitHub settings |
| 1. Repository skeleton and OIDC claims probe | done: all four `sub` values confirmed |
| 2. Bootstrap (state bucket, OIDC roles, budget) | applied 2026-12-14; checkpoint passed 2026-12-15 |
| 3. Terraform modules, environment, tests | done 2026-12-15: tests, Trivy and a local plan pass; nothing applied yet |
| 4 to 7 | not started |

## Layout

| Path | Purpose |
|---|---|
| `bootstrap/` | Applied once by the owner: state bucket, OIDC provider, the three pipeline roles, budget alerts. See its README |
| `infra/` | The lab: network and k3s-node modules with plan-mode tests, and the environment `lab`. Applied only by the pipeline (Phase 4). See its README |
| `.trivyignore` | Accepted Trivy findings, each with its reason |
| `.github/workflows/oidc-claims.yml` | Temporary probe that prints the decoded OIDC token claims (never the token) |
| `docs/learning-log.md` | What went wrong or surprised, and what changed because of it |
| `docs/adr/` | Architecture decision records |
| `.claude/agents/public-repo-security.md` | Read-only security review run before every push (see `CLAUDE.md`) |

## Rules for this public repository

- No AWS keys, tokens, Terraform state, plan files or kubeconfig in any commit.
- `main` changes only through pull requests, merged with the rebase method.
- Every apply is approved by the owner in the `prod` environment.
