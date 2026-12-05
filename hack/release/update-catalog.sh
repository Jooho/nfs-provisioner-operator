#!/usr/bin/env bash
#
# update-catalog.sh -- Add a released bundle to the FBC catalog in ./catalog.
#
# Run this AFTER the bundle image is pushed. The bundle is rendered from the
# registry on purpose: rendering the local ./bundle directory produces an entry
# with an empty 'image' field, which OLM cannot install from.
#
# Usage:
#   ./hack/release/update-catalog.sh <NEW_VERSION> <PRIOR_VERSION>
#
# Example:
#   ./hack/release/update-catalog.sh 0.0.10 0.0.9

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
require_tools skopeo jq opm

TAG="$(image_tag "$NEW_VERSION")"
BUNDLE_IMG="${BUNDLE_IMG_REPO}:${TAG}"
NEW_NAME="${OPERATOR_NAME}.v${NEW_VERSION}"
PRIOR_NAME="${OPERATOR_NAME}.v${PRIOR_VERSION}"
BUNDLE_FILE="${CATALOG_DIR}/v${NEW_VERSION}.yaml"
CHANNEL_FILE="${CATALOG_DIR}/channel.yaml"

echo "=== Update FBC catalog: ${NEW_NAME} (replaces ${PRIOR_NAME}) ==="
echo ""

# The pinned digest must be the operator image that is actually in the registry.
PINNED_DIGEST="$(env_value NFS_OPERATOR_PINNED_DIGESTS)"
OPERATOR_DIGEST="$(remote_digest "${OPERATOR_IMG_REPO}:${TAG}")"
if [[ "$PINNED_DIGEST" != "$OPERATOR_DIGEST" ]]; then
  die "env pins ${PINNED_DIGEST} but ${OPERATOR_IMG_REPO}:${TAG} is ${OPERATOR_DIGEST} (run update-digest first)"
fi

echo "--- Rendering ${BUNDLE_IMG} ---"
RENDERED="$(mktemp)"
trap 'rm -f "$RENDERED"' EXIT
opm render "${BUNDLE_IMG}" -o yaml > "$RENDERED"

grep -q "^image: ${BUNDLE_IMG}$" "$RENDERED" \
  || die "rendered bundle has no image reference to ${BUNDLE_IMG}"
grep -q "^name: ${NEW_NAME}$" "$RENDERED" \
  || die "rendered bundle is not ${NEW_NAME} (was the bundle image built from the bumped bundle?)"
grep -q "image: ${OPERATOR_IMG_REPO}@${OPERATOR_DIGEST}$" "$RENDERED" \
  || die "pushed bundle does not reference ${OPERATOR_IMG_REPO}@${OPERATOR_DIGEST}; rebuild and push the bundle image after update-digest"

# Not 'cp': mktemp files are 0600, and the catalog image reads this file as a non-root user.
cat "$RENDERED" > "${BUNDLE_FILE}"
echo "Wrote ${BUNDLE_FILE#"${REPO_ROOT}"/}"

echo "--- Updating channel ---"
if grep -q "^  - name: ${NEW_NAME}$" "${CHANNEL_FILE}"; then
  echo "${NEW_NAME} is already in the channel"
else
  grep -q "^  - name: ${PRIOR_NAME}$" "${CHANNEL_FILE}" \
    || die "${PRIOR_NAME} is not in ${CHANNEL_FILE}"
  # New entries are appended, so 'entries' has to be the last key in the file.
  LAST_LINE="$(grep -v '^[[:space:]]*$' "${CHANNEL_FILE}" | tail -1)"
  [[ "$LAST_LINE" =~ ^\ \ (-\ name|\ \ replaces|\ \ skips|\ \ skipRange): ]] \
    || die "cannot append to ${CHANNEL_FILE}: 'entries' is not the last key"
  printf '  - name: %s\n    replaces: %s\n' "$NEW_NAME" "$PRIOR_NAME" >> "${CHANNEL_FILE}"
  echo "Added ${NEW_NAME} to the channel"
fi

echo "--- Validating catalog ---"
opm validate "${REPO_ROOT}/catalog"

echo ""
echo "=== Catalog is ready to build: ${CATALOG_IMG_REPO}:${TAG} ==="
