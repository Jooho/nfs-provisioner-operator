#!/usr/bin/env bash
#
# prepare-prod-catalog.sh -- Stage the FBC catalog update in the community-operators-prod fork.
#
# community-operators-prod publishes a bundle in two steps: the bundle PR is
# merged first, the upstream pipeline then builds and publishes the bundle
# image, and a second PR adds that image to the catalog template and the
# rendered catalogs. This script prepares that second PR, so it can only run
# after the bundle PR for <NEW_VERSION> has merged.
#
# Creates the branch nfs-provisioner-operator-<NEW_VERSION>-catalog from the
# current upstream main. It does not commit, push or open a PR.
#
# Usage:
#   ./hack/release/prepare-prod-catalog.sh <NEW_VERSION> <PRIOR_VERSION>
#
# Example:
#   ./hack/release/prepare-prod-catalog.sh 0.0.10 0.0.9

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <NEW_VERSION> <PRIOR_VERSION>"
  exit 1
fi

NEW_VERSION="$1"
PRIOR_VERSION="$2"
validate_semver "$NEW_VERSION"
validate_semver "$PRIOR_VERSION"
require_tools skopeo jq yq make

FORK_DIR="${COMMUNITY_OPERATORS_PROD_DIR}"
BRANCH="${OPERATOR_NAME}-${NEW_VERSION}-catalog"
OPERATOR_REL="operators/${OPERATOR_NAME}"
TEMPLATE_REL="${OPERATOR_REL}/catalog-templates/basic-template.yaml"
CHANNEL="alpha"
NEW_NAME="${OPERATOR_NAME}.v${NEW_VERSION}"
PRIOR_NAME="${OPERATOR_NAME}.v${PRIOR_VERSION}"

[[ -d "${FORK_DIR}/.git" ]] || die "fork not found at ${FORK_DIR}"

cd "${FORK_DIR}"
if ! git diff --quiet || ! git diff --cached --quiet; then
  die "${FORK_DIR} has uncommitted changes"
fi

echo "=== Stage catalog update for ${NEW_NAME} in ${FORK_DIR} ==="
echo ""

echo "--- Fetching upstream main ---"
git fetch --quiet "${COMMUNITY_OPERATORS_PROD_UPSTREAM}" main
git cat-file -e "FETCH_HEAD:${OPERATOR_REL}/${NEW_VERSION}" 2>/dev/null \
  || die "${OPERATOR_REL}/${NEW_VERSION} is not on upstream main yet (bundle PR not merged?)"

# The pipeline publishes the bundle image only after the bundle PR merges.
DIGEST="$(remote_digest "${PROD_PIPELINE_IMG_REPO}:${NEW_VERSION}")"
BUNDLE_IMG="${PROD_PIPELINE_IMG_REPO}@${DIGEST}"
echo "Pipeline bundle image: ${BUNDLE_IMG}"

git checkout --quiet -B "${BRANCH}" FETCH_HEAD

echo "--- Updating ${TEMPLATE_REL} ---"
NEW_NAME="$NEW_NAME" yq -e '
  [.entries[] | select(.schema == "olm.channel" and .name == "'"${CHANNEL}"'")
    | .entries[] | select(.name == strenv(NEW_NAME))] | length == 0
' "${TEMPLATE_REL}" &>/dev/null \
  || die "${NEW_NAME} is already in channel ${CHANNEL} of the template"
PRIOR_NAME="$PRIOR_NAME" yq -e '
  [.entries[] | select(.schema == "olm.channel" and .name == "'"${CHANNEL}"'")
    | .entries[] | select(.name == strenv(PRIOR_NAME))] | length == 1
' "${TEMPLATE_REL}" &>/dev/null \
  || die "${PRIOR_NAME} is not in channel ${CHANNEL} of the template"

# Edit the template as text so its formatting is preserved (yq would re-indent
# the whole file), then check the result structurally.
TEMPLATE_TMP="$(mktemp)"
trap 'rm -f "$TEMPLATE_TMP"' EXIT
awk -v channel_line="  name: ${CHANNEL}" \
    -v new_name="$NEW_NAME" -v prior_name="$PRIOR_NAME" -v bundle_img="$BUNDLE_IMG" '
  $0 == channel_line && !channel_done {
    print "  - name: " new_name
    print "    replaces: " prior_name
    channel_done = 1
  }
  $0 == "schema: olm.template.basic" && !bundle_done {
    print "- image: " bundle_img
    print "  schema: olm.bundle"
    bundle_done = 1
  }
  { print }
  END { if (!channel_done || !bundle_done) exit 1 }
' "${TEMPLATE_REL}" > "$TEMPLATE_TMP" \
  || die "unexpected layout in ${TEMPLATE_REL}; update it by hand"
cp "$TEMPLATE_TMP" "${TEMPLATE_REL}"

LAST_CHANNEL_ENTRY="$(yq '[.entries[] | select(.schema == "olm.channel" and .name == "'"${CHANNEL}"'")]
  | .[0].entries[-1] | .name + " " + .replaces' "${TEMPLATE_REL}")"
LAST_ENTRY="$(yq '.entries[-1] | .image + " " + .schema' "${TEMPLATE_REL}")"
if [[ "$LAST_CHANNEL_ENTRY" != "${NEW_NAME} ${PRIOR_NAME}" || "$LAST_ENTRY" != "${BUNDLE_IMG} olm.bundle" ]]; then
  die "template edit did not produce the expected entries in ${TEMPLATE_REL}"
fi

# 'make catalogs' is the upstream-provided target: it renders the template into
# every catalog listed in ci.yaml.
echo "--- Rendering catalogs ---"
make -C "${OPERATOR_REL}" catalogs
VALIDATION="$(make -C "${OPERATOR_REL}" validate-catalogs 2>&1)"
echo "$VALIDATION"
if grep -q "validation failed" <<<"$VALIDATION"; then
  die "catalog validation failed"
fi

git add "${TEMPLATE_REL}" catalogs
CATALOGS="$(git diff --cached --name-only -- catalogs | cut -d/ -f2 | sort -uV | paste -sd, -)"
[[ -n "$CATALOGS" ]] || die "no catalog changed"

echo ""
git status --short
echo ""
echo "=== Staged on branch ${BRANCH}. Review, then commit, push and open the PR. ==="
echo "PR title: Catalog update [${OPERATOR_NAME}] [${CATALOGS}]"
