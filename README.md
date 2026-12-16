# projekt41: Platform without keys

A Terraform-managed AWS base and a GitHub Actions pipeline that never stores an AWS key. Pull requests get a Terraform plan as a comment; changes reach AWS only after an approval in the GitHub environment `prod`. Workflows log in to AWS with OpenID Connect (OIDC), so there is no AWS key in this repository or in GitHub Secrets. One k3s node can be switched on and off, and a nightly job switches it off.

The full plan, phases, decisions and acceptance checks are in [PLAN.md](PLAN.md).

## Architecture

```mermaid
flowchart LR
  subgraph github["GitHub: public repository"]
    direction TB
    wf_pr["Pull request<br/>terraform.yml: checks, plan as a comment"]
    wf_main["Push to main<br/>terraform.yml: plan, approval, apply"]
    wf_session["session.yml<br/>start or stop, approval"]
    wf_reaper["reaper.yml<br/>every night, no approval"]
    wf_drift["drift.yml<br/>every week"]
  end

  subgraph aws["AWS account, eu-north-1"]
    direction TB
    r_plan["gha-plan<br/>read, state lock"]
    r_apply["gha-apply<br/>EC2 and lab-node, within guardrails"]
    r_cleanup["gha-cleanup<br/>terminate only"]
    s3[("S3 state bucket<br/>versioned, TLS only")]
    subgraph vpc["lab-vpc: no inbound rule"]
      k3s["k3s node, m7i-flex.large<br/>exists only during a session"]
    end
    ssm["SSM Session Manager"]
    budget["Budget alerts<br/>5, 10 and 25 USD"]
  end

  owner(["Owner's machine"])

  wf_pr -- "OIDC: pull_request" --> r_plan
  wf_main -- "OIDC: ref main" --> r_plan
  wf_drift -- "OIDC: ref main" --> r_plan
  wf_main -- "OIDC: environment prod" --> r_apply
  wf_session -- "OIDC: environment prod" --> r_apply
  wf_reaper -- "OIDC: environment cleanup" --> r_cleanup
  r_plan & r_apply & r_cleanup --> s3
  r_apply -- "create, destroy" --> k3s
  r_cleanup -- "terminate" --> k3s
  k3s -- "agent, outbound only" --> ssm
  owner -- "port forwarding to 6443" --> ssm
  budget -. "email" .-> owner
```

- **No stored key.** Each workflow job gets a short-lived OIDC token from GitHub. AWS swaps it for a one-hour session of the role whose trust policy names exactly that job's `sub`: a pull request, `main`, or the environment `prod` or `cleanup`. Why three roles: [ADR 0002](docs/adr/0002-oidc-roles.md).
- **Approval before change.** Only jobs in `prod` can assume `gha-apply`, and `prod` waits for the owner's approval and accepts only `main`. The nightly reaper uses `gha-cleanup`, which can only terminate the node.
- **Nothing listens.** The node has no inbound rule, no SSH key and no open port. The only way in is SSM Session Manager: the agent on the node connects out to AWS, and the owner forwards the Kubernetes API port through it.
- **One node, only when needed.** k3s on one EC2 instance instead of Amazon EKS: [ADR 0001](docs/adr/0001-k3s-not-eks.md). `node_enabled` creates or destroys it; every session starts from a fresh install.
- **State.** One S3 bucket with versioning, encryption, TLS only and the S3 lock file. Its name is never committed: workflows read it from a repository secret.

## Workflows

| Workflow | When | Approval | AWS role | What it does |
|---|---|---|---|---|
| `terraform.yml` | Every pull request, and a push to `main` that changes `infra/`, `.trivyignore`, `.terraform-version` or the workflow | Apply only: the owner, in `prod` | `gha-plan`, then `gha-apply` | Format, validate, tests, Trivy and a plan, if one of those paths changed. A pull request gets the plan as a comment, and its job `gate` is the check the merge requires. On `main` the saved plan is applied after the approval, and only if it has changes |
| `session.yml` | By hand, `start` or `stop` | The owner, in `prod` | `gha-apply` | `start` creates the k3s node, `stop` terminates it |
| `reaper.yml` | Every night at 23:00 UTC, or by hand | None (`cleanup`) | `gha-cleanup` | Switches the node off. Fails on purpose if anything else differs from `main` |
| `drift.yml` | Mondays at 06:00 UTC, or by hand | None | `gha-plan` | A refresh-only plan. If something changed outside Terraform, it opens or updates an issue labelled `drift` |

