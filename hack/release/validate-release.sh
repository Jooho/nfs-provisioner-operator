#!/usr/bin/env bash
#
# validate-release.sh — Check all prerequisites for a release.
#
# Usage:
#   ./hack/release/validate-release.sh
#
# Checks: container CLI, registry login, gh auth, required tools, fork repos, commit signing

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

PASS=0
FAIL=0
WARN=0

check_pass() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
check_fail() { echo "  ✗ $1"; FAIL=$((FAIL + 1)); }
check_warn() { echo "  ! $1"; WARN=$((WARN + 1)); }

echo "=== Release Prerequisites Check ==="
echo ""

# ─── Container CLI ────────────────────────────────────────────────────

echo "Container CLI:"
if command -v podman &>/dev/null; then
  check_pass "podman found: $(podman --version)"
elif command -v docker &>/dev/null; then
  check_pass "docker found: $(docker --version)"
else
  check_fail "No container CLI found (podman or docker required)"
fi

# ─── Registry login ───────────────────────────────────────────────────

echo ""
echo "Registry login:"
if command -v podman &>/dev/null; then
  if podman login --get-login quay.io &>/dev/null; then
    check_pass "Logged into quay.io (podman)"
  else
    check_fail "Not logged into quay.io — run: podman login quay.io"
  fi
elif command -v docker &>/dev/null; then
  if docker login --username "" --password "" quay.io 2>&1 | grep -q "Login Succeeded\|Already logged in" || \
     grep -q "quay.io" ~/.docker/config.json 2>/dev/null; then
    check_pass "Logged into quay.io (docker)"
  else
    check_fail "Not logged into quay.io — run: docker login quay.io"
  fi
else
  check_fail "Cannot check registry login without container CLI"
fi

# ─── GitHub CLI ───────────────────────────────────────────────────────

echo ""
echo "GitHub CLI:"
if command -v gh &>/dev/null; then
  if gh auth status &>/dev/null; then
    check_pass "gh CLI authenticated"
  else
    check_fail "gh CLI not authenticated — run: gh auth login"
  fi
else
  check_fail "gh CLI not found — install from https://cli.github.com/"
fi

# ─── Required tools ──────────────────────────────────────────────────

echo ""
echo "Required tools:"
for tool in go make kustomize operator-sdk opm skopeo jq yq; do
  if command -v "$tool" &>/dev/null; then
    check_pass "$tool found"
  else
    check_fail "$tool not found"
  fi
done

# ─── Fork repos ──────────────────────────────────────────────────────

echo ""
echo "Community operator fork repos:"

check_fork() {
  local name="$1" dir="$2" var="$3"
  if [[ ! -d "$dir/.git" ]]; then
    check_fail "$name not found at $dir (set $var to override)"
  elif [[ -n "$(git -C "$dir" status --porcelain --untracked-files=no)" ]]; then
    check_fail "$name has uncommitted changes: $dir"
  else
    check_pass "$name: $dir"
  fi
}

# Release branches are created from upstream main, so the fork's own main
# does not have to be up to date.
check_fork "k8s-community-operators" "${K8S_COMMUNITY_OPERATORS_DIR}" "K8S_COMMUNITY_OPERATORS_DIR"
check_fork "community-operators-prod" "${COMMUNITY_OPERATORS_PROD_DIR}" "COMMUNITY_OPERATORS_PROD_DIR"

# --- Commit signing ---

echo ""
echo "Commit signing:"
if [[ -n "$(git -C "${REPO_ROOT}" config user.signingkey)" ]]; then
  check_pass "git user.signingkey is set"
else
  check_fail "git user.signingkey is not set (release commits and tags are signed)"
fi

# ─── Summary ─────────────────────────────────────────────────────────

echo ""
echo "=== Summary ==="
echo "  Passed: $PASS"
echo "  Failed: $FAIL"
echo "  Warnings: $WARN"
echo ""

if [[ $FAIL -gt 0 ]]; then
  echo "✗ Prerequisites NOT met. Fix the above issues before releasing."
  exit 1
else
  echo "✓ All prerequisites met. Ready to release."
  exit 0
fi
