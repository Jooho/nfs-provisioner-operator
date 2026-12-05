---
name: operator-release
description: |
  Agentic release pipeline: verify -> bump-version -> push operator -> pin digest -> bundle -> FBC catalog -> release PR + community-operators PRs,
  then --finalize for the git tag, GitHub Release and the community-operators-prod catalog PR.
  Dry-run support and human approval gates before every outward-facing step.
argument-hint: "<version> [--skip-pr] [--dry-run] [--finalize]"
user-invocable: true
---

# Operator Release Skill

Release the NFS Provisioner Operator with an agentic pipeline: automated steps with human approval at critical gates.

A release runs in two sessions, because two steps can only happen after other people's pipelines finish:

1. `/operator-release <version>` -- build, push, and open the PRs.
2. `/operator-release <version> --finalize` -- after the PRs merge: tag, GitHub Release, and the community-operators-prod catalog PR.

## Arguments

| Argument | Description | Example |
|----------|-------------|---------|
| `<version>` | Version to release (required, `X.Y.Z` without `v`) | `/operator-release 0.0.10` |
| `--skip-pr` | Skip the community-operators PRs (the release PR to this repo is still offered) | `/operator-release 0.0.10 --skip-pr` |
| `--dry-run` | Show what would be done without executing | `/operator-release 0.0.10 --dry-run` |
| `--finalize` | Post-merge steps: tag, GitHub Release, prod catalog PR | `/operator-release 0.0.10 --finalize` |

## Prerequisites

Before running this skill, verify with:
```bash
make validate-release
```

Required:
1. `podman` logged into `quay.io`
2. `gh` CLI authenticated
3. `go`, `make`, `kustomize`, `operator-sdk`, `opm`, `skopeo`, `jq`, `yq` available
4. `git config user.signingkey` set (release commits and tags are signed)
5. Community operator repos cloned as forks, with no uncommitted changes.
   Default locations, overridable with environment variables:
   - `K8S_COMMUNITY_OPERATORS_DIR` (default `~/temp/20260213_SPECKIT/k8s-community-operators`)
   - `COMMUNITY_OPERATORS_PROD_DIR` (default `~/temp/20260213_SPECKIT/community-operators-prod`)

If the `go` on PATH does not match `go.mod`, set `RELEASE_GO_BIN` to the directory of the right toolchain
(for example `export RELEASE_GO_BIN=~/dev/lang/go/bin`). The release scripts prepend it to PATH.

## Ordering rules (do not reorder)

The bundle CSV references the operator image by digest, and the catalog references the bundle image. So:

1. Push the operator image, THEN pin its digest (`make release-digest`), THEN build the bundle image.
   A bundle built before the digest is pinned still deploys the previous release.
2. Push the bundle image, THEN render the catalog from the registry (`make release-catalog`).
   Do not use `opm render ./bundle` for the catalog: it writes `image: ""`, which OLM cannot install from.

`make release-catalog` refuses to continue if the pushed bundle does not reference the pushed operator digest.

## Release Pipeline

### Phase 0: Prerequisites & Version Setup

1. Run `make validate-release` -- abort if any check fails
2. Read current version from `env` file (`VERSION` variable) as PREV_VERSION
3. Read the `<version>` argument as NEW_VERSION
4. If `--finalize`: `env` already carries NEW_VERSION, so take PREV_VERSION from the `replaces` field of
   `config/manifests/bases/nfs-provisioner-operator.clusterserviceversion.yaml`, then skip to "Finalize" below
5. If `--dry-run`: Run `make bump-version NEW_VERSION={NEW_VERSION} PRIOR_VERSION={PREV_VERSION} DRY_RUN=true` and stop
6. Confirm with user: "Release v{NEW_VERSION} (replaces v{PREV_VERSION})?"

### Phase 1: Verify

Run `/operator-verify --scope unit` to ensure tests pass before making any changes.
If verification fails -> STOP and report.

### Phase 2: Release Branch, Version Bump, Changelog

The working tree must be clean. Work on a release branch, never on `main`:

```bash
git fetch origin
git switch -c release-v{NEW_VERSION} origin/main
make bump-version NEW_VERSION={NEW_VERSION} PRIOR_VERSION={PREV_VERSION}
```

