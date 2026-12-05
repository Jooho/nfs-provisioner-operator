#!/usr/bin/env bash
#
# prepare-community-bundle.sh -- Stage the released bundle in a community-operators fork.
#
# Creates the branch nfs-provisioner-operator-<VERSION> from the current
# upstream main and stages operators/nfs-provisioner-operator/<VERSION>/.
# It does not commit, push or open a PR.
#
# Usage:
#   ./hack/release/prepare-community-bundle.sh <k8s|prod> <VERSION>
#
# Example:
#   ./hack/release/prepare-community-bundle.sh k8s 0.0.10
#   ./hack/release/prepare-community-bundle.sh prod 0.0.10

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <k8s|prod> <VERSION>"
  exit 1
fi

TARGET="$1"
VERSION="$2"
validate_semver "$VERSION"

case "$TARGET" in
  k8s)
    FORK_DIR="${K8S_COMMUNITY_OPERATORS_DIR}"
    UPSTREAM="${K8S_COMMUNITY_OPERATORS_UPSTREAM}"
    ;;
  prod)
    FORK_DIR="${COMMUNITY_OPERATORS_PROD_DIR}"
    UPSTREAM="${COMMUNITY_OPERATORS_PROD_UPSTREAM}"
    ;;
  *) die "unknown target '$TARGET' (expected: k8s or prod)" ;;
esac

BRANCH="${OPERATOR_NAME}-${VERSION}"
DEST_REL="operators/${OPERATOR_NAME}/${VERSION}"

[[ -d "${FORK_DIR}/.git" ]] || die "fork not found at ${FORK_DIR}"
grep -q "^  version: ${VERSION}$" "${CSV_BUNDLE}" \
  || die "bundle CSV version is not ${VERSION}"
PINNED_DIGEST="$(env_value NFS_OPERATOR_PINNED_DIGESTS)"
grep -q "${OPERATOR_IMG_REPO}@${PINNED_DIGEST}" "${CSV_BUNDLE}" \
  || die "bundle CSV does not reference the pinned operator digest (run update-digest first)"

cd "${FORK_DIR}"
if ! git diff --quiet || ! git diff --cached --quiet; then
  die "${FORK_DIR} has uncommitted changes"
fi

echo "=== Stage ${OPERATOR_NAME} ${VERSION} in ${FORK_DIR} ==="
echo ""

# Branch from upstream main, not the fork's main, which may be stale.
echo "--- Fetching upstream main ---"
git fetch --quiet "${UPSTREAM}" main
if git cat-file -e "FETCH_HEAD:${DEST_REL}" 2>/dev/null; then
  die "${DEST_REL} already exists upstream"
fi
git checkout --quiet -B "${BRANCH}" FETCH_HEAD

echo "--- Copying bundle ---"
mkdir -p "${DEST_REL}"
cp -r "${REPO_ROOT}/bundle/manifests" "${REPO_ROOT}/bundle/metadata" "${REPO_ROOT}/bundle/tests" "${DEST_REL}/"
git add "${DEST_REL}"

echo ""
git status --short
echo ""
echo "=== Staged on branch ${BRANCH}. Review, then commit, push and open the PR. ==="
