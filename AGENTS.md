# Agent Guide

Notes for coding agents working in this repository. Human-facing docs are in `docs/`.

## Releasing

There are two ways to release, and they share the scripts in `hack/release/`.

| Flow | Start | Doc |
|------|-------|-----|
| Release by issue (CI) | Open a "Release" issue | [docs/release-by-issue.md](docs/release-by-issue.md) |
| Local, agent-driven | `/operator-release <version>` | [docs/release.md](docs/release.md) |

Prefer the issue flow unless the user asks for a local release.

### Release by issue, step by step

A release is six steps in a fixed order. Three are done by workflows, three need a person or an agent acting for them. Two of the steps are waits: do not run the next command before the condition in "Done when" holds.

| # | Who | Action | Done when |
|---|-----|--------|-----------|
| 1 | you | Open the Release issue | `Release - Prepare` comments the release PR link on the issue |
| 2 | you | Merge the release PR after all of its checks passed | `Release - Publish` comments "v<version> is published" with two links |
| 3 | you | `./hack/release/open-community-prs.sh bundle` | Two upstream PRs are open |
| 4 | upstream | Wait: the community-operators-prod bundle PR is merged | That PR shows as merged |
| 5 | workflow | Wait: `Release - Prod Catalog` pushes the catalog branch | It comments the catalog link and closes the issue |
| 6 | you | `./hack/release/open-community-prs.sh catalog` | The catalog PR is open; the release is complete |

`bundle` and `catalog` are never run together. `bundle` is for right after step 2, `catalog` only after step 5. Running `catalog` early does no harm: it fails because the branch is not there yet.

#### Step 1: open the issue

The issue has to look like the Release form output, carry the label `release` and be opened by the repository owner. Anything else is ignored.

```bash
cat > /tmp/release-issue.md <<'EOT'
### Version

0.0.11

### Dry run

No

### Release notes

### Added

- ...
EOT
gh issue create --title "Release v0.0.11" --label release --body-file /tmp/release-issue.md
```

- The version must be higher than `VERSION` in the `env` file.
- `Dry run` set to `Yes` runs step 1 only, pushes the images as `:dryrun` and creates no branch, PR, tag or release. Use it to check the pipeline; close the issue afterwards.
- Leave the notes empty to generate them from the commit subjects since the previous release. Write them by hand for anything user-facing.
- Keep the issue title ending in `v<version>` and keep the issue open until step 5 closes it. Steps 2 and 5 find the release through it.

Wait for the run: `gh run list --workflow release-prepare.yaml --limit 1`. It takes about ten minutes.

#### Step 2: merge the release PR

The PR is `release: v<version>` from the branch `release-v<version>`. Before merging, check that it is consistent:

```bash
gh pr checks <pr>     # exit code 0: all passed, 8: still running, 1: failed
```

E2E runs on this PR because it changes `config/`. Merge with `gh pr merge <pr> --merge` only when every check has finished and passed. Merging is what publishes the release: the tag `v<version>`, the GitHub Release and the branches in the forks follow automatically.

Wait for the run: `gh run list --workflow release-publish.yaml --limit 1`.

#### Step 3: open the upstream bundle PRs

```bash
./hack/release/open-community-prs.sh bundle
```

This opens one PR in `k8s-operatorhub/community-operators` and one in `redhat-openshift-ecosystem/community-operators-prod`. It reads the version from `env`, so run it from an up-to-date checkout of `main`. It asks before opening each PR and skips a repository that already has one. The links in the issue comment do the same thing in the browser.

#### Steps 4 and 5: wait

Both upstream repositories run their own CI and merge on their own when it passes. Check with:

```bash
gh pr list --repo redhat-openshift-ecosystem/community-operators-prod --author @me --state all --limit 3
```

After the prod bundle PR is merged, the upstream pipeline builds `quay.io/community-operator-pipeline-prod/nfs-provisioner-operator:<version>`. `Release - Prod Catalog` runs every 6 hours and does nothing until that image exists. To skip the wait, run it by hand once the PR is merged: `gh workflow run release-catalog.yaml`.

#### Step 6: open the catalog PR

```bash
./hack/release/open-community-prs.sh catalog
```

When that PR is merged upstream, the new version is in the OpenShift catalogs.

#### If a stage fails

The failed stage comments on the issue with a link to its run. Read the log with `gh run view <id> --log-failed`, fix the cause in a normal PR, then retry:

| Failed | Retry |
|--------|-------|
| `Release - Prepare` | Delete the branch `release-v<version>` if it was pushed, then close and reopen the issue |
| `Release - Publish` | `gh workflow run release-publish.yaml` (publishes the version in `env` on `main`, skips what exists) |
| `Release - Prod Catalog` | `gh workflow run release-catalog.yaml` |

### Scripts

| Script | Make target | Purpose |
|--------|-------------|---------|
| `validate-release.sh` | `make validate-release` | Check local prerequisites |
| `bump-version.sh` | `make bump-version NEW_VERSION= PRIOR_VERSION=` | Version in env, CSV `replaces`, bundle |
| `update-changelog.sh` | `make release-changelog [NOTES_FILE=]` | CHANGELOG section |
| `build-images.sh` | `make release-images PRIOR_VERSION=` | Operator, digest pin, bundle, catalog images, in order |
| `update-digest.sh` | `make release-digest` | Pin the pushed operator digest, regenerate the bundle |
| `update-catalog.sh` | `make release-catalog PRIOR_VERSION=` | Render the pushed bundle into `catalog/` |
| `prepare-community-bundle.sh` | | Stage the bundle on a branch of a community-operators fork |
| `prepare-prod-catalog.sh` | | Stage the prod catalog update on a branch of the fork |
| `open-community-prs.sh` | | Open the upstream PRs from the fork branches |
| `ci-push-commit.sh`, `ci-install-tools.sh`, `parse-issue.sh` | | Used by the workflows only |

### Rules

- Opening a PR in `k8s-operatorhub/community-operators` or `redhat-openshift-ecosystem/community-operators-prod` is public and outward-facing. Run `open-community-prs.sh` only when the user asked for it, and do not pass `--yes` on your own.
- `main` only accepts signed commits. Do not bypass that with admin merges. Local commits use `git commit -s -S`; the release workflow creates its commit through the GitHub API so GitHub signs it.
- Never move or delete a pushed release tag or a published GitHub Release without asking.
- The order of the image steps is fixed: operator image, digest pin, bundle image, catalog render, catalog image. Use `make release-images` instead of running the builds by hand.
- Do not render the catalog from the local `./bundle` directory; it produces an entry without an image reference.
- Merge a PR only after all of its checks have finished and passed. `gh pr checks <n>` exits with 8 while any check is pending.

## CI

- `publish.yaml` (push `:latest`) and `e2e.yaml` run only when the image inputs change (`Dockerfile`, `go.mod`, `go.sum`, `cmd/`, `api/`, `controllers/`, `pkg/`; e2e also `config/`, `test/`). Docs and script changes do not build images.
- `precommit.yaml` (lint, unit tests) and `integration.yaml` run on every PR.
