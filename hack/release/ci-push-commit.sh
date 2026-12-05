#!/usr/bin/env bash
#
# ci-push-commit.sh -- Publish the local HEAD commit to a new branch through the GitHub API.
#
# main only accepts signed commits. A commit pushed with git from a CI runner
# is unsigned; a commit created through the API is signed by GitHub and shows
# as verified. This script re-creates HEAD (one commit on top of its parent)
# on a new remote branch that way, then checks that the remote tree is
# identical to the local one.
#
# Requires GH_TOKEN (contents: write) and GITHUB_REPOSITORY.
#
# Usage:
#   ./hack/release/ci-push-commit.sh <BRANCH>

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <BRANCH>"
  exit 1
fi

BRANCH="$1"
[[ -n "${GITHUB_REPOSITORY:-}" ]] || die "GITHUB_REPOSITORY is not set"
require_tools gh jq git base64

cd "${REPO_ROOT}"
BASE_SHA="$(git rev-parse HEAD~1)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The API keeps the mode of a file that already exists and creates new files
# as 0644. It cannot change a mode, so refuse commits that would need that.
if git diff --raw --no-renames HEAD~1 HEAD | awk '
     { old = substr($1, 2); new = $2 }
     new == "000000" { next }                    # deleted
     old == "000000" && new == "100644" { next } # added as a regular file
     old == new { next }                         # modified, same mode
     { bad = 1 }
     END { exit !bad }'; then
  die "the commit adds a non-0644 file or changes a file mode; the API cannot do that"
fi

: > "$WORK/additions.jsonl"
: > "$WORK/deletions.jsonl"
while IFS=$'\t' read -r status path; do
  case "$status" in
    A|M)
      base64 -w0 "$path" > "$WORK/content.b64"
      jq -cn --arg path "$path" --rawfile contents "$WORK/content.b64" \
        '{path: $path, contents: $contents}' >> "$WORK/additions.jsonl"
      ;;
    D)
      jq -cn --arg path "$path" '{path: $path}' >> "$WORK/deletions.jsonl"
      ;;
    *) die "unsupported change '$status' for $path" ;;
  esac
done < <(git diff --name-status --no-renames HEAD~1 HEAD)

git log -1 --format=%s > "$WORK/headline.txt"
git log -1 --format=%b > "$WORK/body.txt"

jq -n \
  --arg repo "$GITHUB_REPOSITORY" --arg branch "$BRANCH" --arg base "$BASE_SHA" \
  --rawfile headline "$WORK/headline.txt" --rawfile body "$WORK/body.txt" \
  --slurpfile additions "$WORK/additions.jsonl" --slurpfile deletions "$WORK/deletions.jsonl" '
  {
    query: "mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }",
    variables: { input: {
      branch: { repositoryNameWithOwner: $repo, branchName: $branch },
      expectedHeadOid: $base,
      message: { headline: ($headline | rtrimstr("\n")), body: ($body | rtrimstr("\n")) },
      fileChanges: { additions: $additions, deletions: $deletions }
    } }
  }' > "$WORK/request.json"

echo "--- Creating branch ${BRANCH} at ${BASE_SHA:0:7} ---"
gh api "repos/${GITHUB_REPOSITORY}/git/refs" -f "ref=refs/heads/${BRANCH}" -f "sha=${BASE_SHA}" --silent

echo "--- Creating the commit through the API ---"
OID="$(gh api graphql --input "$WORK/request.json" --jq '.data.createCommitOnBranch.commit.oid')"
[[ "$OID" =~ ^[a-f0-9]{40}$ ]] || die "the API did not return a commit"

echo "--- Verifying ---"
git fetch --quiet "https://github.com/${GITHUB_REPOSITORY}.git" "$OID"
[[ "$(git rev-parse "${OID}^{tree}")" == "$(git rev-parse 'HEAD^{tree}')" ]] \
  || die "remote commit ${OID} does not match the local tree"
VERIFIED="$(gh api "repos/${GITHUB_REPOSITORY}/commits/${OID}" --jq '.commit.verification.verified')"
[[ "$VERIFIED" == "true" ]] || die "commit ${OID} is not verified"

echo "Pushed ${OID} to ${BRANCH} (verified)"
