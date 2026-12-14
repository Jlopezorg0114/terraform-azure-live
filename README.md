# terraform-azure-live

The **real Azure environments** (dev and prod), built with **Terragrunt** from the versioned modules in [`terraform-azure-modules`](https://github.com/jlopezorg0114/terraform-azure-modules).

The modules say **what** a resource looks like. This repo says **which** resources each environment has, with **which values**, in **which order**, and **where** their state is stored.

## Directory structure

```
terraform-azure-live/
├── root.hcl                  Shared by every component: state backend, provider, common inputs
├── common.hcl                Project-wide values: project name, region, module version, tags
├── _envcommon/               Shared recipes, one per component type (written once)
│   └── resource-group.hcl
├── dev/
│   ├── env.hcl               Dev's own values (environment name, address range, sizes)
│   └── resource-group/
│       ├── terragrunt.hcl    Includes root.hcl + the recipe; nothing duplicated
│       └── .terraform.lock.hcl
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

## Destroying

Environments are destroyed through the GitHub Actions workflow (Section 5), in reverse dependency order, when they aren't being used. The state storage in `rg-tfstate` is kept until the very end of the project (see `bootstrap/README.md`).
