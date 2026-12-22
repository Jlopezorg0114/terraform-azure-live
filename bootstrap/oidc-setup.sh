#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# oidc-setup.sh: ONE-TIME setup that lets GitHub Actions sign in to Azure with
# OIDC (federated credentials). No password or client secret is created.
#
# Why this is a manual script: the pipeline can't create the identity it
# signs in with (chicken-and-egg), so, like the state storage, this is a
# documented one-time bootstrap step.
#
# For EACH environment (dev, prod) it creates, in Microsoft Entra ID:
#   - app registration + service principal  gh-terraform-azure-live-<env>
#   - federated credential: trust tokens from GitHub ONLY when their
#     "subject" is  <repo prefix>:environment:<env>
#     (so the dev identity can only be used by jobs in the "dev" environment).
#     The prefix is read from GitHub, because GitHub may include permanent
#     IDs ("immutable subject"), e.g.
#       repo:Jlopezorg0114@366863709/terraform-azure-live@1489564198
#     which stops a deleted-and-recreated repo with the same name from
#     reusing the trust.
# and these role assignments (least privilege for what Terragrunt deploys):
#   - Contributor on the subscription (create resource groups and resources;
#     Contributor CANNOT give out permissions or remove the state lock)
#   - Role Based Access Control Administrator on the subscription, WITH A
#     CONDITION: it may only assign/remove the roles our code assigns:
#     "Network Contributor" and "AcrPull" (AKS), and for the app pipeline
#     (Section 9) "AcrPush", "Azure Kubernetes Service Cluster User Role",
#     "Azure Kubernetes Service RBAC Writer" and "Azure Kubernetes Service RBAC
#     Reader" (a person's read-only kubectl access), and "Azure Kubernetes
#     Service RBAC Cluster Admin" (Phase 2: the student, and this pipeline so
#     Terraform's Helm provider can install ArgoCD). That last one is
#     Kubernetes admin INSIDE our clusters only; it gives no Azure permissions.
#     Never Owner, never more Azure rights for itself.
#   - Storage Blob Data Contributor on ITS OWN state container only
#     (dev -> tfstate-dev, prod -> tfstate-prod)
#
# In GitHub (repo Jlopezorg0114/terraform-azure-live) it creates:
#   - environment "dev": any branch may deploy (to test feature branches)
#   - environment "prod": only the main branch, and a required reviewer
#     must approve every job before it starts
#   - environment SECRETS AZURE_CLIENT_ID / AZURE_TENANT_ID /
#     AZURE_SUBSCRIPTION_ID. These are IDs, not passwords; they are stored
#     as secrets only so they are blanked out of the (public) workflow logs.
#   - environment VARIABLE INFRA_PRINCIPAL_ID: the object ID of that
#     environment's service principal, so Terragrunt can give the pipeline
#     a Kubernetes role without writing the ID into this public repo.
#
# Safe to run more than once: existing items are kept, not duplicated.
# Usage:  ./bootstrap/oidc-setup.sh
# -----------------------------------------------------------------------------

set -euo pipefail

# --- Settings ------------------------------------------------------------------
SUBSCRIPTION_NAME="lopez-test"
GITHUB_REPO="Jlopezorg0114/terraform-azure-live"
PROD_REVIEWER="Jlopez0114"            # GitHub user who approves prod jobs
ENVIRONMENTS=("dev" "prod")
STATE_RESOURCE_GROUP="rg-tfstate"
STATE_STORAGE_ACCOUNT="stlopeztfstate001"
# Built-in role IDs (the same in every Azure tenant).
ROLE_NETWORK_CONTRIBUTOR="4d97b98b-1d4f-4787-a291-c67834d212e7"
ROLE_ACR_PULL="7f951dda-4ed3-4680-a7ca-43fe172d538d"
ROLE_ACR_PUSH="8311e382-0749-4cb8-b61a-304f252e45ec"
ROLE_AKS_CLUSTER_USER="4abbcc35-e782-43d8-92c5-2d3f1bd2253f"
ROLE_AKS_RBAC_WRITER="a7ffa36f-339b-4b5c-8bdf-e2c188b2c0eb"
ROLE_AKS_RBAC_READER="7f6c6a51-bcf8-42ba-9220-52d62157d7db"
ROLE_AKS_RBAC_CLUSTER_ADMIN="b1ff04bb-8a4e-4dc4-8eb5-8693973ce19b"

step() { printf '\n==> %s\n' "$1"; }

# Retry a command a few times: new identities take a little while to become
# visible everywhere in Azure ("principal does not exist" right after creation).
retry() {
  local n=1
  until "$@"; do
    if (( n >= 6 )); then echo "ERROR: still failing after $n tries." >&2; return 1; fi
    echo "   not ready yet, retrying in 15s ($n/6)..." >&2
    sleep 15
    n=$((n + 1))
  done
}

