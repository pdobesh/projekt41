# projekt41

Learning project "Brief 1: Platform without keys". The plan, phases and decisions are in PLAN.md.

This repository is **public**. Every commit on every branch is published and stays in history.

## Security gate

- Run the `public-repo-security` subagent (`.claude/agents/public-repo-security.md`):
  - before every `git push`, on the commits being pushed and the working tree;
  - before a commit that touches `.github/workflows/`, `bootstrap/`, `infra/`, `.gitignore` or this file;
  - after a change to the GitHub repository settings (environments, branch protection, Actions permissions).
- Verdict BLOCK: do not commit or push. Tell the owner every BLOCK finding and propose the fix.
- Verdict WARN: tell the owner the findings and push only after the owner agrees.
- Verdict PASS: go ahead, and say in one line that the check passed.
- If the agent reports that a secret is already on GitHub, the first step is to revoke or rotate it. Rewriting history comes after and is the owner's decision.

## Never commit

- AWS access keys, any token or password, private keys.
- Terraform state, plan files, `bootstrap/terraform.tfvars`.
- A kubeconfig or `k3s.yaml`.
- The owner's personal email address. Commits use the GitHub noreply address set in the local git config.

## Conventions

- `main` is protected by the ruleset `main-protection`. Work on a branch and merge through a pull request; direct pushes to `main` are rejected.
- Merge pull requests with the rebase method only (`gh pr merge --rebase`); the ruleset allows nothing else. GitHub authors merge and squash commits itself, and that once put the owner's account email into public history. After every merge, check the new commits' author emails.
- The environments `prod` and `cleanup` accept deployments only from `main`.
- Repository files are written in English.
- AWS access in CI is OIDC only. No AWS secrets in GitHub Secrets; role ARNs and the bucket name are repository variables.
- Owner-only steps in PLAN.md (AWS account, bootstrap apply, GitHub settings, approvals) are not done by Claude unless the owner asks.
