---
title: "Use shared reusable workflows for Docker image CI/CD"
date: 2026-06-22
category: docs/solutions/tooling-decisions
module: docker-image
problem_type: tooling_decision
component: tooling
severity: low
applies_when:
  - "Adding CI/CD for a Docker image that publishes to Docker Hub"
  - "A shared reusable workflow exists in the organization that handles Docker build, sign, and publish"
  - "You want multi-arch builds, Cosign signing, and semver tagging without implementing them from scratch"
tags:
  - github-actions
  - docker
  - ci-cd
  - reusable-workflows
  - dockerhub
  - multi-arch
  - cosign
---

# Use shared reusable workflows for Docker image CI/CD

## Context

The Hermes Sandbox Docker image was built and validated locally, but had no CI/CD pipeline to automate building and publishing to Docker Hub. Implementing multi-arch builds (amd64 + arm64), Cosign signing, semver tagging, and Docker Hub README sync from scratch would be significant effort. The `Taegost/shared-workflows` repository already provides a reusable workflow (`docker-build-push.yml`) that handles all of this.

## Guidance

When a shared reusable workflow exists for Docker image CI/CD, use it as a caller rather than reimplementing the pipeline. Create a minimal caller workflow that:

1. Defines triggers (version tags, PRs, schedule, manual dispatch)
2. Calls the reusable workflow with `uses:` pointing to the shared repo at a pinned version tag
3. Passes the required inputs and `secrets: inherit`, scoped by a least-privilege `permissions:` block (`id-token: write` so Cosign keyless signing can get an OIDC token, `contents: read`)

The caller workflow stays small — triggers plus one job calling the reusable workflow (~27 lines in this repo). One trade-off to know: `secrets: inherit` passes every secret configured on the caller repository to the shared workflow, so keep the caller repo's secret set minimal — the three Docker Hub values below are all the pipeline consumes.

## Why This Matters

1. **Avoids duplicated effort** — Multi-arch builds via QEMU/Buildx, Cosign keyless signing via Sigstore, Docker Hub README sync, and semver tag expansion (`v2.0.0` → `2.0.0`, `v2.0.0`, `2.0`, `v2.0`, `2`, `v2`, `latest`, `sha-<short>`) are all handled by the shared workflow.
2. **Consistent CI across repos** — All repos using the same shared workflow get identical build, sign, and publish behavior.
3. **Centralized maintenance** — Updates to the shared workflow (action version bumps, new features) propagate to all callers on the next run.
4. **Multi-arch for free** — The shared workflow builds `linux/amd64` and `linux/arm64` by default. No extra configuration needed; the only cost is longer CI time.

## When to Use

- The organization has a shared reusable workflow for Docker builds
- You want multi-arch builds, Cosign signing, or semver tagging
- You don't need custom build logic that deviates from the shared workflow's behavior
- The shared workflow's inputs cover your needs (image name, event name, secrets)

## Examples

### Caller workflow (`.github/workflows/docker-build-push.yml`)

```yaml
name: Build and Publish
on:
  push:
    tags:
      - 'v*.*.*'
  pull_request:
    branches:
      - main
  schedule:
    - cron: '0 4 * * 1'
  workflow_dispatch:
    inputs:
      enable_from_cache:
        description: 'Read from the Docker layer cache on this manual run (default: false, always pulls fresh base image layers)'
        required: false
        default: false
        type: boolean
jobs:
  build:
    permissions:
      id-token: write
      contents: read
    uses: Taegost/shared-workflows/.github/workflows/docker-build-push.yml@v2.0.0
    with:
      event_name: ${{ github.event_name }}
      enable_from_cache: ${{ inputs.enable_from_cache || false }}
    secrets: inherit
```

### Trigger behavior

| Trigger | Behavior |
|---------|----------|
| Push `v2.0.0` tag | Builds, pushes tags `2.0.0`, `v2.0.0`, `2.0`, `v2.0`, `2`, `v2`, `latest`, `sha-<short>` (both v-prefixed and unprefixed semver forms), signs once per digest with Cosign keyless, syncs README to the Docker Hub description |
| PR to `main` | Build-only validation (no push, no sign, no README sync) |
| Weekly schedule (Monday 04:00 UTC) | Builds with `latest` + `sha-<short>` tags only (no semver tags) |
| Manual dispatch | Builds from the Actions tab; optional `enable_from_cache` boolean input (default `false` — fresh base-image layers) |

### Required repository secrets

These must be configured in the repo's Settings > Secrets and variables > Actions. `secrets: inherit` passes all of the caller repo's secrets to the shared workflow, so keep the caller's secret set to just what the pipeline consumes:

- `DOCKERHUB_USERNAME` — Docker Hub username
- `DOCKERHUB_TOKEN` — Docker Hub access token (Account Settings > Security)
- `DOCKERHUB_IMAGENAME` — Image name (e.g., `hermes-sandbox`)

## Related

- `docs/brainstorms/2026-06-21-docker-image-build-requirements.md` — requirements document
- `docs/plans/2026-06-22-001-feat-github-action-docker-build-plan.md` — implementation plan
- `docs/solutions/tooling-decisions/hermes-sandbox-base-image-version.md` — base image version alignment
