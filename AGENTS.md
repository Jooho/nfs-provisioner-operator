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

1. Open the issue with the Release form fields (`### Version`, `### Dry run`, `### Release notes`) and the label `release`. It only starts when the repository owner opens it.
2. `Release - Prepare` pushes the images and opens the PR `release: v<version>`. Wait for its checks, then merge it.
3. `Release - Publish` creates the tag and GitHub Release and pushes the branch `nfs-provisioner-operator-<version>` to both community-operators forks.
4. Open the two upstream bundle PRs:
   ```bash
   ./hack/release/open-community-prs.sh bundle
   ```
5. After the community-operators-prod bundle PR is merged upstream, `Release - Prod Catalog` (every 6 hours, or run it from the Actions tab) pushes the branch `nfs-provisioner-operator-<version>-catalog` and closes the release issue. Then open the catalog PR:
   ```bash
   ./hack/release/open-community-prs.sh catalog
   ```
   Both take the version from the `env` file; pass it explicitly to work on another one.

Every stage reports on the release issue. A failed stage links its run there; the retry for each stage is in docs/release-by-issue.md.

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
