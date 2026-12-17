#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# github-governance.sh: protect the main branch of terraform-azure-live
# (Section 6). One time; safe to run again (it updates instead of duplicating).
#
# It changes GitHub settings only (nothing in Azure):
#   1. Invites the second reviewer as a collaborator with WRITE access
#      (approvals only count from people with write access).
#   2. Merge settings: squash merge only, delete the branch after merging.
#   3. A ruleset "protect-main" on the default branch, with NO bypass
#      (it applies to admins too):
#        - changes only through pull requests (no direct pushes)
#        - 1 approval, from a code owner (.github/CODEOWNERS), by someone
#          other than the last person who pushed
#        - new pushes dismiss old approvals; review threads must be resolved
#        - required check "Terragrunt / Format and validate" (CI), on a
#          branch that is up to date with main
#        - linear history (squash only), no force pushes, no deletion
#
# Run it AFTER the CI workflow is on main, so the required check exists.
# Needs: gh logged in as a repo admin.
# Docs: docs/GOVERNANCE.md
# -----------------------------------------------------------------------------
set -euo pipefail

# --- Settings ----------------------------------------------------------------
GITHUB_REPO="Jlopezorg0114/terraform-azure-live"
REVIEWER="espinoza1285"                          # second reviewer (code owner)
REQUIRED_CHECK="Terragrunt / Format and validate" # job name in ci.yml / shared job
RULESET_NAME="protect-main"
GITHUB_ACTIONS_APP_ID=15368                      # the check must come from GitHub Actions

step() { printf '\n==> %s\n' "$1"; }

# --- 0. Checks ---------------------------------------------------------------
step "Checking GitHub access"
command -v gh >/dev/null || { echo "ERROR: gh CLI not found." >&2; exit 1; }
command -v jq >/dev/null || { echo "ERROR: jq not found." >&2; exit 1; }
me=$(gh api user --jq .login)
is_admin=$(gh api "repos/$GITHUB_REPO" --jq .permissions.admin)
if [[ "$is_admin" != "true" ]]; then
  echo "ERROR: $me is not an admin of $GITHUB_REPO." >&2
  exit 1
fi
gh api "users/$REVIEWER" --silent || { echo "ERROR: GitHub user $REVIEWER not found." >&2; exit 1; }
if ! gh api "repos/$GITHUB_REPO/actions/workflows/ci.yml" --silent 2>/dev/null; then
  echo "ERROR: .github/workflows/ci.yml is not on main yet. Merge the Section 6 pull request first." >&2
  exit 1
fi
echo "OK: $me is admin of $GITHUB_REPO; reviewer $REVIEWER exists; CI workflow is on main."

printf '%s\n' \
  "" \
  "This will change GitHub settings of $GITHUB_REPO (nothing in Azure):" \
  "  Collaborator  invite $REVIEWER with write access" \
  "  Merging       squash only; delete branches after merge" \
  "  Ruleset       '$RULESET_NAME' on main, NO bypass (admins included):" \
  "                PR only, 1 code-owner approval, required check '$REQUIRED_CHECK'," \
  "                up-to-date branch, linear history, no force push, no deletion" \
  "" \
  "After this, every merge to main needs an approval from the other person."
read -r -p "Type 'yes' to continue: " answer
if [[ "$answer" != "yes" ]]; then
  echo "Cancelled. Nothing was changed."
  exit 0
fi

# --- 1. Second reviewer -------------------------------------------------------
step "Collaborator $REVIEWER (write access)"
if gh api "repos/$GITHUB_REPO/collaborators/$REVIEWER" --silent 2>/dev/null; then
  echo "   = already a collaborator"
else
  gh api -X PUT "repos/$GITHUB_REPO/collaborators/$REVIEWER" -f permission=push --silent
  echo "   + invited. $REVIEWER must ACCEPT the invitation (email, or github.com/$GITHUB_REPO/invitations)."
fi

# --- 2. Merge settings --------------------------------------------------------
step "Merge settings"
gh api -X PATCH "repos/$GITHUB_REPO" --silent \
  -F allow_squash_merge=true -F allow_merge_commit=false -F allow_rebase_merge=false \
  -F delete_branch_on_merge=true \
  -f squash_merge_commit_title=PR_TITLE -f squash_merge_commit_message=PR_BODY
echo "   = squash merge only (one commit per PR, titled after the PR); branch deleted after merge"

# --- 3. Ruleset on main -------------------------------------------------------
step "Ruleset '$RULESET_NAME' on main"
ruleset=$(jq -n \
  --arg name "$RULESET_NAME" \
  --arg check "$REQUIRED_CHECK" \
  --argjson app "$GITHUB_ACTIONS_APP_ID" '{
  name: $name,
  target: "branch",
  enforcement: "active",
  bypass_actors: [],
  conditions: { ref_name: { include: ["~DEFAULT_BRANCH"], exclude: [] } },
  rules: [
    { type: "deletion" },
    { type: "non_fast_forward" },
    { type: "required_linear_history" },
    { type: "pull_request", parameters: {
        required_approving_review_count: 1,
        require_code_owner_review: true,
        require_last_push_approval: true,
        dismiss_stale_reviews_on_push: true,
        required_review_thread_resolution: true,
        allowed_merge_methods: ["squash"]
    } },
    { type: "required_status_checks", parameters: {
        strict_required_status_checks_policy: true,
        do_not_enforce_on_create: false,
        required_status_checks: [ { context: $check, integration_id: $app } ]
    } }
  ]
}')
existing_id=$(gh api "repos/$GITHUB_REPO/rulesets" --jq ".[] | select(.name == \"$RULESET_NAME\") | .id")
if [[ -n "$existing_id" ]]; then
  echo "$ruleset" | gh api -X PUT "repos/$GITHUB_REPO/rulesets/$existing_id" --silent --input -
  echo "   ~ updated (id $existing_id)"
else
  echo "$ruleset" | gh api -X POST "repos/$GITHUB_REPO/rulesets" --silent --input -
  echo "   + created"
fi

step "Done"
echo "Check: GitHub repo > Settings > Rules > Rulesets > $RULESET_NAME"
echo "Test:  git push origin main  (from a local commit) must now be REJECTED."
