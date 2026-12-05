# Agent Guide

Everything a coding agent (Claude Code, Codex or any other) needs to work in this repository without asking the maintainer how things are done. It is written to be read on its own: do not assume access to any tool-specific skill or memory. Human-facing docs are in `docs/` and are linked where they add detail.

Keep this file current. When you change how something works (a workflow, a script, a rule), update the matching section in the same PR.

## What this repository is

A Kubernetes operator (kubebuilder v4 layout, operator-sdk) that deploys an NFS server and provisioner from a single custom resource, `NFSProvisioner` (`cache.jhouse.com/v1alpha1`). It runs on vanilla Kubernetes and on OpenShift (where it also manages a SecurityContextConstraints object).

It is distributed three ways, all produced by the release process:

| Artifact | Where |
|----------|-------|
| Operator image | `quay.io/jooholee/nfs-provisioner-operator` |
| OLM bundle image | `quay.io/jooholee/nfs-provisioner-operator-bundle` |
| FBC catalog image | `quay.io/jooholee/nfs-provisioner-operator-catalog` |
| OperatorHub.io | PR to `k8s-operatorhub/community-operators` |
| OpenShift OperatorHub | PRs to `redhat-openshift-ecosystem/community-operators-prod` |

## Layout

| Path | Contents |
|------|----------|
| `api/v1alpha1/` | CRD Go types. `zz_generated.deepcopy.go` is generated |
| `cmd/main.go` | Manager entry point |
| `controllers/` | The NFSProvisioner controller; thin, delegates to `pkg/reconciler` |
| `pkg/validation`, `pkg/defaults` | CR validation and defaulting |
| `pkg/builder` | Stateless builders for Deployment, Service, PVC, RBAC, StorageClass |
| `pkg/resources` | One manager per resource kind, built on the builders |
| `pkg/reconciler` | Reconcile orchestration, status and conditions, error classification |
| `config/` | Kustomize manifests: CRD, RBAC, manager, CSV base, samples |
| `bundle/`, `bundle.Dockerfile` | Generated OLM bundle. Regenerated at release time only |
| `catalog/`, `catalog.Dockerfile` | FBC catalog: one `v<version>.yaml` per release plus `channel.yaml` |
| `env`, `env.sh` | Version and pinned image digests. `env.sh` is a copy of `env`; the Makefile includes `env` |
| `hack/release/` | Release scripts (see Releasing) |
| `hack/scripts/`, `hack/templates/` | Older deploy and test helpers |
| `test/integration/` | envtest tests |
| `test/e2e/` | Tests against a real cluster (Kind or OpenShift) |
| `.github/workflows/` | CI and the release workflows |
| `docs/` | Human docs. Start with `docs/architecture.md` for the code design |
| `specs/`, `.specify/` | Feature specs from the spec-kit workflow |
| `.claude/skills/` | Claude Code skills. Other agents: use the scripts and this file instead |

## Build and test

Go version comes from `go.mod` (1.26); the Dockerfile and every workflow follow it. Go only patches its two newest releases, so move to the next one when the current falls out of support. If the `go` on PATH does not match its own toolchain files, builds fail with `compile: version "go1.x.y" does not match go tool version`. Put the right toolchain first on PATH; for the release scripts set `RELEASE_GO_BIN` to its directory.

Run what CI runs before opening a PR:

```bash
go vet ./...
golangci-lint run --config=.golangci.yml          # CI uses golangci-lint v2.15.0
go test ./pkg/... -timeout 2m -count=1 -coverprofile=cover.out   # CI fails below 75% total coverage

# Integration (envtest)
go install sigs.k8s.io/controller-runtime/tools/setup-envtest@latest
export KUBEBUILDER_ASSETS="$(setup-envtest use 1.30.0 -p path)"
go test ./test/integration/ -v -timeout 5m -count=1

# E2E, needs a cluster with the operator deployed (see .github/workflows/e2e.yaml for the exact setup)
make test-e2e        # Kind
make test-e2e-ocp    # OpenShift
```