# --- 1. Checks ------------------------------------------------------------------
step "Checking Azure subscription and GitHub access"
az account set --subscription "$SUBSCRIPTION_NAME"
current=$(az account show --query name -o tsv)
if [[ "$current" != "$SUBSCRIPTION_NAME" ]]; then
  echo "ERROR: active subscription is '$current', expected '$SUBSCRIPTION_NAME'." >&2
  exit 1
fi
SUBSCRIPTION_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
SUB_SCOPE="/subscriptions/$SUBSCRIPTION_ID"
STATE_ACCOUNT_ID=$(az storage account show -g "$STATE_RESOURCE_GROUP" -n "$STATE_STORAGE_ACCOUNT" --query id -o tsv)
command -v jq >/dev/null || { echo "ERROR: jq is needed (it ships with macOS 15+; or: brew install jq)." >&2; exit 1; }
gh api "repos/$GITHUB_REPO" --jq .full_name >/dev/null
REVIEWER_ID=$(gh api "users/$PROD_REVIEWER" --jq .id)
# The exact subject prefix GitHub puts in this repo's OIDC tokens.
SUBJECT_PREFIX=$(gh api "repos/$GITHUB_REPO/actions/oidc/customization/sub" --jq '.sub_claim_prefix // empty' 2>/dev/null || true)
[[ -n "$SUBJECT_PREFIX" ]] || SUBJECT_PREFIX="repo:$GITHUB_REPO"
echo "OIDC subject prefix: $SUBJECT_PREFIX"
echo "OK: Azure '$current', GitHub repo $GITHUB_REPO, prod reviewer $PROD_REVIEWER."

printf '%s\n' \
  "" \
  "This will create (or keep, if they already exist):" \
  "  Entra ID   app registrations + service principals: gh-terraform-azure-live-dev / -prod" \
  "             each with ONE federated credential (its GitHub environment), NO secret" \
  "  Azure      per identity: Contributor (subscription)," \
  "             RBAC Administrator limited to Network Contributor, AcrPull, AcrPush,
             AKS Cluster User Role, AKS RBAC Writer, AKS RBAC Reader,
             AKS RBAC Cluster Admin (subscription)," \
  "             Storage Blob Data Contributor on its own state container" \
  "  GitHub     environments dev (any branch) and prod (main only + approval by $PROD_REVIEWER)," \
  "             each with secrets AZURE_CLIENT_ID, AZURE_TENANT_ID, AZURE_SUBSCRIPTION_ID
             and variable INFRA_PRINCIPAL_ID" \
  "Cost: free."
read -r -p "Type 'yes' to continue: " answer
if [[ "$answer" != "yes" ]]; then
  echo "Cancelled. Nothing was created."
  exit 0
fi

# The condition for RBAC Administrator: writes and deletes of role
# assignments are allowed ONLY for the listed role IDs.
# Scratch file for "az role assignment update" (removed on exit).
TMP_ASSIGNMENT=$(mktemp)
trap 'rm -f "$TMP_ASSIGNMENT"' EXIT

ALLOWED="{$ROLE_NETWORK_CONTRIBUTOR, $ROLE_ACR_PULL, $ROLE_ACR_PUSH, $ROLE_AKS_CLUSTER_USER, $ROLE_AKS_RBAC_WRITER, $ROLE_AKS_RBAC_READER, $ROLE_AKS_RBAC_CLUSTER_ADMIN}"
CONDITION="((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals $ALLOWED)) AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals $ALLOWED))"

# Create a role assignment unless the same one already exists. If it exists
# with a DIFFERENT condition (e.g. the allowed-roles list grew), update it.
assign() {  # assign <principal-object-id> <role> <scope> [condition]
  local oid=$1 role=$2 scope=$3 condition=${4:-}
  local existing
  existing=$(az role assignment list --assignee "$oid" --role "$role" --scope "$scope" -o json)
  if [[ "$(jq length <<<"$existing")" != "0" ]]; then
    local current
    current=$(jq -r '.[0].condition // ""' <<<"$existing")
    if [[ "$current" == "$condition" ]]; then
      echo "   = $role (already assigned)"
    else
      jq -c --arg c "$condition" '.[0] | .condition = $c | .conditionVersion = "2.0"' <<<"$existing" > "$TMP_ASSIGNMENT"
      retry az role assignment update --role-assignment "$TMP_ASSIGNMENT" --output none
      echo "   ~ $role (condition updated: allowed roles changed)"
    fi
    return
  fi
  local args=(--assignee-object-id "$oid" --assignee-principal-type ServicePrincipal --role "$role" --scope "$scope" --output none)
  if [[ -n "$condition" ]]; then
    args+=(--condition "$condition" --condition-version "2.0")
  fi
  retry az role assignment create "${args[@]}"
  echo "   + $role"
}

