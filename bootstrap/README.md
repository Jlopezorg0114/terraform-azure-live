# Bootstrap: Terraform state storage

**One-time, manual setup.** Everything else in Azure is created by Terraform/Terragrunt through GitHub Actions. This is the documented exception the project brief allows: *"Document any one-time authentication and state backend bootstrap requirements."*

## Why it's manual

Terraform keeps its **state**, a record of everything it created, in an Azure Storage account. Terraform can't create the storage it needs *before* it can run, so this storage is created once, by hand, with `bootstrap-state.sh`.

## What it creates

Subscription **lopez-test**, region **eastus2**:

| Item | Name | Purpose |
|---|---|---|
| Resource group | `rg-tfstate` | Holds only the state storage, separate from dev and prod |
| Storage account | `stlopeztfstate001` | Stores the state files |
| Container | `tfstate-dev` | Dev state only |
| Container | `tfstate-prod` | Prod state only (isolated from dev) |
| Role assignment | Storage Blob Data Contributor, for the person running the script | Read/write state with your Entra ID sign-in (local plans) |
| Lock | `lock-tfstate-do-not-delete` (CanNotDelete) on `rg-tfstate` | Prevents accidental deletion of the state |

### Security settings

| Setting | Value | Why |
|---|---|---|
| Shared keys | **off** | No master password; access only through Entra ID and roles |
| Public blob access | off | Nothing is readable anonymously |
| HTTPS only / TLS | on / 1.2 | Encrypted, modern connections only |
| Cross-tenant replication | off | Data can't be copied to another organization |
| Public network access | on | GitHub-hosted runners change IP addresses; every request still needs Entra ID |
| Blob versioning | on | Every previous version of a state file is kept, so a damaged state can be restored |
| Soft delete | 30 days | Deleted state files and containers can be restored |
| Replication | Standard_LRS | Cheapest; state is tiny and versioned |

**Cost:** state files are a few KB each, so this is well under $1 per month.

## How state works here

- **Remote state:** stored in the storage account, not on a laptop or a throwaway runner.
- **State isolation:** one container per environment (`tfstate-dev`, `tfstate-prod`), and one state file per component inside it (e.g. `network/vnet/terraform.tfstate`). A mistake in one component can't damage another's state.
- **State locking:** while Terraform runs, it puts a *lease* (a lock) on the state file. A second run waits or fails instead of overwriting it. This is automatic.

## Run it

Prerequisites: Azure CLI, logged in (`az login`), Owner on lopez-test.

```
cd ~/azure-platform/terraform-azure-live
./bootstrap/bootstrap-state.sh
```

The script refuses to run on any subscription other than lopez-test, shows what it will create, and waits for you to type `yes`. It is safe to run again: existing items are kept.

## Check it worked

```
az group show -n rg-tfstate --query "{name:name, location:location}" -o table
az storage account show -n stlopeztfstate001 -g rg-tfstate \
  --query "{tls:minimumTlsVersion, sharedKey:allowSharedKeyAccess, publicBlob:allowBlobPublicAccess}" -o table
az storage container list --account-name stlopeztfstate001 --auth-mode login --query "[].name" -o tsv
az lock list -g rg-tfstate --query "[].{name:name, level:level}" -o table
```

## Terraform backend settings

Used by the root `terragrunt.hcl`:

```hcl
resource_group_name  = "rg-tfstate"
storage_account_name = "stlopeztfstate001"
container_name       = "tfstate-dev"     # or "tfstate-prod"
key                  = "<component path>/terraform.tfstate"
use_azuread_auth     = true              # shared keys are off
```

## Troubleshooting