`make precommit` runs vet, lint with `--fix`, and the unit tests in one go.

Tests use Ginkgo v2 and Gomega. Write specs as interruptible nodes that take a `SpecContext`, with a `SpecTimeout` for anything slow:

```go
It("reconciles the deployment", func(ctx SpecContext) {
    // use ctx for every client call
}, SpecTimeout(30*time.Second))
```

### Generated files

- After changing `api/v1alpha1/*_types.go`, run `make manifests generate` and commit the results (`config/crd/bases/`, `config/rbac/`, `zz_generated.deepcopy.go`).
- Do not edit `bundle/`, `bundle.Dockerfile` or `catalog/` by hand and do not regenerate them in a feature PR. The release regenerates them. Between releases `bundle/` lags behind `config/`; that is expected.
- Do not edit `env.sh`; change `env` and copy it.

## Commits and pull requests

- `main` has a ruleset that requires signed commits. Commit with `git commit -s -S` (sign-off and GPG signature). If the GPG passphrase prompt times out the commit fails; retry, do not drop `-S`. Never merge with admin privileges to get around a rule.
- Text that goes into the repository is English and ASCII only: no em dashes, smart quotes or other Unicode in code, comments, commit messages, PR titles or bodies.
- Do not add AI attribution or `Co-Authored-By` lines to commits or PRs.
- Write commit messages and PR bodies the way an engineer would: short, direct, what changed and why, what was and was not tested. No headings, no marketing words.
- Never commit to `main` directly. Branch, open a PR, merge with a merge commit (`gh pr merge <n> --merge`).
- Do not name a working branch `release-v...`. That prefix is reserved: merging a PR from such a branch publishes a release.
- Split work along its seams. Types and scripts first, the code or workflow that uses them in the next PR. Every PR has to build and pass tests on its own.
- Merge only after every check has finished and passed. `gh pr checks <n>` exits 0 when all passed, 8 while any is pending, 1 on failure. Right after a push the check list can be empty or belong to the previous commit; wait until the checks for the new head commit are listed.
- The maintainer prefers to be addressed in Korean. Everything committed stays in English.

## CI

| Workflow | Runs on | What |
|----------|---------|------|
| `precommit.yaml` | every PR, push to main | `go vet`, golangci-lint, unit tests with the 75% coverage gate |
| `integration.yaml` | every PR, push to main | envtest integration tests |
| `e2e.yaml` | PR and push to main, only when image inputs, `config/` or `test/` change | Builds the image, pushes `:pr-<n>` for PRs, runs E2E on Kind |
| `publish.yaml` | push to main, only when image inputs change | Builds and pushes `:latest` |
| `release-prepare.yaml` | Release issue opened or reopened by the owner | Release stage 1 |
| `release-publish.yaml` | PR from `release-v*` merged, or manual | Release stage 2 |
| `release-catalog.yaml` | every 6 hours, or manual | Release stage 3 |

"Image inputs" are exactly what the Dockerfile copies: `Dockerfile`, `go.mod`, `go.sum`, `cmd/`, `api/`, `controllers/`, `pkg/`. A PR that only touches docs, scripts or workflows other than `e2e.yaml`/`publish.yaml` builds no image; that is intended, not a broken trigger.

Rules for editing workflows:

- Pin third-party actions to a commit SHA with the version in a comment.
- Never interpolate `${{ github.event.* }}` text (issue or PR title, body, branch name) into a `run:` script. Pass it through `env:` and validate it.
- Give each job the smallest `permissions:` it needs and pass a secret only to the step that uses it. Steps that run code from other repositories get no secrets.
- Set `defaults.run.shell: bash` so steps run with `-eo pipefail`.

## Releasing

There are two ways to release, and they share the scripts in `hack/release/`.