for env in "${ENVIRONMENTS[@]}"; do
  name="gh-terraform-azure-live-$env"

  # --- 2. App registration + service principal ---------------------------------
  step "[$env] App registration $name"
  app_id=$(az ad app list --display-name "$name" --query "[0].appId" -o tsv)
  if [[ -z "$app_id" ]]; then
    app_id=$(az ad app create --display-name "$name" --sign-in-audience AzureADMyOrg --query appId -o tsv)
    echo "   + created"
  else
    echo "   = already exists"
  fi
  sp_oid=$(az ad sp list --filter "appId eq '$app_id'" --query "[0].id" -o tsv)
  if [[ -z "$sp_oid" ]]; then
    sp_oid=$(retry az ad sp create --id "$app_id" --query id -o tsv)
    echo "   + service principal created"
  fi

  # --- 3. Federated credential (the OIDC trust) --------------------------------
  step "[$env] Federated credential for GitHub environment '$env'"
  subject="$SUBJECT_PREFIX:environment:$env"
  cred_name="github-$env"
  params=$(printf '{"name":"%s","issuer":"https://token.actions.githubusercontent.com","subject":"%s","audiences":["api://AzureADTokenExchange"],"description":"GitHub Actions jobs in environment %s of %s"}' \
    "$cred_name" "$subject" "$env" "$GITHUB_REPO")
  current_subject=$(az ad app federated-credential list --id "$app_id" --query "[?name=='$cred_name'].subject | [0]" -o tsv)
  if [[ -z "$current_subject" ]]; then
    retry az ad app federated-credential create --id "$app_id" --parameters "$params" --output none
    echo "   + trusts $subject"
  elif [[ "$current_subject" != "$subject" ]]; then
    retry az ad app federated-credential update --id "$app_id" --federated-credential-id "$cred_name" --parameters "$params" --output none
    echo "   ~ updated: was $current_subject"
    echo "              now $subject"
  else
    echo "   = already trusts $subject"
  fi

  # --- 4. Role assignments -----------------------------------------------------
  step "[$env] Role assignments"
  assign "$sp_oid" "Contributor" "$SUB_SCOPE"
  assign "$sp_oid" "Role Based Access Control Administrator" "$SUB_SCOPE" "$CONDITION"
  assign "$sp_oid" "Storage Blob Data Contributor" "$STATE_ACCOUNT_ID/blobServices/default/containers/tfstate-$env"

  # --- 5. GitHub environment + secrets -------------------------------------------
  step "[$env] GitHub environment and secrets"
  if [[ "$env" == "prod" ]]; then
    # Required reviewer, and only branches matching the custom policy (main).
    printf '{"reviewers":[{"type":"User","id":%s}],"prevent_self_review":false,"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}' "$REVIEWER_ID" \
      | gh api -X PUT "repos/$GITHUB_REPO/environments/prod" --silent --input -
    if ! gh api "repos/$GITHUB_REPO/environments/prod/deployment-branch-policies" --jq '.branch_policies[].name' | grep -qx main; then
      gh api -X POST "repos/$GITHUB_REPO/environments/prod/deployment-branch-policies" -f name=main -f type=branch --silent
    fi
    echo "   = prod: main branch only, approval by $PROD_REVIEWER"
  else
    gh api -X PUT "repos/$GITHUB_REPO/environments/$env" --silent
    echo "   = $env: any branch, no approval"
  fi
  # --body passes the value directly; nothing is written to disk or printed.
  gh secret set AZURE_CLIENT_ID --env "$env" --repo "$GITHUB_REPO" --body "$app_id"
  gh secret set AZURE_TENANT_ID --env "$env" --repo "$GITHUB_REPO" --body "$TENANT_ID"
  gh secret set AZURE_SUBSCRIPTION_ID --env "$env" --repo "$GITHUB_REPO" --body "$SUBSCRIPTION_ID"
  # Not a secret, but kept out of the repo: the pipeline's own object ID, for
  # role assignments TO the pipeline (Kubernetes Cluster Admin for Helm).
  gh variable set INFRA_PRINCIPAL_ID --env "$env" --repo "$GITHUB_REPO" --body "$sp_oid"
done

step "Done"
echo "GitHub Actions can now sign in to Azure from the 'dev' and 'prod' environments, with no secrets stored."
echo "Check: GitHub repo > Settings > Environments; Azure portal > Microsoft Entra ID > App registrations."
