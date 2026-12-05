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
#   RELEASE_IMAGE_TAG              image tag to push and inspect instead of the version (dry runs)
#   RELEASE_FETCH_DEPTH            fetch upstream main of the community repos with this depth (CI)
#   CONTAINER_TOOL                 podman or docker (default: podman if installed, else docker)
#   RELEASE_PLATFORMS              platforms of the operator and bundle images (default: the four below)

RELEASE_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${RELEASE_SCRIPT_DIR}/../.." && pwd)"

OPERATOR_NAME="nfs-provisioner-operator"
OPERATOR_IMG_REPO="quay.io/jooholee/${OPERATOR_NAME}"
BUNDLE_IMG_REPO="quay.io/jooholee/${OPERATOR_NAME}-bundle"
CATALOG_IMG_REPO="quay.io/jooholee/${OPERATOR_NAME}-catalog"
# Bundle image published by the community-operators-prod pipeline after a bundle PR merges.
PROD_PIPELINE_IMG_REPO="quay.io/community-operator-pipeline-prod/${OPERATOR_NAME}"

# Platforms the operator and bundle images are built for. The CSV advertises
# the same list in its operatorframework.io/arch.* labels; keep them in sync.
RELEASE_PLATFORMS="${RELEASE_PLATFORMS:-linux/amd64,linux/arm64,linux/ppc64le,linux/s390x}"

ENV_FILE="${REPO_ROOT}/env"
CSV_BASE="${REPO_ROOT}/config/manifests/bases/${OPERATOR_NAME}.clusterserviceversion.yaml"
CSV_BUNDLE="${REPO_ROOT}/bundle/manifests/${OPERATOR_NAME}.clusterserviceversion.yaml"
CATALOG_DIR="${REPO_ROOT}/catalog/${OPERATOR_NAME}"

K8S_COMMUNITY_OPERATORS_DIR="${K8S_COMMUNITY_OPERATORS_DIR:-${HOME}/temp/20260213_SPECKIT/k8s-community-operators}"
COMMUNITY_OPERATORS_PROD_DIR="${COMMUNITY_OPERATORS_PROD_DIR:-${HOME}/temp/20260213_SPECKIT/community-operators-prod}"
# Repositories the release branches are cut from. CI points these at the forks
# after syncing them with upstream.
K8S_COMMUNITY_OPERATORS_UPSTREAM="${K8S_COMMUNITY_OPERATORS_UPSTREAM:-https://github.com/k8s-operatorhub/community-operators.git}"
COMMUNITY_OPERATORS_PROD_UPSTREAM="${COMMUNITY_OPERATORS_PROD_UPSTREAM:-https://github.com/redhat-openshift-ecosystem/community-operators-prod.git}"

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

# Tag used for the images of a release: the version, unless overridden for a dry run.
image_tag() {
  echo "${RELEASE_IMAGE_TAG:-$1}"
}

container_tool() {
  if [[ -n "${CONTAINER_TOOL:-}" ]]; then
    echo "${CONTAINER_TOOL}"
  elif command -v podman &>/dev/null; then
    echo podman
  else
    echo docker
  fi
}

# Build an image for every platform in RELEASE_PLATFORMS and push it as one
# multi-arch tag. The Dockerfile must not run anything on the target platform
# (cross-compile in a BUILDPLATFORM stage), so no emulation is needed.
#   build_push_multiarch <image> <dockerfile>
build_push_multiarch() {
  local image="$1" dockerfile="$2" tool
  tool="$(container_tool)"
  if [[ "$tool" == "podman" ]]; then
    podman manifest rm "$image" &>/dev/null || true
    # --no-cache: podman's layer cache does not tell target platforms apart.
    podman build --no-cache --platform "${RELEASE_PLATFORMS}" --manifest "$image" -f "$dockerfile" .
    podman manifest push --all "$image" "docker://${image}"
  else
    # The default docker driver cannot push a multi-platform image.
    docker buildx inspect nfs-release &>/dev/null \
      || docker buildx create --name nfs-release --driver docker-container >/dev/null
    docker buildx build --builder nfs-release --no-cache --platform "${RELEASE_PLATFORMS}" \
      -f "$dockerfile" -t "$image" --push .
  fi
  verify_platforms "$image"
}

# Fail unless the pushed image has a manifest for every platform in RELEASE_PLATFORMS.
verify_platforms() {
  local image="$1" pushed platform
  pushed="$(skopeo inspect --raw "docker://${image}" \
    | jq -r '.manifests[]?.platform | select(.os != "unknown") | .os + "/" + .architecture')" \
    || die "cannot inspect ${image}"
  for platform in ${RELEASE_PLATFORMS//,/ }; do
    grep -qx "$platform" <<<"$pushed" || die "${image} has no ${platform} image (pushed: ${pushed//$'\n'/ })"
  done
  echo "Platforms of ${image}: ${pushed//$'\n'/ }"
}

# Fetch upstream main of a community-operators repo into FETCH_HEAD.
fetch_upstream_main() {
  if [[ -n "${RELEASE_FETCH_DEPTH:-}" ]]; then
    git fetch --quiet --depth "${RELEASE_FETCH_DEPTH}" "$1" main
  else
    git fetch --quiet "$1" main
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