All four share the concurrency group `terraform-lab`: one run at a time, never cancelled by a newer one while it runs. GitHub keeps only the newest waiting run of the group, and a run that waits for its approval holds the group (PLAN.md, section 10, issue 18). Pull request runs of `terraform.yml` are the exception: each pull request has a group of its own, and its plan reads the state without the lock, because it is never applied.

## Start and stop a session

```bash
gh workflow run session.yml --repo pdobesh/projekt41 --ref main -f action=start
```

Approve the run `session: start` on GitHub (**Actions**, the run, **Review deployments**, `prod`). The node was `Ready` 82 seconds after the start in the first session. Then reach it as [docs/access.md](docs/access.md) describes: check that SSM lists it, fetch the kubeconfig, forward port 6443 and run `kubectl`.

Stop it the same day, and approve `session: stop` the same way:

```bash
gh workflow run session.yml --repo pdobesh/projekt41 --ref main -f action=stop
```

The nightly reaper switches off a node that is still running at 23:00 UTC. Do not rely on it: a scheduled run can start late (the first one started 11 hours late) or be replaced in the queue. A merge that changes `infra/` also ends a running session once its apply is approved.

## Cost

| What | Price (eu-north-1, on demand) | When billed |
|---|---|---|
| EC2 `m7i-flex.large` | 0.10175 USD per hour | only while the node runs |
| Public IPv4 address | 0.005 USD per hour | only while the node runs |
| gp3 root volume, 30 GiB | about 0.0034 USD per hour | only while the node exists |
| VPC, subnet, internet gateway, security group, IAM, OIDC | free | always |
| S3 state, SSM parameter reads, one budget | close to zero | always |

A running node costs about 0.11 USD an hour, so two hours a day come to about 7 USD a month. A node forgotten for a month would cost about 80 USD; the nightly reaper and the budget alerts at 5, 10 and 25 USD exist for that. The budget counts gross usage, credits excluded, so the alerts fire on the free plan too. The two sessions on 2026-12-15 kept a node for 38 minutes in total, under 0.08 USD. The account is on the AWS free plan: usage is paid from its credit, and the lab has to finish before the plan ends. An EKS control plane alone would cost 0.10 USD an hour around the clock ([ADR 0001](docs/adr/0001-k3s-not-eks.md)).

Prices checked on 2026-12-15 with the AWS Price List API; PLAN.md, section 7 has the cost model.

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
| 7. Hardening, documentation, acceptance | done 2026-12-16: the OIDC probe deleted, every broad IAM statement commented, ADRs accepted, the acceptance list passed; the understanding check (PLAN.md, section 9) is the owner's |

## Layout

| Path | Purpose |
|---|---|
| `bootstrap/` | Applied once by the owner: state bucket, OIDC provider, the three pipeline roles, budget alerts. See its README |
| `infra/` | The lab: network and k3s-node modules with plan-mode tests, and the environment `lab`. Applied only by the pipeline. See its README |
| `.trivyignore` | Accepted Trivy findings, each with its reason |
| `.github/workflows/` | The four workflows in the table above |
| `docs/access.md` | How to reach the node over SSM only: kubeconfig, port forwarding, `kubectl` |
| `docs/adr/` | Architecture decision records: [0001 k3s, not EKS](docs/adr/0001-k3s-not-eks.md), [0002 three OIDC roles](docs/adr/0002-oidc-roles.md) |
| `docs/learning-log.md` | What went wrong or surprised, and what changed because of it |
| `.claude/agents/public-repo-security.md` | Read-only security review run before every push (see `CLAUDE.md`) |

## Rules for this public repository

- No AWS keys, tokens, Terraform state, plan files or kubeconfig in any commit.
- AWS access from GitHub is OIDC only. The only repository secrets are `ACCOUNT_ID` and `TF_STATE_BUCKET`: identifiers, not credentials, kept secret so that GitHub masks them in the public run log.
- `main` changes only through pull requests, merged with the rebase method once the required check `gate` has passed.
- Every apply is approved by the owner in the `prod` environment.