`make bump-version`:
- Updates `env` and `env.sh` (VERSION field)
- Updates `config/manifests/bases/` CSV `replaces` field
- Runs `make bundle` to regenerate bundle manifests
- Syncs CRDs to `bundle/manifests/`
- Shows `git diff` of all changes

The bundle still pins the PREV_VERSION operator digest at this point. That is expected; Phase 4 fixes it.

Then add a `## [{NEW_VERSION}] - {YYYY-MM-DD}` section at the top of `CHANGELOG.md`
(Keep a Changelog format, same style as the existing sections). Draft it from
`git log --oneline v{PREV_VERSION}..HEAD` and the merged PRs since the previous release.

### -- GATE 1: Version Review --

Show the bump-version diff and the new CHANGELOG section to the user.

**Ask**: "Version bump complete. Review the diff and changelog above. Approve to proceed with image build, or reject to revert all changes."

- **Approve** -> Continue to Phase 3
- **Reject** -> Revert and STOP:
  ```bash
  git restore env env.sh config/ bundle/ bundle.Dockerfile CHANGELOG.md
  git switch main && git branch -D release-v{NEW_VERSION}
  ```

### Phase 3: Build Operator Image (local only)

```bash
podman build --no-cache -t quay.io/jooholee/nfs-provisioner-operator:{NEW_VERSION} .
```

### -- GATE 2: Push Confirmation --

Nothing has left the machine yet. Show everything Phase 4 will push:
```
Images to push:
  - quay.io/jooholee/nfs-provisioner-operator:{NEW_VERSION}
  - quay.io/jooholee/nfs-provisioner-operator-bundle:{NEW_VERSION}
  - quay.io/jooholee/nfs-provisioner-operator-catalog:{NEW_VERSION}
```

**Ask**: "Push these images to quay.io?"

- **Approve** -> Continue to Phase 4
- **Reject** -> Nothing was pushed. Revert as in Gate 1 and STOP.

### Phase 4: Push Operator -> Pin Digest -> Bundle -> Catalog

Run strictly in this order. Stop at the first failure; every step can be re-run.
`make release-images PRIOR_VERSION={PREV_VERSION}` runs all five steps below in one go.

```bash
# 1. Push the operator image
podman push quay.io/jooholee/nfs-provisioner-operator:{NEW_VERSION}

# 2. Pin its digest (env, env.sh, CSV, kustomization) and regenerate the bundle.
#    Fails unless the bundle CSV references only the new digest.
make release-digest

# 3. Build and push the bundle image from the regenerated bundle
podman build -f bundle.Dockerfile -t quay.io/jooholee/nfs-provisioner-operator-bundle:{NEW_VERSION} .
podman push quay.io/jooholee/nfs-provisioner-operator-bundle:{NEW_VERSION}

# 4. Render the pushed bundle into catalog/, add it to the channel, validate.
#    Fails if the pushed bundle does not reference the pushed operator digest.
make release-catalog PRIOR_VERSION={PREV_VERSION}

# 5. Build and push the catalog image
podman build --no-cache -f catalog.Dockerfile \
  -t quay.io/jooholee/nfs-provisioner-operator-catalog:{NEW_VERSION} .
podman push quay.io/jooholee/nfs-provisioner-operator-catalog:{NEW_VERSION}
```

### Phase 5: Commit Release

```bash
git add env env.sh bundle/ bundle.Dockerfile catalog/ config/ CHANGELOG.md
git status --short   # nothing else should be modified
git commit -S -s -m "release: v{NEW_VERSION}"
```

**IMPORTANT**: Always use `-S -s` flags for signed commits with sign-off.

### Phase 6: Submit PRs

### -- GATE 3: PR Approval --

Show (omit 2 and 3 with `--skip-pr`):
```
PRs to create:
  1. Jooho/nfs-provisioner-operator -- release: v{NEW_VERSION}
  2. k8s-operatorhub/community-operators -- operator nfs-provisioner-operator ({NEW_VERSION})
  3. redhat-openshift-ecosystem/community-operators-prod -- operator nfs-provisioner-operator ({NEW_VERSION})
```

**Ask**: "Create these PRs?"

- **Approve** -> Create PRs
- **Reject** -> Release committed locally on `release-v{NEW_VERSION}` but no PRs created. STOP.