| Flow | Start | Doc |
|------|-------|-----|
| Release by issue (CI) | Open a "Release" issue | [docs/release-by-issue.md](docs/release-by-issue.md) |
| Local | Run the scripts by hand, or `/operator-release <version>` in Claude Code | [docs/release.md](docs/release.md) |

Use the issue flow unless the maintainer asks for a local release. It was run end to end for v0.0.10 on 2026-12-05, all three stages.

Releasing is the maintainer's decision. Do not open a real Release issue, merge a release PR or open upstream PRs unless asked to. A dry-run issue is safe to open when asked to check the pipeline.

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

### How it fits together, and why

Things that are not obvious from the scripts and that were learned by running into them:

- **Image order is fixed.** The bundle CSV references the operator image by digest, and the catalog references the bundle image. So: push the operator image, pin its digest (`update-digest.sh`), build the bundle image, render the catalog from the pushed bundle (`update-catalog.sh`), build the catalog image. `build-images.sh` does all five. A bundle built before the digest is pinned deploys the previous release.
- **The operator and bundle images are multi-arch**: linux/amd64, arm64, ppc64le and s390x, the same platforms as the NFS server image. The list is `RELEASE_PLATFORMS` in `hack/release/common.sh` and has to match the `operatorframework.io/arch.*` labels in the CSV base, which is what OperatorHub uses to decide where the operator can be installed. The Dockerfile cross-compiles in a `--platform=$BUILDPLATFORM` stage, so no emulation is involved; do not add a `RUN` to its final stage. `build_push_multiarch` fails if a pushed tag lacks one of the platforms.
- **Never render the catalog from `./bundle`.** `opm render ./bundle` writes `image: ""`, and OLM cannot install from that entry. Render the pushed image.
- **The release commit is created through the GitHub API** (`ci-push-commit.sh`). `main` requires signed commits and a commit pushed with git from a runner is unsigned. API-created commits are signed by GitHub. The API keeps the mode of existing files (`env` and `env.sh` are 0755) but cannot add an executable file or change a mode.
- **The release PR is opened with `RELEASE_PAT`, not the workflow token.** A PR opened with the default workflow token does not trigger CI.
- **`RELEASE_PAT` is a fine-grained token limited to three repositories**: this one, `Jooho/k8s-community-operators` and `Jooho/community-operators-prod` (Contents, Pull requests and Workflows: read and write). It cannot open PRs in the upstream organizations, and that is on purpose: the maintainer's account has write access to hundreds of other repositories and a classic token would expose all of them. This is why the upstream PRs are opened with `open-community-prs.sh` (the maintainer's own `gh` login) or by clicking the links on the issue. Do not "fix" this by asking for a broader token.
- **The forks are named differently from upstream.** `Jooho/k8s-community-operators` is the fork of `k8s-operatorhub/community-operators`. Cross-repo compare links therefore use the `owner:repo:branch` form.
- **Fork branches are cut from the fork's `main` after syncing it with upstream**, so they can be pushed from a shallow clone.
- **community-operators-prod takes two PRs.** The bundle PR first; when it merges, the upstream pipeline builds `quay.io/community-operator-pipeline-prod/nfs-provisioner-operator:<version>`; the catalog PR then adds that image, by digest, to `catalog-templates/basic-template.yaml` and re-renders `catalogs/<ocp version>/`. The catalog versions come from the operator's `ci.yaml` upstream.
- **Upstream PR titles are checked by their pipelines.** Bundle: `operator nfs-provisioner-operator (<version>)` (singular "operator"). Catalog: `Catalog update [nfs-provisioner-operator] [v4.19,v4.20,...]`. The scripts produce these; do not reword them.
- **Both upstream repositories merge on their own** once their CI passes, because the PR author is listed as reviewer in the operator's `ci.yaml`. For v0.0.10 each took under 30 minutes.
- **Commits pushed to the forks are signed off but not GPG-signed.** The upstream DCO checks accept them.
- **Tags are `v<version>`.** Older tags `0.0.5` and `0.0.8` have no prefix. The tag is created by `gh release create --target <merge commit>`.
- **A new file created with `mktemp` and `cp` is mode 0600.** The catalog image runs opm as non-root and cannot read it. `update-catalog.sh` writes through a redirect for that reason.
- **Quay tags other than versions**: `:latest` (publish workflow), `:pr-<n>` (E2E workflow), `:dryrun` (release dry runs).

