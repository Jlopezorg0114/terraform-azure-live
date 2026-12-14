#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# bootstrap-state.sh: ONE-TIME setup of the Terraform state storage.
#
# Why this is a manual script and not Terraform/GitHub Actions:
#   Terraform keeps its state (its record of what it created) in this storage
#   account. It can't create the place it needs before it can run at all
#   (chicken-and-egg). The project brief allows this as a documented bootstrap
#   step. Everything else in Azure is created by GitHub Actions.
#
# What it creates (in subscription lopez-test, region eastus2):
#   - resource group  rg-tfstate
#   - storage account stlopeztfstate001 (secure settings, see below)
#   - containers      tfstate-dev, tfstate-prod  (isolated state per environment)
#   - a role assignment giving YOU "Storage Blob Data Contributor" on the account
#   - a CanNotDelete lock on the resource group
#
# Safe to run more than once: existing items are kept, not duplicated.
# Usage:  ./bootstrap/bootstrap-state.sh
# -----------------------------------------------------------------------------

# Stop at the first error (-e), on unset variables (-u), and on errors inside
# pipes (-o pipefail). A half-finished bootstrap is worse than a stopped one.
set -euo pipefail

# --- Settings ------------------------------------------------------------------
SUBSCRIPTION_NAME="lopez-test"
LOCATION="eastus2"
RESOURCE_GROUP="rg-tfstate"
STORAGE_ACCOUNT="stlopeztfstate001"     # 3-24 lowercase letters/numbers, globally unique
CONTAINERS=("tfstate-dev" "tfstate-prod")
LOCK_NAME="lock-tfstate-do-not-delete"
RETENTION_DAYS=30                       # Soft delete: deleted state can be restored for 30 days
TAGS=("purpose=terraform-state" "managed_by=bootstrap-script")

step() { printf '\n==> %s\n' "$1"; }

# --- 1. Make sure we're in the right place -----------------------------------
step "Checking you are logged in to Azure and using subscription '$SUBSCRIPTION_NAME'"
az account set --subscription "$SUBSCRIPTION_NAME"
current=$(az account show --query name -o tsv)
if [[ "$current" != "$SUBSCRIPTION_NAME" ]]; then
  echo "ERROR: active subscription is '$current', expected '$SUBSCRIPTION_NAME'. Stopping." >&2
  exit 1
fi
echo "OK: using '$current'."

cat <<EOF

This will create (or keep, if they already exist) in '$SUBSCRIPTION_NAME' / $LOCATION:
  resource group   $RESOURCE_GROUP
  storage account  $STORAGE_ACCOUNT
  containers       ${CONTAINERS[*]}
  role assignment  Storage Blob Data Contributor for you on the storage account
  delete lock      $LOCK_NAME on $RESOURCE_GROUP
Estimated cost: well under \$1 per month.
EOF
read -r -p "Type 'yes' to continue: " answer
if [[ "$answer" != "yes" ]]; then
  echo "Cancelled. Nothing was created."
  exit 0
fi

# --- 2. Turn on the Storage service for the subscription ----------------------
# New subscriptions start with most Azure services "NotRegistered".
# --wait: don't continue until it's done (can take a minute or two).
step "Registering the Microsoft.Storage resource provider"
az provider register --namespace Microsoft.Storage --wait
echo "OK: $(az provider show --namespace Microsoft.Storage --query registrationState -o tsv)"

# --- 3. Resource group --------------------------------------------------------
step "Creating resource group $RESOURCE_GROUP"
az group create --name "$RESOURCE_GROUP" --location "$LOCATION" \
  --tags "${TAGS[@]}" --output none
echo "OK"

# --- 4. Storage account -------------------------------------------------------
step "Creating storage account $STORAGE_ACCOUNT"
if az storage account show --name "$STORAGE_ACCOUNT" --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null; then
  echo "Already exists in $RESOURCE_GROUP. Keeping it."
