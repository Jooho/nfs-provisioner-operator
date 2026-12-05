#!/usr/bin/env bash
#
# update-changelog.sh -- Add the section for a release to CHANGELOG.md.
#
# The section body is taken from NOTES_FILE when it is given and not empty.
# Otherwise it is generated from the commit subjects since the previous
# release tag (merge commits and "release:" commits are left out).
#
# Usage:
#   ./hack/release/update-changelog.sh <VERSION> [NOTES_FILE]
#
# Example:
#   ./hack/release/update-changelog.sh 0.0.10
#   ./hack/release/update-changelog.sh 0.0.10 notes.md

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <VERSION> [NOTES_FILE]"
  exit 1
fi

VERSION="$1"
NOTES_FILE="${2:-}"
validate_semver "$VERSION"

CHANGELOG="${REPO_ROOT}/CHANGELOG.md"
cd "${REPO_ROOT}"

if grep -q "^## \[${VERSION}\]" "${CHANGELOG}"; then
  echo "CHANGELOG.md already has a section for ${VERSION}"
  exit 0
fi
grep -q '^## \[' "${CHANGELOG}" || die "no '## [x.y.z]' section found in CHANGELOG.md"

BODY="$(mktemp)"
SECTION="$(mktemp)"
trap 'rm -f "$BODY" "$SECTION"' EXIT

if [[ -n "$NOTES_FILE" && -s "$NOTES_FILE" ]] && grep -q '[^[:space:]]' "$NOTES_FILE"; then
  cat "$NOTES_FILE" > "$BODY"
  echo "Using release notes from ${NOTES_FILE}"
else
  # Previous release = highest release tag below this version (tags exist with and without 'v').
  PREV_TAG="$(git tag --list | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' \
    | sed 's/^v//' | { cat; echo "$VERSION"; } | sort -uV | grep -B1 -x "$VERSION" | head -1)"
  [[ -n "$PREV_TAG" && "$PREV_TAG" != "$VERSION" ]] \
    || die "no earlier release tag found; pass a NOTES_FILE"
  git rev-parse -q --verify "refs/tags/v${PREV_TAG}" >/dev/null && PREV_TAG="v${PREV_TAG}"
  echo "Generating release notes from commits since ${PREV_TAG}"
  {
    echo "### Changed"
    echo ""
    git log --no-merges --reverse --format='- %s' "${PREV_TAG}..HEAD" | grep -v '^- release: v' || true
  } > "$BODY"
fi

{
  echo "## [${VERSION}] - $(date -u +%Y-%m-%d)"
  echo ""
  cat "$BODY"
  echo ""
} > "$SECTION"

# Insert the new section above the most recent one.
awk -v section="$SECTION" '
  /^## \[/ && !done {
    while ((getline line < section) > 0) print line
    done = 1
  }
  { print }
' "${CHANGELOG}" > "${CHANGELOG}.tmp"
mv "${CHANGELOG}.tmp" "${CHANGELOG}"

echo "Added CHANGELOG section for ${VERSION}"
