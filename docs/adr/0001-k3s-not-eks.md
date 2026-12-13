# ADR 0001: k3s on one EC2 node instead of Amazon EKS

- Status: Proposed (finalize in Phase 7 with measured numbers)
- Date: 2026-12-13

## Context

The brief has to prove Terraform with remote state, CI/CD with OIDC and approval gates, least-privilege IAM, and cost control. It needs a Kubernetes API to reach through SSM, but it runs no application, Flux or monitoring. The AWS account is on the free plan: usage is paid from a limited credit and the plan ends after six months.

## Decision

Run k3s on a single `m7i-flex.large` EC2 instance, created and destroyed by Terraform through `node_enabled`. Do not use Amazon EKS.

## Consequences

- Cost while the node is off is close to zero. An EKS control plane costs about 0.10 USD per hour (about 73 USD per month) before any node, even when idle.
- One node means no high availability. Every session starts from a fresh install, which takes a few minutes.
- The cluster is reached only through SSM port forwarding to port 6443. There is no public endpoint and no inbound security group rule.
- Things EKS would provide are out of scope: managed upgrades, IAM roles for service accounts, managed node groups.
- Moving to EKS later changes `infra/modules/k3s-node`, the IAM permissions of `gha-apply` and `docs/access.md`, but not the pipeline or the OIDC setup.
