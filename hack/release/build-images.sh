#!/usr/bin/env bash
#
# build-images.sh -- Build and push the operator, bundle and catalog images of a release.
#
# The images reference each other, so the order is fixed:
#   operator image -> pin its digest -> bundle image -> render catalog -> catalog image
#
# The operator and bundle images are multi-arch (RELEASE_PLATFORMS in common.sh).
# The catalog image is built for the host platform only: its Dockerfile runs opm.
#
# Run after bump-version. Every step can be re-run; pushed tags are overwritten.
# Requires a registry login for the container tool.
#
# Usage:
#   ./hack/release/build-images.sh <NEW_VERSION> <PRIOR_VERSION>
#
# Example:
#   ./hack/release/build-images.sh 0.0.10 0.0.9

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <NEW_VERSION> <PRIOR_VERSION>"
  echo "Example: $0 0.0.10 0.0.9"
  exit 1
fi

NEW_VERSION="$1"
PRIOR_VERSION="$2"
validate_semver "$NEW_VERSION"
validate_semver "$PRIOR_VERSION"

TOOL="$(container_tool)"
require_tools "$TOOL" skopeo jq opm make
TAG="$(image_tag "$NEW_VERSION")"
OPERATOR_IMG="${OPERATOR_IMG_REPO}:${TAG}"
BUNDLE_IMG="${BUNDLE_IMG_REPO}:${TAG}"
CATALOG_IMG="${CATALOG_IMG_REPO}:${TAG}"

[[ "$(env_value VERSION)" == "$NEW_VERSION" ]] \
  || die "VERSION in env is $(env_value VERSION), expected $NEW_VERSION (run bump-version first)"

cd "${REPO_ROOT}"

echo "=== [1/5] Operator image: ${OPERATOR_IMG} ==="
build_push_multiarch "${OPERATOR_IMG}" Dockerfile

echo "=== [2/5] Pin operator digest, regenerate bundle ==="
"${RELEASE_SCRIPT_DIR}/update-digest.sh" "$NEW_VERSION"

echo "=== [3/5] Bundle image: ${BUNDLE_IMG} ==="
build_push_multiarch "${BUNDLE_IMG}" bundle.Dockerfile

echo "=== [4/5] Render catalog ==="
"${RELEASE_SCRIPT_DIR}/update-catalog.sh" "$NEW_VERSION" "$PRIOR_VERSION"

echo "=== [5/5] Catalog image: ${CATALOG_IMG} ==="
"$TOOL" build --no-cache -f catalog.Dockerfile -t "${CATALOG_IMG}" .
"$TOOL" push "${CATALOG_IMG}"

echo ""
echo "=== Images pushed ==="
echo "  ${OPERATOR_IMG}"
echo "  ${BUNDLE_IMG}"
echo "  ${CATALOG_IMG}"