The community repos expect the PR title `operator nfs-provisioner-operator ({NEW_VERSION})` -- singular `operator`.

#### 6a. Release PR (this repo)

```bash
git push -u origin release-v{NEW_VERSION}
gh pr create --base main --head release-v{NEW_VERSION} \
  --title "release: v{NEW_VERSION}" \
  --body "Version bump, bundle and FBC catalog for v{NEW_VERSION}. Images are already on quay.io."
```

#### 6b. k8s-operatorhub/community-operators

```bash
# Creates branch nfs-provisioner-operator-{NEW_VERSION} from upstream main and stages the bundle
./hack/release/prepare-community-bundle.sh k8s {NEW_VERSION}

cd "${K8S_COMMUNITY_OPERATORS_DIR:-$HOME/temp/20260213_SPECKIT/k8s-community-operators}"
git commit -S -s -m "operator nfs-provisioner-operator ({NEW_VERSION})"
git push origin nfs-provisioner-operator-{NEW_VERSION} --force-with-lease

gh pr create \
  --repo k8s-operatorhub/community-operators \
  --head Jooho:nfs-provisioner-operator-{NEW_VERSION} \
  --base main \
  --title "operator nfs-provisioner-operator ({NEW_VERSION})" \
  --body "Upgrade from {PREV_VERSION}. See CSV for details."
```

#### 6c. redhat-openshift-ecosystem/community-operators-prod (bundle PR only)

This PR contains ONLY the bundle directory. Do not touch `catalog-templates/` or `catalogs/` here:
the catalog needs the bundle image that the upstream pipeline builds after this PR merges.
The catalog PR is created by `--finalize`.

```bash
./hack/release/prepare-community-bundle.sh prod {NEW_VERSION}

cd "${COMMUNITY_OPERATORS_PROD_DIR:-$HOME/temp/20260213_SPECKIT/community-operators-prod}"
git commit -S -s -m "operator nfs-provisioner-operator ({NEW_VERSION})"
git push origin nfs-provisioner-operator-{NEW_VERSION} --force-with-lease

gh pr create \
  --repo redhat-openshift-ecosystem/community-operators-prod \
  --head Jooho:nfs-provisioner-operator-{NEW_VERSION} \
  --base main \
  --title "operator nfs-provisioner-operator ({NEW_VERSION})" \
  --body "Upgrade from {PREV_VERSION}. Catalog update follows in a separate PR."
```

### Phase 7: Summary Report

Display:
```
Operator Release v{NEW_VERSION}: images pushed, PRs open
--------------------------------------------------------
Images:
  [ok] quay.io/jooholee/nfs-provisioner-operator:{NEW_VERSION}
  [ok] quay.io/jooholee/nfs-provisioner-operator-bundle:{NEW_VERSION}
  [ok] quay.io/jooholee/nfs-provisioner-operator-catalog:{NEW_VERSION}

PRs:
  [ok] Jooho/nfs-provisioner-operator#XXXX (release PR)
  [ok] k8s-operatorhub/community-operators#XXXX
  [ok] community-operators-prod#XXXX (bundle)

Still to do, after the PRs merge:
  /operator-release {NEW_VERSION} --finalize
    - git tag v{NEW_VERSION} + GitHub Release
    - community-operators-prod catalog PR
```

## Finalize (`--finalize`)

Each step checks its own precondition. Do the steps whose precondition holds, report the rest as still
pending, and tell the user to run `--finalize` again later. Skip steps that are already done.

### F1. Git Tag + GitHub Release

Precondition: the release PR is merged.

```bash
MERGE_SHA=$(gh pr list --head release-v{NEW_VERSION} --state merged --json mergeCommit -q '.[0].mergeCommit.oid')
git fetch origin
git show "${MERGE_SHA}:env" | grep '^export VERSION='   # must print {NEW_VERSION}
git ls-remote --tags origin v{NEW_VERSION}               # must print nothing
```

If `MERGE_SHA` is empty the PR is not merged yet -> pending. Never tag a commit whose `env` does not carry
`VERSION={NEW_VERSION}`.

### -- GATE 4: Tag Approval --

Show the tag name `v{NEW_VERSION}`, `MERGE_SHA` and its subject line.

