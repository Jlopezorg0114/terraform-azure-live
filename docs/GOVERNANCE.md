# GitHub governance and branch protection (Section 6)

How changes reach `main`, who reviews them, and how production is protected.
Settings are applied by [`bootstrap/github-governance.sh`](../bootstrap/github-governance.sh)
(branch rules, merge settings, second reviewer) and
[`bootstrap/oidc-setup.sh`](../bootstrap/oidc-setup.sh) (environments, secrets).

## Controls at a glance

| Requirement | How it is enforced | Where |
|---|---|---|
| No direct pushes to `main` | Ruleset rule **Require a pull request before merging**: a `git push` to `main` is rejected | Ruleset `protect-main` |
| Changes must go through pull requests | Same rule | Ruleset `protect-main` |
| At least one approval | **1 approval required**, from a **code owner**, by someone **other than the last pusher**. New commits dismiss old approvals | Ruleset `protect-main` + `.github/CODEOWNERS` |
| Required CI checks | Check **`Terragrunt / Format and validate`** must pass, on a branch **up to date** with `main` | Ruleset `protect-main` + `.github/workflows/ci.yml` |
| No force pushes | Rule **Block force pushes** | Ruleset `protect-main` |
| No unauthorized branch deletion | Rule **Restrict deletions**: nobody can delete `main` | Ruleset `protect-main` |
| CODEOWNERS | Owners are asked to review automatically; their approval is required | `.github/CODEOWNERS` |
| Production deployment restrictions | GitHub environment `prod` accepts jobs **only from `main`**; prod has its **own Azure identity**, trusted only for environment `prod` | Environment `prod` + federated credential |
| Manual approval for production | Every job in `prod` (plan and apply) **waits for a required reviewer** | Environment `prod` |

**No bypass.** The ruleset has an empty bypass list, so it applies to
repository admins too. An admin *can* switch the ruleset off in the settings,
but that is recorded in the audit log and is only for emergencies.

## The workflow, step by step

```bash
# 1. Start from an up-to-date main, on a new FEATURE BRANCH
git switch main && git pull
git switch -c feat/vnet-tags

# 2. Change files, check them locally, commit
terragrunt hcl fmt                       # fix formatting
git add -A && git commit -m "Add a cost-center tag to the dev VNet"

# 3. Push the branch and open a PULL REQUEST
git push -u origin feat/vnet-tags
gh pr create --fill

# 4. CI runs (format + validate). The code owner is asked to review.
#    Optional: run "Terragrunt plan" on the branch for dev, and link the
#    plan in the PR so the reviewer sees what will change in Azure.
gh workflow run terragrunt-plan.yml --ref feat/vnet-tags -f environment=dev -f directory=network/vnet

# 5. The OTHER person reviews and approves (you can't approve your own PR)
# 6. Squash-merge; the branch is deleted automatically
gh pr merge --squash

# 7. Deploy from main: plan, then apply (prod waits for approval)
gh workflow run terragrunt-apply.yml --ref main -f environment=dev -f directory=network/vnet
```

## Concepts

**Feature branch.** A short-lived branch for one change. `main` always holds
reviewed, working code; work in progress lives on the branch. Naming:
`feat/...`, `fix/...`, `docs/...`.

**Pull request (PR).** A request to merge a branch into `main`. It shows the
diff, runs CI, and collects reviews and discussion. Nothing reaches `main`
without one.

**Code review.** The reviewer reads the diff (and the linked plan) and either
**Approves**, **Requests changes**, or **Comments**. Here, unresolved review
conversations block the merge, and pushing new commits dismisses earlier
approvals so the reviewer always approves the final version.

**CODEOWNERS.** Maps paths to reviewers. The last matching line wins. Two
owners on a line means either one can approve. Owners need write access.

**Required status checks.** CI jobs that must succeed before merging.
"Up to date" means the branch must include the latest `main`, so the check
ran against what will actually be merged (GitHub shows **Update branch**).

**Merge strategies.**

