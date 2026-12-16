# ADR 0001: k3s on one EC2 node instead of Amazon EKS

- Status: Accepted
- Date: 2026-12-13 (proposed), 2026-12-16 (accepted in Phase 7, with the numbers measured in Phases 5 and 6)

## Context

The brief has to prove Terraform with remote state, CI/CD with OIDC and approval gates, least-privilege IAM, and cost control. It needs a Kubernetes API to reach through SSM, but it runs no application, Flux or monitoring. The AWS account is on the free plan: usage is paid from a limited credit (100 USD at sign-up, up to 200 USD), and the plan ends after six months.

Prices in eu-north-1, on demand, checked on 2026-12-15 (the EKS page, and the AWS Price List API for the rest):

| Item | Price |
|---|---|
| Amazon EKS cluster, standard support | 0.10 USD per hour, about 73 USD per month, for the control plane alone; nodes cost extra |
| EC2 `m7i-flex.large` (2 vCPU, 8 GiB) | 0.10175 USD per hour |
| Public IPv4 address | 0.005 USD per hour |
| gp3 storage | 0.0836 USD per GiB and month, so 30 GiB cost about 0.0034 USD per hour |

## Decision

Run k3s on a single `m7i-flex.large` EC2 instance, created and destroyed by Terraform through `node_enabled`. Do not use Amazon EKS.

## Consequences

- **Cost.** A running node costs about 0.11 USD an hour: the instance, its public IPv4 address and its 30 GiB gp3 root volume. While the node is off, nothing in the lab bills by the hour. An EKS control plane would bill 0.10 USD an hour even when idle, before any node: about 73 USD a month, so the 100 USD sign-up credit would last about six weeks.
- **Measured.** The first session (Phase 5) was `Ready` 82 seconds after `session.yml start` was dispatched: 25 s until the approved job started, 30 s until the instance launched, 27 s until k3s reported `Ready`. The plan had expected about three minutes. The two sessions on 2026-12-15 kept a node for 26 and 12 minutes, together under 0.08 USD. Because a node is ready this fast, it can stay off between sessions.
- **No high availability.** One node, recreated for every session from a fresh install. Nothing on it survives a stop: no persistent volume, a new cluster CA and a new kubeconfig every time.
- **Access.** The cluster is reached only through SSM port forwarding to port 6443. There is no public endpoint and no inbound security group rule.
- **Out of scope.** Managed upgrades, IAM roles for service accounts or EKS Pod Identity, and managed node groups would come with EKS. The lab does not need them.
- **Later briefs.** k3s serves the standard Kubernetes API, so what Brief 2 adds (PLAN.md, section 11) is plain Kubernetes. One node is enough for it, as the plan assumes.
- **Moving to EKS later** changes `infra/modules/k3s-node`, the IAM permissions of `gha-apply` and `docs/access.md`, but not the pipeline or the OIDC setup.

## Revisit when

- the work needs more than one node, high availability or managed upgrades;
- the account leaves the free plan, and the cost of an always-on control plane is weighed again.
