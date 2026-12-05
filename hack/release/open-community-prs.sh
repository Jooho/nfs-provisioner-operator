#!/usr/bin/env bash
#
# open-community-prs.sh -- Open the upstream community-operators PRs of a release.
#
# The release workflows push the branches to your forks but cannot open pull
# requests in repositories you do not own. This script does that last step
# with your own gh login. It opens PRs in public upstream repositories, so it
# asks for confirmation unless --yes is given.
#
# Usage:
#   ./hack/release/open-community-prs.sh bundle  [VERSION] [--yes]
#   ./hack/release/open-community-prs.sh catalog [VERSION] [--yes]
#
# VERSION defaults to the VERSION in the env file, which is the released
# version once the release PR is merged.
#
#   bundle   one PR in k8s-operatorhub/community-operators and one in
#            redhat-openshift-ecosystem/community-operators-prod, from the
#            branch nfs-provisioner-operator-<VERSION> of each fork
#   catalog  the follow-up PR in community-operators-prod, from the branch
#            nfs-provisioner-operator-<VERSION>-catalog
#
# A target is skipped when a PR from that branch already exists.

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

usage() {
  echo "Usage: $0 <bundle|catalog> [VERSION] [--yes]"
  exit 1
}

[[ $# -ge 1 ]] || usage
KIND="$1"
shift
VERSION=""
ASSUME_YES=false
for arg in "$@"; do
  case "$arg" in
    --yes) ASSUME_YES=true ;;
    -*) usage ;;
    *) [[ -z "$VERSION" ]] || usage; VERSION="$arg" ;;
  esac
done
[[ "$KIND" == "bundle" || "$KIND" == "catalog" ]] || usage
if [[ -z "$VERSION" ]]; then
  VERSION="$(env_value VERSION)"
  echo "Using VERSION ${VERSION} from the env file"
fi
validate_semver "$VERSION"
require_tools gh jq

K8S_UPSTREAM="k8s-operatorhub/community-operators"
K8S_FORK_REPO="k8s-community-operators"
PROD_UPSTREAM="redhat-openshift-ecosystem/community-operators-prod"
PROD_FORK_REPO="community-operators-prod"

OWNER="$(gh api user --jq .login)"
[[ -n "$OWNER" ]] || die "gh is not logged in"

# open_pr <upstream> <fork repo> <branch> <title> <body>
open_pr() {
  local upstream="$1" fork_repo="$2" branch="$3" title="$4" body="$5" existing answer

  gh api "repos/${OWNER}/${fork_repo}/branches/${branch}" --silent 2>/dev/null \
    || die "branch ${branch} not found in ${OWNER}/${fork_repo} (has the release workflow pushed it?)"

  existing="$(gh pr list --repo "$upstream" --author "$OWNER" --state all --limit 200 \
    --json url,headRefName,state --jq ".[] | select(.headRefName == \"${branch}\") | \"\(.url) (\(.state))\"" | head -1)"
  if [[ -n "$existing" ]]; then
    echo "${upstream}: PR already exists: ${existing}"
    return
  fi

  echo ""
  echo "About to open a PR in ${upstream}"
  echo "  from:  ${OWNER}/${fork_repo}:${branch}"
  echo "  title: ${title}"
  if ! $ASSUME_YES; then
    read -r -p "Open it? [y/N] " answer
    if [[ "$answer" != "y" && "$answer" != "Y" ]]; then
      echo "Skipped ${upstream}"
      return
    fi
  fi
  gh pr create --repo "$upstream" --head "${OWNER}:${branch}" --base main --title "$title" --body "$body"
}

case "$KIND" in
  bundle)
    BRANCH="${OPERATOR_NAME}-${VERSION}"
    TITLE="operator ${OPERATOR_NAME} (${VERSION})"
    PRIOR="$(gh api "repos/${OWNER}/${PROD_FORK_REPO}/contents/operators/${OPERATOR_NAME}/${VERSION}/manifests/${OPERATOR_NAME}.clusterserviceversion.yaml?ref=${BRANCH}" \
      -H "Accept: application/vnd.github.raw" 2>/dev/null \
      | grep -oE "replaces: ${OPERATOR_NAME}\.v[0-9]+\.[0-9]+\.[0-9]+" | sed 's/.*\.v//' || true)"
    [[ -n "$PRIOR" ]] || die "cannot read the replaced version from the bundle on ${OWNER}/${PROD_FORK_REPO}:${BRANCH}"
    open_pr "$K8S_UPSTREAM" "$K8S_FORK_REPO" "$BRANCH" "$TITLE" \
      "Upgrade from ${PRIOR}. See CSV for details."
    open_pr "$PROD_UPSTREAM" "$PROD_FORK_REPO" "$BRANCH" "$TITLE" \
      "Upgrade from ${PRIOR}. Catalog update follows in a separate PR."
    ;;
  catalog)
    BRANCH="${OPERATOR_NAME}-${VERSION}-catalog"
    # The upstream pipeline expects the catalog versions in the title.
    CATALOGS="$(gh api "repos/${OWNER}/${PROD_FORK_REPO}/commits/${BRANCH}" \
      --jq '[.files[].filename | select(startswith("catalogs/")) | split("/")[1]] | unique | .[]' 2>/dev/null \
      | sort -V | paste -sd, - || true)"
    [[ -n "$CATALOGS" ]] || die "branch ${BRANCH} not found in ${OWNER}/${PROD_FORK_REPO}, or it changes no catalog"
    open_pr "$PROD_UPSTREAM" "$PROD_FORK_REPO" "$BRANCH" \
      "Catalog update [${OPERATOR_NAME}] [${CATALOGS}]" \
      "Add ${OPERATOR_NAME} ${VERSION} to the FBC catalogs. Follow-up to the ${VERSION} bundle PR."
    ;;
  *) usage ;;
esac
