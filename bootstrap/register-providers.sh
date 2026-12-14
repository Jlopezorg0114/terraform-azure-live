#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# register-providers.sh: ONE-TIME subscription setup.
#
# Azure services ("resource providers") start switched OFF in a new
# subscription. Creating, say, a VNet fails until Microsoft.Network is
# registered. This switches on the ones this project uses.
#
# Why here and not in Terraform: registering is a subscription-wide setting,
# not a resource. Doing it once, by hand, means the GitHub Actions identity
# doesn't need permission to change subscription settings (least privilege).
# The provider in root.hcl is set to resource_provider_registrations = "none".
#
# It creates nothing and costs nothing. Safe to run more than once.
# Usage:  ./bootstrap/register-providers.sh
# -----------------------------------------------------------------------------

set -euo pipefail

SUBSCRIPTION_NAME="lopez-test"

# Each provider and what this project uses it for.
PROVIDERS=(
  "Microsoft.Storage"             # Storage accounts (state, storage-account module)
  "Microsoft.Network"             # VNets, subnets, NSGs, route tables, load balancers
  "Microsoft.ManagedIdentity"     # User-assigned managed identities
  "Microsoft.ContainerRegistry"   # Azure Container Registry (ACR)
  "Microsoft.ContainerService"    # Azure Kubernetes Service (AKS)
  "Microsoft.Compute"             # The virtual machines behind AKS nodes, and their disks
  "Microsoft.OperationalInsights" # Log Analytics (optional AKS monitoring)
)

az account set --subscription "$SUBSCRIPTION_NAME"
current=$(az account show --query name -o tsv)
if [[ "$current" != "$SUBSCRIPTION_NAME" ]]; then
  echo "ERROR: active subscription is '$current', expected '$SUBSCRIPTION_NAME'. Stopping." >&2
  exit 1
fi
echo "Using subscription '$current'."

for p in "${PROVIDERS[@]}"; do
  state=$(az provider show --namespace "$p" --query registrationState -o tsv)
  if [[ "$state" == "Registered" ]]; then
    echo "$p: already registered"
  else
    echo "$p: registering (this can take a minute or two)..."
    az provider register --namespace "$p" --wait
    echo "$p: $(az provider show --namespace "$p" --query registrationState -o tsv)"
  fi
done

echo
echo "Done. All providers the project needs are registered."
