#!/usr/bin/env bash
#
# update-digest.sh -- Pin the pushed operator image digest and regenerate the bundle.
#
# Run this AFTER the operator image is pushed and BEFORE the bundle image is
# built. The bundle CSV references the operator image by digest, so a bundle
# built before this step would still deploy the previous release.
#
# Usage:
#   ./hack/release/update-digest.sh <VERSION>
#
# Example:
#   ./hack/release/update-digest.sh 0.0.10

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <VERSION>"
  echo "Example: $0 0.0.10"
  exit 1
fi

VERSION="$1"
validate_semver "$VERSION"
require_tools skopeo jq make

CURRENT_VERSION="$(env_value VERSION)"
if [[ "$CURRENT_VERSION" != "$VERSION" ]]; then
  die "VERSION in env is $CURRENT_VERSION, expected $VERSION (run bump-version first)"
fi

echo "=== Pin operator image digest for v${VERSION} ==="
echo ""

TAG="$(image_tag "$VERSION")"
DIGEST="$(remote_digest "${OPERATOR_IMG_REPO}:${TAG}")"
echo "Operator image: ${OPERATOR_IMG_REPO}:${TAG}"
echo "Digest:         ${DIGEST}"
echo ""

echo "--- Updating env and env.sh ---"
_sed_i "s/^export NFS_OPERATOR_PINNED_DIGESTS=.*/export NFS_OPERATOR_PINNED_DIGESTS=${DIGEST}/" "${ENV_FILE}"
cp "${ENV_FILE}" "${REPO_ROOT}/env.sh"

echo "--- Updating CSV containerImage ---"
_sed_i "s|^\( *containerImage: \).*|\1${OPERATOR_IMG_REPO}@${DIGEST}|" "${CSV_BASE}"

# 'make bundle' also pins the digest in config/manager/kustomization.yaml.
echo "--- Running 'make bundle' ---"
cd "${REPO_ROOT}"
make bundle VERSION="${VERSION}" 2>&1 | tail -5

echo "--- Syncing CRDs to bundle ---"
cp "${REPO_ROOT}/config/crd/bases/"*.yaml "${REPO_ROOT}/bundle/manifests/"

# The generated bundle must reference the new operator digest and nothing else.
echo "--- Verifying bundle ---"
REFS="$(grep -o "${OPERATOR_IMG_REPO}[@:][A-Za-z0-9:._-]*" "${CSV_BUNDLE}" | sort -u)"
if [[ "$REFS" != "${OPERATOR_IMG_REPO}@${DIGEST}" ]]; then
  echo "Operator image references found in bundle CSV:" >&2
  echo "$REFS" >&2
  die "bundle CSV must reference only ${OPERATOR_IMG_REPO}@${DIGEST}"
fi
grep -q "^  version: ${VERSION}$" "${CSV_BUNDLE}" \
  || die "bundle CSV version is not ${VERSION}"

echo ""
echo "=== Digest pinned. Bundle is ready to build: ${BUNDLE_IMG_REPO}:${TAG} ==="
echo ""
git diff --stat