else
  # Names are global: check nobody else in Azure has it.
  available=$(az storage account check-name --name "$STORAGE_ACCOUNT" --query nameAvailable -o tsv)
  if [[ "$available" != "true" ]]; then
    echo "ERROR: the name '$STORAGE_ACCOUNT' is already taken in Azure." >&2
    echo "Edit STORAGE_ACCOUNT at the top of this script and run it again." >&2
    exit 1
  fi

  # Settings, one by one:
  #   Standard_LRS                        cheapest: 3 copies in one datacenter
  #   --min-tls-version TLS1_2            refuse old, weak encryption
  #   --https-only true                   refuse unencrypted http://
  #   --allow-blob-public-access false    no anonymous access, ever
  #   --allow-shared-key-access false     no master password: Entra ID only
  #   --allow-cross-tenant-replication false  data can't be copied to other tenants
  #   --public-network-access Enabled     reachable by GitHub's runners (their IPs
  #                                       change), but every request needs Entra ID
  az storage account create \
    --name "$STORAGE_ACCOUNT" \
    --resource-group "$RESOURCE_GROUP" \
    --location "$LOCATION" \
    --sku Standard_LRS \
    --kind StorageV2 \
    --min-tls-version TLS1_2 \
    --https-only true \
    --allow-blob-public-access false \
    --allow-shared-key-access false \
    --allow-cross-tenant-replication false \
    --public-network-access Enabled \
    --tags "${TAGS[@]}" \
    --output none
  echo "OK: created."
fi

# --- 5. Versioning + soft delete ---------------------------------------------------
# Versioning keeps every previous version of each state file, so a damaged
# state can be rolled back. Soft delete keeps deleted files and containers
# for RETENTION_DAYS days.
step "Turning on blob versioning and $RETENTION_DAYS-day soft delete"
az storage account blob-service-properties update \
  --account-name "$STORAGE_ACCOUNT" \
  --resource-group "$RESOURCE_GROUP" \
  --enable-versioning true \
  --enable-delete-retention true \
  --delete-retention-days "$RETENTION_DAYS" \
  --enable-container-delete-retention true \
  --container-delete-retention-days "$RETENTION_DAYS" \
  --output none
echo "OK"

# --- 6. Give YOU access to the data ----------------------------------------------
# Being Owner of the subscription lets you manage the storage ACCOUNT, but
# not read or write the FILES inside it. With shared keys off, that needs a
# data role. The GitHub Actions identity gets its own role later (Section 5).
step "Giving you 'Storage Blob Data Contributor' on $STORAGE_ACCOUNT"
account_id=$(az storage account show --name "$STORAGE_ACCOUNT" --resource-group "$RESOURCE_GROUP" --query id -o tsv)
me=$(az ad signed-in-user show --query id -o tsv)
existing=$(az role assignment list --assignee "$me" --role "Storage Blob Data Contributor" --scope "$account_id" --query "length(@)" -o tsv)
if [[ "$existing" == "0" ]]; then
  az role assignment create \
    --assignee-object-id "$me" \
    --assignee-principal-type User \
    --role "Storage Blob Data Contributor" \
    --scope "$account_id" \
    --output none
  echo "OK: assigned."
else
  echo "Already assigned. Keeping it."
fi

# --- 7. Containers (one per environment) ----------------------------------------
# --auth-mode login: use your Entra ID sign-in (shared keys are off).
# A new role assignment can take a few minutes to take effect, so retry.
for container in "${CONTAINERS[@]}"; do
  step "Creating container $container"
  for attempt in $(seq 1 20); do
    if az storage container create \
         --name "$container" \
         --account-name "$STORAGE_ACCOUNT" \
         --auth-mode login \
         --output none 2>/dev/null; then
      echo "OK"
      break
    fi
    if [[ "$attempt" == "20" ]]; then
      echo "ERROR: could not create $container after 20 attempts. Wait a few minutes and run the script again." >&2
      exit 1
    fi
    echo "Waiting for your new permission to take effect (attempt $attempt/20)..."
    sleep 15
  done
done

# --- 8. Protect against accidental deletion -----------------------------------
# CanNotDelete: things in the resource group can be used and changed, but
# not deleted, until the lock is removed on purpose.
step "Adding delete lock $LOCK_NAME to $RESOURCE_GROUP"
az lock create \
  --name "$LOCK_NAME" \
  --lock-type CanNotDelete \
  --resource-group "$RESOURCE_GROUP" \
  --notes "Holds Terraform state for terraform-azure-live. Remove only on purpose." \
  --output none
echo "OK"

# --- Done -----------------------------------------------------------------------------
cat <<EOF

Bootstrap complete. Terraform backend settings for terraform-azure-live:

  resource_group_name  = "$RESOURCE_GROUP"
  storage_account_name = "$STORAGE_ACCOUNT"
  container_name       = "tfstate-dev"   (or "tfstate-prod")
  use_azuread_auth     = true            (shared keys are off)

EOF
