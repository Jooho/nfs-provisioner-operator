#!/usr/bin/env bash
#
# common.sh -- Shared settings and helpers for the release scripts.
#
# Source this file; do not execute it.
#
# Overridable settings (environment variables):
#   K8S_COMMUNITY_OPERATORS_DIR    local clone of your k8s-operatorhub/community-operators fork
#   COMMUNITY_OPERATORS_PROD_DIR   local clone of your community-operators-prod fork
#   RELEASE_GO_BIN                 directory holding the go toolchain to use, if not already on PATH

RELEASE_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${RELEASE_SCRIPT_DIR}/../.." && pwd)"

OPERATOR_NAME="nfs-provisioner-operator"
OPERATOR_IMG_REPO="quay.io/jooholee/${OPERATOR_NAME}"
BUNDLE_IMG_REPO="quay.io/jooholee/${OPERATOR_NAME}-bundle"
CATALOG_IMG_REPO="quay.io/jooholee/${OPERATOR_NAME}-catalog"
# Bundle image published by the community-operators-prod pipeline after a bundle PR merges.
PROD_PIPELINE_IMG_REPO="quay.io/community-operator-pipeline-prod/${OPERATOR_NAME}"

ENV_FILE="${REPO_ROOT}/env"
CSV_BASE="${REPO_ROOT}/config/manifests/bases/${OPERATOR_NAME}.clusterserviceversion.yaml"
CSV_BUNDLE="${REPO_ROOT}/bundle/manifests/${OPERATOR_NAME}.clusterserviceversion.yaml"
CATALOG_DIR="${REPO_ROOT}/catalog/${OPERATOR_NAME}"

K8S_COMMUNITY_OPERATORS_DIR="${K8S_COMMUNITY_OPERATORS_DIR:-${HOME}/temp/20260213_SPECKIT/k8s-community-operators}"
COMMUNITY_OPERATORS_PROD_DIR="${COMMUNITY_OPERATORS_PROD_DIR:-${HOME}/temp/20260213_SPECKIT/community-operators-prod}"
K8S_COMMUNITY_OPERATORS_UPSTREAM="https://github.com/k8s-operatorhub/community-operators.git"
COMMUNITY_OPERATORS_PROD_UPSTREAM="https://github.com/redhat-openshift-ecosystem/community-operators-prod.git"

if [[ -n "${RELEASE_GO_BIN:-}" ]]; then
  export PATH="${RELEASE_GO_BIN}:${PATH}"
fi

die() {
  echo "ERROR: $*" >&2
  exit 1
}

require_tools() {
  local tool
  for tool in "$@"; do
    command -v "$tool" &>/dev/null || die "required tool not found: $tool"
  done
}

validate_semver() {
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "invalid version format: '$1' (expected: X.Y.Z)"
}

# Read an 'export KEY=value' entry from the env file.
env_value() {
  grep -E "^export $1=" "${ENV_FILE}" | head -1 | cut -d= -f2-
}

# In-place sed that works on both Linux and macOS.
_sed_i() {
  if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' "$@"
  else
    sed -i "$@"
  fi
}

# Print the manifest digest (sha256:...) of an image in a remote registry.
remote_digest() {
  local digest
  digest=$(skopeo inspect --no-tags "docker://$1" | jq -r '.Digest') \
    || die "cannot inspect $1 (is it pushed?)"
  [[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]] || die "unexpected digest for $1: '$digest'"
  echo "$digest"
}