| Problem | Fix |
|---|---|
| `SubscriptionNotFound` from `check-name` | Microsoft.Storage wasn't registered yet. The script registers it first; run it again. |
| "name is already taken" | Storage account names are global. Change `STORAGE_ACCOUNT` at the top of the script (and in the root `terragrunt.hcl`). |
| Container creation keeps retrying | New role assignments take a few minutes to apply. The script retries for 5 minutes; if it still fails, run it again later. |
| `AuthorizationPermissionMismatch` when Terraform reads state | Your identity (or the pipeline's) is missing `Storage Blob Data Contributor` on the account. |
| `KeyBasedAuthenticationNotPermitted` | Something tried to use a shared key. Set `use_azuread_auth = true` in the backend. |

## Step 2: register the Azure resource providers

Azure services ("resource providers") start switched **off** in a new subscription. Creating a VNet, for example, fails with `MissingSubscriptionRegistration` until `Microsoft.Network` is registered. `register-providers.sh` switches on the ones this project uses:

| Provider | Used for |
|---|---|
| Microsoft.Storage | Storage accounts |
| Microsoft.Network | VNets, subnets, NSGs, route tables, load balancers |
| Microsoft.ManagedIdentity | Managed identities |
| Microsoft.ContainerRegistry | ACR |
| Microsoft.ContainerService | AKS |
| Microsoft.Compute | AKS node VMs and disks |
| Microsoft.OperationalInsights | Log Analytics (optional AKS monitoring) |

It's done once, by hand, because it's a subscription-wide setting, not a resource. That way the GitHub Actions identity never needs permission to change subscription settings. `root.hcl` sets `resource_provider_registrations = "none"` so Terraform never tries. It creates nothing, costs nothing and is safe to re-run.

```
./bootstrap/register-providers.sh
```

Check: `az provider list --query "[?registrationState=='Registered'].namespace" -o tsv`

## Destroying it (only at the very end of the project)

**Destroy every dev and prod environment first.** Without the state, Terraform loses track of what it created.

```
az lock delete --name lock-tfstate-do-not-delete --resource-group rg-tfstate
az group delete --name rg-tfstate
```

## oidc-setup.sh: GitHub Actions -> Azure sign-in (one time)

The pipeline can't create the identity it signs in with, so this is the
second documented bootstrap step. Run it once, after `bootstrap-state.sh`:

```bash
./bootstrap/oidc-setup.sh
```

| Creates | Details |
|---|---|
| App registrations `gh-terraform-azure-live-dev` / `-prod` | With a service principal each. **No client secret.** |
| Federated credential (one per app) | Trusts GitHub tokens whose subject is `<prefix>:environment:<env>`, so the dev identity only works in the `dev` environment, prod only in `prod`. The prefix is read from GitHub (`repos/<repo>/actions/oidc/customization/sub`): with immutable subjects it includes permanent IDs, e.g. `repo:Jlopezorg0114@366863709/terraform-azure-live@1489564198`, so a recreated repo with the same name can't reuse the trust. |
| Contributor (subscription) | Create resource groups and resources. Can't grant permissions or remove locks. |
| RBAC Administrator (subscription), **with a condition** | May only assign/remove the roles the code assigns: **Network Contributor**, **AcrPull** (AKS), and **AcrPush**, **AKS Cluster User Role**, **AKS RBAC Writer** (app pipeline, Section 9), **AKS RBAC Reader** (a person's read-only `kubectl` access), and **AKS RBAC Cluster Admin** (Phase 2: the student, and the pipeline itself so Terraform's Helm provider can install ArgoCD; Kubernetes admin inside our clusters only, no Azure rights). Re-running the script widens the condition on an existing assignment (`~ condition updated`). |
| Storage Blob Data Contributor | Only on its own state container (`tfstate-dev` / `tfstate-prod`). |
| GitHub environments | `dev`: any branch. `prod`: `main` only + required reviewer. |
| Environment secrets | `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`. These are IDs, not passwords; they're secrets only so they're masked in the (public) logs. |
| Environment variable | `INFRA_PRINCIPAL_ID`: that environment's service principal object ID, so Terragrunt can give the pipeline a Kubernetes role (Cluster Admin, for Helm) without the ID being written in this public repo. |

**How OIDC works:** each job asks GitHub for a short-lived token that says
"repo X, environment Y". Azure checks it against the federated credential and
returns a short-lived Azure token. Nothing reusable is ever stored.

**Limitation:** dev and prod share one subscription, so both identities'
Contributor role covers the whole subscription. Separate subscriptions would
isolate them fully; the state containers are already isolated.

**Remove:** delete the two app registrations (Entra ID > App registrations),
which also removes their role assignments' principals, and delete the
`dev`/`prod` environments in the repo settings.

## github-governance.sh: protect main (Section 6, one time)

Run it after the CI workflow (`.github/workflows/ci.yml`) is on `main`:

```bash
./bootstrap/github-governance.sh
```

| Changes | Details |
|---|---|
| Collaborator `espinoza1285` | Write access, so their approvals count. They must accept the invitation. |
| Merge settings | Squash merge only; branches deleted after merging. |
| Ruleset `protect-main` | PR only, 1 code-owner approval (not by the last pusher), required check `Terragrunt / Format and validate` on an up-to-date branch, linear history, no force push, no deletion. **No bypass**, admins included. |

GitHub settings only; nothing in Azure. Safe to re-run: it updates the
ruleset instead of creating a second one. See [docs/GOVERNANCE.md](../docs/GOVERNANCE.md).