### Secrets and settings

| Item | Used for |
|------|----------|
| Secrets `QUAY_USERNAME`, `QUAY_PASSWORD` | Pushing all three images |
| Secret `RELEASE_PAT` | Release branch and PR in this repo, syncing and pushing to the two forks. Expires; on an authentication error in a release workflow, ask the maintainer to recreate it with the same settings |
| Label `release` | Marks the issue that starts a release |
| Ruleset on `main` | Signed commits, no force push, no deletion |

Secrets cannot be read back. To check a token works, run the workflow that uses it.

### Troubleshooting

| Symptom | Cause and fix |
|---------|---------------|
| Release PR cannot be merged: "base branch policy prohibits the merge" | A commit on the branch is not signed. The workflow creates signed commits; if you pushed to the branch with git from somewhere without a key, recreate it. Do not use `--admin` |
| `ci-push-commit.sh`: "adds a non-0644 file or changes a file mode" | The release commit contains a new executable file or a mode change. Land that change in a normal PR first |
| `update-catalog.sh`: "pushed bundle does not reference ..." | The bundle image was built before the digest was pinned. Re-run `make release-images` |
| Catalog image build: "permission denied" on `v<version>.yaml` | The catalog file is not world-readable; `chmod 644` it |
| `Release - Prepare`: "branch release-v<version> already exists" | Left over from an earlier attempt. Close its PR, delete the branch, close and reopen the issue |
| `Release - Prod Catalog` does nothing | Read the run summary: it names the condition that is not met yet (no open issue, release missing, bundle not merged upstream, pipeline image missing) |
| A release workflow did not start at all | The issue was not opened by the repository owner, lacks the `release` label, or the PR branch is not `release-v<version>` from this repo |
| Scheduled catalog workflow never runs | GitHub disables schedules after 60 days without repository activity; re-enable it in the Actions tab |
| `gh pr merge` fails right after a push | Checks for the new commit are not registered yet; wait and re-check |

### Not done, do not assume

- `open-community-prs.sh catalog` has not opened a real PR yet; its title logic was checked against the v0.0.10 catalog branch only by computing the title.
- The tag `v0.0.9` points at a commit before the 0.0.9 release commit, and `CHANGELOG.md` has no 0.0.9 section. Both are known; do not move the tag without asking.
- `Makefile` targets from the older manual process (`push-new-images`, `podman-build`, `podman-push`, `index-build`, `index-push`, `digests`, `update-digests`, `catalog-build`) are not part of the release anymore and some no longer match the file layout. Do not use them for a release.
- The catalog image (`quay.io/jooholee/nfs-provisioner-operator-catalog`) is linux/amd64 only, because its Dockerfile runs opm. The OperatorHub catalogs are built upstream and are not affected.
- The arm64, ppc64le and s390x operator images are cross-compiled and checked for the right binary, but have never been run on such a cluster.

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

- Opening a PR in `k8s-operatorhub/community-operators` or `redhat-openshift-ecosystem/community-operators-prod` is public and outward-facing. Run `open-community-prs.sh` only when the maintainer asked for it, and do not pass `--yes` on your own.
- Never move or delete a pushed release tag or a published GitHub Release without asking.
- Never overwrite the image tags of a version that is already released. Re-running stage 1 before the release PR is merged is fine; after that, release a new version instead.
- Use `make release-images` for the images; do not run the builds by hand in a different order.
