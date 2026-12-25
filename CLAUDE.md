# terraform-azure-live

The deployed environments, with Terragrunt. `dev/` and `prod/` hold one unit (folder with `terragrunt.hcl`) per resource; `_envcommon/*.hcl` are the shared recipes; `root.hcl` sets state and the azurerm provider; `common.hcl` pins `module_version` (modules repo tag). `gitops/dev/` is what ArgoCD syncs. `bootstrap/` holds the one-time scripts the student runs.

## Key ideas

- **The folder name is the key:** a unit's settings are picked from a map in `env.hcl` or `_envcommon/*.hcl` by its folder name (for example `role-assignments/<name>`, `platform/<name>`).
- **`deploy_aks` feature flag:** AKS, its node pools, AKS role assignments and the Helm units are excluded from apply and destroy unless it's set. Plans always include them.
- `dependency` blocks pass outputs; `mock_outputs` are allowed for `validate` and `plan` only. `dependencies` blocks are ordering only.
- Nothing builds if what it depends on failed.
- **Commit every unit's `.terraform.lock.hcl`.** Never commit `.terragrunt-cache/`.
- No IDs in code: people come from GitHub environment variables (`AKS_READER_PRINCIPAL_ID`, `INFRA_PRINCIPAL_ID`).

## Checks (local, read-only)

```
terragrunt hcl fmt --check
ARM_SUBSCRIPTION_ID=00000000-0000-0000-0000-000000000000 terragrunt hcl validate --working-dir dev
ARM_SUBSCRIPTION_ID=00000000-0000-0000-0000-000000000000 terragrunt hcl validate --working-dir prod
```

## Deploying (GitHub UI → Actions; the student runs them)

| Workflow | Inputs |
|---|---|
| Terragrunt plan | branch, environment, directory (`.` or a folder such as `role-assignments`, `platform`). No `deploy_aks` box. |
| Terragrunt apply | same + **deploy_aks** when AKS-related units are included |
| Terragrunt destroy | same + a typed confirmation (`destroy dev`) |

Prod runs only from `main` and needs approval. Read a run: `gh run view ID --log | grep -E "Plan:|No changes|Apply complete"`.

## PRs

Require one approval from the CODEOWNER (the colleague) and up-to-date branches: after one PR merges, run `gh pr update-branch N` on the next. A changed bootstrap script runs **after** its PR is merged, from `main`.

## Phase 2: ArgoCD and monitoring (dev)

- Terraform installs only ArgoCD (`dev/platform/argocd`) and the root app (`dev/platform/argocd-apps`) through `_envcommon/helm-release.hcl`. Chart versions are in `dev/env.hcl` under `platform`, settings in each unit's `values.yaml`. Changes there need plan and apply of `platform`.
- ArgoCD syncs `gitops/dev/*.yaml` (Prometheus, Loki, Alloy, Grafana): a merge is enough, applied within about 3 minutes. `python-demo-app.yaml` is view only: never Sync it.
- From scratch: apply `role-assignments`, wait about 5 minutes for RBAC to reach AKS, then apply `platform`.
- Look up chart versions from the chart repository's `index.yaml`; never guess.
- Debugging: `kubectl get applications -n argocd`; `kubectl describe pod` (OOMKilled/137 = memory, Error/1 = read logs); `kubectl logs POD -c CONTAINER --previous`; compare with the chart's templates.

## Project rules (all four repos)

This is a beginner DevOps learning project built from a teacher's brief. Explain plainly and step by step before doing anything.

- **Azure resources are created only by GitHub Actions.** Never locally, never by a script. Only exceptions: the Terraform state storage (`rg-tfstate`) and the bootstrap scripts, which the student runs.
- **Never run a local `apply` or `destroy`.** Read-only commands (`az ... show/list`, `kubectl get/describe/logs`, `validate`, `test`, plans) are fine.
- **Plan before every apply**, and read the plan with the student.
- **Ask before installing anything.**
- **The student merges PRs, pushes tags, creates releases and runs pipelines and bootstrap scripts.** Claude prepares branches and PRs and gives the exact commands.
- **This repo is public:** no secrets, and no private IDs (email, subscription, tenant or object IDs) in code, docs or outputs. Object IDs go in GitHub environment variables.
- Pin everything: module and workflow versions, actions by commit SHA, tools, chart versions. "Latest" is never used.
- Subscription **lopez-test**, region **eastus2**.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; PR bodies end with `🤖 Generated with [Claude Code](https://claude.com/claude-code)`.
- Don't run commands or deploy configurations you don't understand (teacher, Section 13).

The other repos: `terraform-azure-modules` (modules), `terraform-azure-live` (environments), `github-reusable-workflows` (shared CI/CD), `python-demo-app` (the app). They live side by side in `~/azure-platform`.
