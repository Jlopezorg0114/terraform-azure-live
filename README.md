# terraform-azure-live

The **real Azure environments** (dev and prod), built with **Terragrunt** from the versioned modules in [`terraform-azure-modules`](https://github.com/jlopezorg0114/terraform-azure-modules).

The modules say **what** a resource looks like. This repo says **which** resources each environment has, with **which values**, in **which order**, and **where** their state is stored.

## Directory structure

```
terraform-azure-live/
├── root.hcl                  Shared by every component: state backend, provider, common inputs
├── common.hcl                Project-wide values: project name, region, module version, tags
├── _envcommon/               Shared recipes, one per component type (written once)
│   ├── resource-group.hcl
│   ├── vnet.hcl  subnet.hcl  nsg.hcl  nsg-rule.hcl
│   ├── route-table.hcl  route.hcl
│   ├── subnet-nsg-association.hcl  subnet-route-table-association.hcl
│   └── managed-identity.hcl  container-registry.hcl  role-assignment.hcl  kubernetes-cluster.hcl
├── dev/
│   ├── env.hcl               Dev's own values (environment name, address ranges, subnets)
│   ├── resource-group/
│   │   ├── terragrunt.hcl    Includes root.hcl + the recipe; nothing duplicated
│   │   └── .terraform.lock.hcl
│   └── network/
│       ├── vnet/
│       ├── subnets/{aks,endpoints}/
│       ├── nsgs/{aks,endpoints}/
│       ├── nsg-rules/{aks-allow-web-inbound, endpoints-allow-https-from-vnet,
│       │              endpoints-deny-other-vnet-inbound}/
│       ├── route-table/
│       ├── routes/{default-to-internet, block-other-environment}/
│       ├── nsg-associations/{aks,endpoints}/
│       └── route-table-associations/{aks,endpoints}/
│   ├── identities/aks/       Managed identity for the AKS control plane
│   ├── acr/                  Container registry
│   ├── role-assignments/{aks-network-contributor-subnet,
│   │                     aks-network-contributor-route-table, aks-kubelet-acr-pull}/
│   ├── aks/                  Kubernetes cluster + its system-only node pool
│   └── aks-node-pools/apppool/  The app's node pool
├── prod/                     Same layout as dev, with prod's values
└── bootstrap/                One-time manual setup (see bootstrap/README.md)
    ├── bootstrap-state.sh
    └── register-providers.sh
```

### How a component is put together

```
dev/resource-group/terragrunt.hcl
   ├── include root.hcl                  -> state in tfstate-dev/resource-group/terraform.tfstate,
   │                                        azurerm provider, location, tags
   └── include _envcommon/resource-group.hcl
          ├── module: terraform-azure-modules//modules/resource-group?ref=v0.0.1
          └── name:   rg-<project>-<env>-<region>  ->  rg-lopez-dev-eus2
                       (reads common.hcl and dev/env.hcl)
```

## Environments

| | dev | prod |
|---|---|---|
| Resource group | `rg-lopez-dev-eus2` | `rg-lopez-prod-eus2` |
| VNet range | `10.10.0.0/16` | `10.20.0.0/16` |
| State container | `tfstate-dev` | `tfstate-prod` |
| Region | eastus2 | eastus2 |

Naming convention: `<type>-<project>-<environment>-<region>`.

## Network design

```
vnet-lopez-<env>-eus2          10.10.0.0/16 (dev) | 10.20.0.0/16 (prod)
├── snet-aks        x.x.1.0/24   AKS nodes (pods use a separate overlay range)
│     nsg-...-aks        100  Allow TCP 80,443 from Internet (app load balancer)
└── snet-endpoints  x.x.2.0/24   private endpoints; Microsoft.Storage service endpoint
      nsg-...-endpoints  100  Allow TCP 443 from VirtualNetwork
                         4000 Deny everything else from VirtualNetwork
rt-lopez-<env>-eus2 (attached to both subnets)
      default-to-internet      0.0.0.0/0                 -> Internet
      block-other-environment  the other env's /16 range -> None (dropped)
```

### "The folder name is the key"

Components of the same type share one recipe in `_envcommon/`, and the **folder name** selects the values:

| Folder | Recipe looks up |
|---|---|
| `network/subnets/aks/` | `subnets["aks"]` in `env.hcl` |
| `network/nsg-rules/aks-allow-web-inbound/` | `rules["aks-allow-web-inbound"]` in `_envcommon/nsg-rule.hcl` |
| `network/routes/default-to-internet/` | `routes["default-to-internet"]` in `_envcommon/route.hcl` |
| `network/nsg-associations/aks/` | `subnets/aks` + `nsgs/aks` |

So every component file is the same two `include` blocks, and dev and prod differ **only** in `env.hcl`. To add a subnet: add it to both `env.hcl` files, then copy any subnet folder under the new name (plus its NSG and association folders).

### Build order

Set by `dependency` blocks in the recipes. Terragrunt runs them in this order, and skips anything whose dependency failed:

```
resource-group -> vnet -> subnets ──────────┐
resource-group -> nsgs -> nsg-rules         ├─> nsg-associations
                    └───────────────────────┘
resource-group -> route-table -> routes     ┌─> route-table-associations
                         └──────────────────┘
```

Every dependency has `mock_outputs` (placeholder values) so a whole environment can be **planned** before anything exists. They are allowed **only** for `validate` and `plan`, never for `apply`.

## Technologies

Terraform 1.17, Terragrunt 1.2, azurerm provider 4.x (locked to an exact version per component), Azure CLI.

## Prerequisites

1. The one-time bootstrap is done (`bootstrap/README.md`): state storage, and the Azure resource providers.
2. Terraform >= 1.17 and Terragrunt >= 1.2 (enforced by `root.hcl`).
3. Azure CLI, logged in to **lopez-test**.

## Configuration and authentication

| Setting | Where it comes from |
|---|---|
| Subscription | Environment variable `ARM_SUBSCRIPTION_ID`. **Required**: Terragrunt stops if it's missing, so it never uses a subscription by accident. |
| Azure sign-in (local) | Your `az login` session |
| Azure sign-in (GitHub Actions) | OIDC federated credentials, no stored secrets (Section 5) |
| State access | Entra ID (`use_azuread_auth = true`); needs **Storage Blob Data Contributor** on the state account |
| Module version | `module_version` in `common.hcl` |

No secrets are stored in this repo.

## How it's run

**All changes to Azure are made by GitHub Actions** (Section 5). Locally, only read-only commands are used:

```
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)

cd dev/resource-group
terragrunt plan -lock=false            # preview one component

cd ../..
terragrunt run --all --working-dir dev -- plan -lock=false   # preview a whole environment, in dependency order

terragrunt hcl fmt --check             # formatting
terragrunt hcl validate                # HCL is valid
```

### Lock files

Each component commits its `.terraform.lock.hcl`, which pins the provider to an exact version with checksums for macOS (`darwin_arm64`) and the GitHub runners (`linux_amd64`). To upgrade the provider on purpose:

```
terragrunt run -- init -upgrade
terragrunt run -- providers lock -platform=darwin_arm64 -platform=linux_amd64
```

Then review the plan and the lock file change in a pull request.

## Troubleshooting

| Problem | Fix |
|---|---|
| `Required environment variable ARM_SUBSCRIPTION_ID - not found` | `export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)` |
| `flag provided but not defined: -platform` (or another Terraform flag) | Put Terraform's own flags after `--`: `terragrunt run -- providers lock -platform=...` |
| `AuthorizationPermissionMismatch` reading state | Your identity needs **Storage Blob Data Contributor** on `stlopeztfstate001` |
| `MissingSubscriptionRegistration` | Run `bootstrap/register-providers.sh` |
| `state blob is already locked` | Another run is in progress. Wait. If a crashed run left the lock, use `terragrunt run -- force-unlock <LOCK_ID>`, carefully. |
| Old module code is used after changing `module_version` | Delete the component's `.terragrunt-cache/` folder and plan again |
| `Required plugins are not installed` / provider checksum mismatch in a local plan | A stale `.terragrunt-cache/` from an older lock file. Delete that unit's `.terragrunt-cache/` and plan again |
| `CanceledAndSupersededDueToAnotherOperation` on a subnet association | Two units changed the same subnet at once (NSG + route table association). Re-run the apply: finished units show no changes, the cancelled one is added. Check afterwards that both are attached: `az network vnet subnet show ... --query "{nsg:networkSecurityGroup.id, rt:routeTable.id}"` |
| `BLOCKED: AKS ... not applied until the presentation` | The AKS safety lock. Apply/destroy only with the **deploy_aks** box ticked (plan always includes AKS) |
| `403 ... ABAC condition that is not fulfilled` when creating a role assignment | The pipeline may grant only the roles listed in `bootstrap/oidc-setup.sh`. Add the role there, re-run the script, then re-run the job |
| AKS: `NotAvailableForSubscription` or a quota error for the VM size | Check before choosing a size: `az vm list-skus -l eastus2 --size Standard_D2pls --all -o table` and `az vm list-usage -l eastus2 -o table`. Pick an offered size with enough vCPU quota |
| The prod run sits at **Waiting** | The prod environment needs a reviewer: open the run, **Review deployments**, approve |
| Helm unit: `Forbidden` / `User ... cannot list resource` | Azure RBAC can take a few minutes to reach the cluster after `infra-aks-cluster-admin` is created. Wait 5 minutes, **Re-run failed jobs** |
| Helm unit: `exec: "kubelogin": executable file not found` | The workflow must be on github-reusable-workflows **v2.7.0** or later (installs kubelogin) |
| An ArgoCD app shows **OutOfSync** or **Degraded** | `kubectl -n argocd get applications`, then open the app in the UI for the error. `python-demo-app` is view only: OutOfSync there is expected, never press Sync |
| A PR can't merge although CI passed and it's approved | The ruleset requires an up-to-date branch: `gh pr update-branch <N>`, wait for CI, merge |

## Destroying

Resources are deleted only by the **Terragrunt destroy** workflow (`.github/workflows/terragrunt-destroy.yml`): same input checks as apply, plus a typed confirmation (`destroy dev/acr`, or `destroy dev` for the whole environment), in reverse dependency order; prod needs `main` and an approval. AKS and its AcrPull role are only included when **deploy_aks** is ticked. Steps for removing AKS after the presentation: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#running-it-cost-control). The state storage in `rg-tfstate` is kept until the very end of the project (see `bootstrap/README.md`).

## Platform components

| Unit | Dev | Prod |
|---|---|---|
| `identities/aks` | `id-lopez-dev-eus2-aks` | `id-lopez-prod-eus2-aks` |
| `acr` | `acrlopezdeveus2` (Basic) | `acrlopezprodeus2` (Basic) |
| `aks` | `aks-lopez-dev-eus2`, 1 x Standard_D2als_v7 | `aks-lopez-prod-eus2`, 2 x Standard_D2als_v7 |

Role assignments (smallest possible scope, defined in `_envcommon/role-assignment.hcl`):

| Folder | Who | Role | On |
|---|---|---|---|
| `aks-network-contributor-subnet` | AKS identity | Network Contributor | the AKS subnet |
| `aks-network-contributor-route-table` | AKS identity | Network Contributor | the route table |
| `aks-kubelet-acr-pull` | AKS nodes (kubelet identity) | AcrPull | the registry |

AKS waits (`dependencies` block) until its subnet's NSG and route table are attached and both Network Contributor assignments exist.

**VM size:** this subscription has 0 vCPU quota for B-series v2 in eastus2, so the nodes use `Standard_D2als_v7` (2 vCPU / 4 GiB, ~$59/month each). Set in `env.hcl` under `aks`.

### AKS is not applied until the presentation

`aks`, its app pool (`aks-node-pools/apppool`) and the role assignments that need it (`aks-kubelet-acr-pull`, `github-app-aks-user`, `github-app-aks-writer`, `user-aks-reader`) define a `deploy_aks` feature flag (default `false`):

| Command | Flag off (default) | `--feature deploy_aks=true` |
|---|---|---|
| `plan` | runs | runs |
| `run --all ... apply` | unit is **Excluded** | runs |
| `apply` in `aks/` | **fails** with "BLOCKED" | runs |

## Phase 2: ArgoCD and monitoring (dev only)

Terraform installs **only ArgoCD**. ArgoCD then installs everything else from Git (GitOps):

```
dev/platform/argocd       Terraform + Helm -> Argo CD (namespace argocd)
dev/platform/argocd-apps  Terraform + Helm -> root Application "platform-dev"
                                               watches gitops/dev on main
gitops/dev/*.yaml         ArgoCD -> kube-prometheus-stack, Loki, Alloy (namespace monitoring,
                                    on the obspool node pool)
gitops/dev/values/*.yaml  our values.yaml for each of those Helm charts
                                    python-demo-app (view only; CD deploys it)
```

- Chart and version per unit: `dev/env.hcl` under `platform`. Settings: the unit's `values.yaml`. Everything is pinned.
- Both units use `_envcommon/helm-release.hcl` (module `helm-release`). It generates the `helm` provider: the cluster's address and CA from `azurerm_kubernetes_cluster`, sign-in with **kubelogin** using the job's `az login` (the workflows install kubelogin).
- Gated by **deploy_aks** like AKS. They wait for the app pool and `role-assignments/infra-aks-cluster-admin`.
- New role assignments: **AKS RBAC Cluster Admin** for the student (`user-aks-cluster-admin`, from `AKS_READER_PRINCIPAL_ID`) and for the infra pipeline (`infra-aks-cluster-admin`, from `INFRA_PRINCIPAL_ID`, set by `bootstrap/oidc-setup.sh`).
- **Observability node pool** `aks-node-pools/obspool` (1 node): label `workload=observability` and taint `workload=observability:NoSchedule`. Monitoring pods choose it with a `nodeSelector` and are allowed on it by a matching `toleration`; other pods stay off. DaemonSets that tolerate every taint (node-exporter, Cilium, CSI drivers) still run on every node.
- **No public IPs.** Open the UIs with port-forward:

```
kubectl port-forward -n argocd svc/argocd-server 8080:80
kubectl port-forward -n monitoring svc/kps-grafana 3000:80
```

Passwords are generated inside the cluster (`argocd-initial-admin-secret`, Secret `kps-grafana` in `monitoring`). Comments in `dev/platform/argocd/values.yaml` and `gitops/dev/kube-prometheus-stack.yaml` show how to read them.

## Deploying (GitHub Actions)

Azure resources are created **only** by GitHub Actions, never from a laptop.
There are two separate, manually started workflows:

| Workflow | Does |
|---|---|
| **Terragrunt plan** (`terragrunt-plan.yml`) | Shows what would change. Changes nothing. |
| **Terragrunt apply** (`terragrunt-apply.yml`) | Makes the changes. Run the plan first and read it. |

Each is a short file that only collects the choices and calls the shared,
versioned workflow in `github-reusable-workflows` (`@v2.2.0`).

Actions tab -> pick the workflow -> **Run workflow**:

| Choice | Meaning |
|---|---|
| Use workflow from | The branch to run from (any branch for dev; **main only** for prod) |
| Environment | `dev` or `prod` |
| Directory | A folder **inside** the environment: `resource-group`, `network/vnet`, `network` (all 15 network units), or `.` (the whole environment) |

Or from a terminal:

```bash
gh workflow run terragrunt-plan.yml  --ref main -f environment=dev -f directory=resource-group
gh workflow run terragrunt-apply.yml --ref main -f environment=dev -f directory=resource-group
gh run watch    # follow the latest run live
```

Validation (shared `validate-terragrunt-target` action, before any Azure
sign-in): the directory is joined to the chosen environment, so it can't
point at the other one; it must exist and contain Terragrunt units; `..`,
odd characters and directories starting with an environment folder are
refused; prod is refused unless the branch is `main`.

Protection: the `prod` GitHub environment only accepts `main` and requires
approval by a reviewer before every prod job (plan and apply). `dev` runs
without approval. Applies to one environment never overlap. AKS stays
excluded from apply (`deploy_aks` feature flag).

Sign-in: OIDC with federated credentials (`bootstrap/oidc-setup.sh`), one
Azure identity per environment, no client secret anywhere.

## Architecture (Section 7)

Every resource, why it exists, how the resources talk to each other, the
build order and the cost controls: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Governance (Section 6)

`main` is protected: changes only through pull requests, with 1 code-owner
approval and a green **CI** check (`terragrunt hcl fmt --check` +
`terragrunt hcl validate`, no Azure sign-in). Force pushes and deleting
`main` are blocked, for admins too. Production runs only from `main`, after
manual approval. Details, the step-by-step workflow and the GitHub Free plan
limits: [docs/GOVERNANCE.md](docs/GOVERNANCE.md).