**Ask**: "Tag this commit as v{NEW_VERSION} and publish the GitHub Release?"

- **Approve**:
  ```bash
  git tag -s v{NEW_VERSION} "${MERGE_SHA}" -m "release: v{NEW_VERSION}"
  git push origin v{NEW_VERSION}

  # Release notes = the CHANGELOG section for this version
  NOTES=$(mktemp)
  awk '/^## \[{NEW_VERSION}\]/{found=1; next} /^## \[/{found=0} found' CHANGELOG.md > "$NOTES"
  gh release create v{NEW_VERSION} --verify-tag --title "v{NEW_VERSION}" --notes-file "$NOTES"
  ```
- **Reject** -> skip F1.

Tags are always `v{NEW_VERSION}` (with the `v` prefix).

### F2. community-operators-prod Catalog PR

Precondition: the prod bundle PR (6c) is merged and the pipeline has published
`quay.io/community-operator-pipeline-prod/nfs-provisioner-operator:{NEW_VERSION}`.
The script checks both and exits with an error if either is missing -> pending.

```bash
# Creates branch nfs-provisioner-operator-{NEW_VERSION}-catalog from upstream main, adds the pipeline
# bundle image to catalog-templates/basic-template.yaml, renders and validates the catalogs, stages the result.
# Prints the PR title to use.
./hack/release/prepare-prod-catalog.sh {NEW_VERSION} {PREV_VERSION}
```

### -- GATE 5: Catalog PR Approval --

Show `git diff --cached --stat` from the fork and the PR title printed by the script.

**Ask**: "Create the catalog PR?"

- **Approve**:
  ```bash
  cd "${COMMUNITY_OPERATORS_PROD_DIR:-$HOME/temp/20260213_SPECKIT/community-operators-prod}"
  git commit -S -s -m "Add nfs-provisioner-operator {NEW_VERSION} to FBC catalogs"
  git push origin nfs-provisioner-operator-{NEW_VERSION}-catalog --force-with-lease

  gh pr create \
    --repo redhat-openshift-ecosystem/community-operators-prod \
    --head Jooho:nfs-provisioner-operator-{NEW_VERSION}-catalog \
    --base main \
    --title "<title printed by the script>" \
    --body "Add nfs-provisioner-operator {NEW_VERSION} to the FBC catalogs. Follow-up to the bundle PR #XXXX."
  ```
- **Reject** -> changes stay staged on the local branch. STOP.

### F3. Final Report

List what was done in this run and what is still pending.

## Approval Gates Summary

| Gate | Before | Shows | On Reject |
|------|--------|-------|-----------|
| G1: Version Review | Image build | git diff of version changes, CHANGELOG section | Revert all file changes, delete release branch |
| G2: Push Confirmation | First image push | All three image names and tags | Nothing pushed; revert as G1 |
| G3: PR Approval | PR creation | Target repos and PR titles | Keep commit on the local release branch, no PRs |
| G4: Tag Approval | Tag push, GitHub Release | Tag name and target commit | No tag, no release |
| G5: Catalog PR Approval | Prod catalog PR | Staged diff and PR title | Keep changes staged locally |

## Abort & Rollback

- G1 / G2 reject: no external side effects. Revert the files and delete the release branch.
- Failure inside Phase 4: images pushed so far stay in quay.io under the `{NEW_VERSION}` tag.
  Fix the cause and re-run Phase 4 from step 1; the tags are overwritten. Nothing references them
  until the PRs are opened.
- G3 reject: release committed locally, push manually later if desired.

Rollback after the PRs are open:
```bash
gh pr close <PR_NUMBER> --repo <repo>
git push origin --delete release-v{NEW_VERSION}

# in each community-operators fork
git push origin --delete nfs-provisioner-operator-{NEW_VERSION}
```

A pushed tag or a published GitHub Release is public. Do not delete or move one without asking the user.

## Usage Examples

```bash
# Full release with PRs
/operator-release 0.0.10

# Preview what would happen
/operator-release 0.0.10 --dry-run

# Build, push and open only the release PR (no community-operators PRs)
/operator-release 0.0.10 --skip-pr

# After the PRs merge: tag, GitHub Release, prod catalog PR
/operator-release 0.0.10 --finalize
```
