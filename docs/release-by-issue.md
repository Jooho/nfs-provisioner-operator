# Release by Issue

Release the operator by opening a GitHub issue. GitHub Actions does the work and reports back on the issue.

This is the CI counterpart of the local, agent-driven flow in [release.md](release.md). Both use the same scripts in `hack/release/`, so either one can finish a release the other started.

## Quick Start

1. Open a new issue with the **Release** form and enter the version, for example `0.0.10`.
2. Wait for the comment with the release PR link. Review and merge the PR.
3. Open the two upstream bundle PRs from the links posted on the issue.
4. After the community-operators-prod bundle PR is merged, open the catalog PR from the link posted on the issue.

To try it without releasing anything, set **Dry run** to `Yes` in the form.

## What Happens

```
You                                 GitHub Actions
---                                 --------------
open "Release" issue      ->  1. Release - Prepare
                                   unit tests, version bump, CHANGELOG
                                   push operator, bundle, catalog images
                                   open the release PR

merge the release PR      ->  2. Release - Publish
                                   tag v<version> + GitHub Release
                                   push the bundle branch to both forks
                                   post "open PR" links

open the 2 upstream PRs
(upstream merges them)    ->  3. Release - Prod Catalog (every 6 hours)
                                   wait for the upstream bundle image
                                   push the catalog branch to the fork
                                   post "open PR" link, close the issue

open the catalog PR
```

| Stage | Workflow | Trigger | Result |
|-------|----------|---------|--------|
| 1 | `release-prepare.yaml` | Release issue opened or reopened by the repo owner | Images on quay.io, release PR |
| 2 | `release-publish.yaml` | Release PR merged | Tag, GitHub Release, bundle branches in the forks |
| 3 | `release-catalog.yaml` | Schedule, every 6 hours | Catalog branch in the prod fork, issue closed |

Every stage comments on the release issue: what it did, the links you need, or the failed run.

## What Stays Manual, and Why

- **Merging the release PR.** This is the approval for the tag, the GitHub Release and everything that follows. Nothing public except the images exists before it.
- **Opening the three upstream PRs.** The workflows push a branch to your fork and post a link with the title and body prefilled; you click "Create pull request". From a terminal, `./hack/release/open-community-prs.sh bundle` and `./hack/release/open-community-prs.sh catalog` do the same with your own `gh` login (the version is read from the `env` file). The release token is limited to three repositories you own and cannot open PRs elsewhere. That is deliberate: a broader token would have write access to every repository your account can reach.

## The Release Issue

| Field | Meaning |
|-------|---------|
| Version | `X.Y.Z`, higher than `VERSION` in the `env` file. A leading `v` is accepted. |
| Dry run | `Yes` runs stage 1 only, pushes the images as `:dryrun` and creates no branch, PR, tag or release. |
| Release notes | Body of the CHANGELOG section. Empty: generated from the commit subjects since the previous release tag. |

A release only starts when the issue has the `release` label (the form adds it) and was opened by the repository owner. Issues from anyone else are ignored.

Keep the issue open until stage 3 closes it. Stage 3 finds the release it has to finish through the open issue.

## Stage Details

### 1. Prepare

Runs `go test ./pkg/...`, `make bump-version`, `make release-changelog` and `make release-images`, then commits `release: v<version>` on the branch `release-v<version>` and opens the PR.

`make release-images` pushes in a fixed order, because each image references the previous one: operator image, pin its digest in the bundle, bundle image, render the catalog from the pushed bundle, catalog image.

The operator and bundle images are pushed for linux/amd64, arm64, ppc64le and s390x under one tag. The catalog image is amd64 only.

It refuses to start if the branch `release-v<version>` or the tag `v<version>` already exists.

### 2. Publish

Reads the version from `env` at the merge commit and checks that it matches the branch name. Creates the GitHub Release `v<version>` on that commit with the CHANGELOG section as notes, which also creates the tag.

For each community-operators repository it syncs your fork's `main` with upstream, stages the bundle directory with `hack/release/prepare-community-bundle.sh` and force-pushes the branch `nfs-provisioner-operator-<version>` to the fork. A repository that already has the version upstream is skipped.

### 3. Prod Catalog

community-operators-prod publishes in two steps. Only after your bundle PR is merged does the upstream pipeline build `quay.io/community-operator-pipeline-prod/nfs-provisioner-operator:<version>`, and the catalog has to reference that image.

The scheduled run checks, in order: an open release issue for the current version, the GitHub Release, the bundle directory in upstream `main`, the pipeline image. If any is missing it stops quietly and tries again at the next run. Once all are there it runs `hack/release/prepare-prod-catalog.sh`, pushes `nfs-provisioner-operator-<version>-catalog` to the fork, posts the link and closes the issue.

To skip the wait, run **Release - Prod Catalog** from the Actions tab.

## Setup

Needed once per repository.

| Item | Value |
|------|-------|
| Secret `QUAY_USERNAME`, `QUAY_PASSWORD` | quay.io account that can push the operator, bundle and catalog repositories |
| Secret `RELEASE_PAT` | Fine-grained personal access token, see below |
| Label `release` | Added to the issue by the form |
| Forks | `<owner>/k8s-community-operators` and `<owner>/community-operators-prod` |

`RELEASE_PAT` settings:

- Repository access: only `nfs-provisioner-operator`, `k8s-community-operators`, `community-operators-prod`
- Repository permissions: Contents, Pull requests and Workflows set to "Read and write"

The token is used for exactly three things: pushing the release branch and opening the release PR in this repository (a PR opened with the default workflow token does not run CI), syncing the forks, and pushing branches to the forks. When it expires the workflows fail with an authentication error; create a new one and overwrite the secret.

GitHub disables scheduled workflows in a public repository after 60 days without activity. If stage 3 never runs, re-enable **Release - Prod Catalog** in the Actions tab.

## When Something Fails

The failed stage comments on the issue with a link to the run.

| Stage | Retry |
|-------|-------|
| 1. Prepare | Fix the cause, then close and reopen the issue. If the branch `release-v<version>` was already pushed, delete it first. |
| 2. Publish | Run **Release - Publish** from the Actions tab. It publishes the version that is in `env` on `main` and skips what already exists. |
| 3. Prod Catalog | Run **Release - Prod Catalog** from the Actions tab. |

Image tags pushed by a failed stage 1 are overwritten by the retry.

You can also finish by hand at any point: `/operator-release <version> --finalize` or the scripts listed in [release.md](release.md) do the same steps locally.

## Safety Notes

- The issue title and body are untrusted input. The workflow passes them through environment variables to `hack/release/parse-issue.sh`, which accepts only a strict `X.Y.Z` version and a `Yes`/`No` flag. The release notes are copied into CHANGELOG.md as text.
- Actions are pinned to commit SHAs. `operator-sdk` and `opm` are downloaded at pinned versions and checksum-verified (`hack/release/ci-install-tools.sh`).
- Steps that run code from other repositories (the community-operators catalog tooling) run without any secret in their environment.
- `main` only accepts signed commits. The release commit is created through the GitHub API (`hack/release/ci-push-commit.sh`), so GitHub signs it and it shows as verified. Commits pushed to the community-operators forks are signed off (`-s`) but not signed.
- No workflow opens a pull request outside this repository.
