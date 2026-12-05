#!/usr/bin/env bash
#
# ci-install-tools.sh -- Install the release tools that CI runners do not ship.
#
# Downloads pinned versions of operator-sdk and opm and verifies their
# checksums. skopeo, jq, yq, docker and make are already on GitHub runners;
# kustomize and controller-gen are installed by the Makefile.
#
# Usage:
#   ./hack/release/ci-install-tools.sh <BIN_DIR>

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <BIN_DIR>"
  exit 1
fi

BIN_DIR="$1"
mkdir -p "$BIN_DIR"

OPERATOR_SDK_VERSION="v1.42.3"
OPERATOR_SDK_SHA256="887a3bb0d63ccc4ca47a522d0c8ffac56d9d5246f6a2bd886b4ed23eb2e2672f"
OPM_VERSION="v1.73.0"
OPM_SHA256="cc0768c3ca915ad1fb72f88ad7cfcb533870fdbb6af83de290b66a5439a28140"

install_tool() {
  local name="$1" url="$2" sha256="$3"
  echo "Installing ${name} from ${url}"
  curl -fsSL --retry 3 -o "${BIN_DIR}/${name}" "$url"
  echo "${sha256}  ${BIN_DIR}/${name}" | sha256sum --check --quiet
  chmod +x "${BIN_DIR}/${name}"
}

install_tool operator-sdk \
  "https://github.com/operator-framework/operator-sdk/releases/download/${OPERATOR_SDK_VERSION}/operator-sdk_linux_amd64" \
  "$OPERATOR_SDK_SHA256"
install_tool opm \
  "https://github.com/operator-framework/operator-registry/releases/download/${OPM_VERSION}/linux-amd64-opm" \
  "$OPM_SHA256"

"${BIN_DIR}/operator-sdk" version
"${BIN_DIR}/opm" version