| Strategy | Result on `main` | Used here |
|---|---|---|
| Merge commit | All branch commits + a merge commit | No |
| **Squash and merge** | **One commit per PR**, titled after the PR | **Yes (only option)** |
| Rebase and merge | Branch commits replayed one by one, no merge commit | No |

Squash keeps `main` linear and readable: one commit = one reviewed change,
easy to find and to revert. The ruleset also requires a linear history.

**GitHub environments.** A named deployment target with its own protection
rules and secrets. A job opts in with `environment: <name>`.

| Environment | Allowed branches | Approval | Secrets |
|---|---|---|---|
| `dev` | any | none | `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` (dev identity) |
| `prod` | `main` only | required reviewer: **Jlopez0114** | same names, **prod** identity |

**Variables vs secrets.**

| | Variables (`vars.NAME`) | Secrets (`secrets.NAME`) |
|---|---|---|
| For | Non-sensitive settings (region, versions) | Anything that must not appear in logs |
| Visible in logs | Yes | No, masked as `***` |
| Readable after saving | Yes | No (write-only) |
| Scopes | Organization, repository, environment | Organization, repository, environment |
| Reusable workflows | Visible | Only if the caller passes them (`secrets: inherit`) |

When the same name exists at several scopes, the **environment** value wins
over the repository value, which wins over the organization value.

This repo has **no repository variables or secrets**. It uses only
**environment secrets**: the three Azure IDs per environment. They are IDs,
not passwords (sign-in uses OIDC, no client secret exists), but the repo is
public, so its logs are public, and secrets keep the IDs masked.

## Restrictions of our GitHub plan

The repository belongs to an organization on **GitHub Free**, and it is
**public**.

| Feature | Public repo, Free (us) | Private repo, Free |
|---|---|---|
| Rulesets / branch protection | Available | **Not available** (needs Pro, Team or Enterprise) |
| Required reviewers on environments | Available | **Not available** (Enterprise only for private repos) |
| Deployment branch rules on environments | Available | **Not available** (Pro or Team) |
| Environments and environment secrets | Available | **Not available** (Pro, Team or Enterprise) |
| Push rulesets (block files by path/size) | Not applicable (private/internal repos only) | **Not available** (Team) |

What this means for us:

- **Everything in this document works only because the repo is public.**
  If it became private on Free, GitHub would stop enforcing the ruleset and
  the environment rules, and would ignore environment secrets.
- **Public logs.** Anyone can read workflow logs, hence secrets (masked)
  instead of variables for the Azure IDs.
- **Up to 6 required reviewers** per environment; one approval is enough.
- **Approval timeout.** A prod job waiting for approval fails after 30 days.

## Limits of a two-person team

- **GitHub never lets you approve your own pull request.** With one
  approval required, each person's PRs need the other person. If the
  reviewer is unavailable, nothing merges (by design). The emergency exit is
  an admin temporarily disabling the ruleset, which is logged.
- **Prod approval.** The required reviewer (Jlopez0114) may approve
  deployments they started themselves (`prevent_self_review: false`).
  Otherwise a one-reviewer environment could never deploy. With a bigger team,
  add reviewers and turn on **Prevent self-review**.
- **Dev has no gate.** Anyone with write access can run plan/apply on dev
  from any branch. That is intentional (dev is for trying things), and dev
  has its own identity and state, separate from prod. To tighten it, add a
  deployment branch rule (`main`) to the `dev` environment.
- **Shared subscription.** dev and prod live in one Azure subscription, so
  both identities' Contributor role covers it (see `bootstrap/README.md`).

## Applying and checking the settings

```bash
./bootstrap/github-governance.sh            # after ci.yml is on main
```

Verify:

```bash
gh api repos/Jlopezorg0114/terraform-azure-live/rulesets --jq '.[] | "\(.name) \(.enforcement)"'
gh api repos/Jlopezorg0114/terraform-azure-live/rules/branches/main --jq '.[].type'
git push origin main    # with a local commit: must be REJECTED ("Changes must be made through a pull request")
```

In the browser: **Settings > Rules > Rulesets > protect-main**, and
**Settings > Environments > prod**.
