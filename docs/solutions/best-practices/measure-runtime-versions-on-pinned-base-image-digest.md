---
title: "Measure runtime versions on the pinned base image digest"
date: 2026-12-13
category: docs/solutions/best-practices
module: docker-base-image
problem_type: best_practice
component: tooling
severity: medium
applies_when:
  - "Bumping or pinning a container base image by digest"
  - "Inheriting runtime-version claims from a sibling image or a PR report"
  - "Adding npm --allow-scripts flags before postinstall blocking is confirmed on the target base"
tags:
  - docker
  - base-image
  - npm
  - nodejs
  - digest-pinning
  - allow-scripts
  - version-verification
---

# Measure runtime versions on the pinned base image digest

## Context

hermes-sandbox bumped its base image from `nikolaik/python-nodejs:python3.13-nodejs22` to `python3.14-nodejs26` (tag + digest dual form, `sha256:5674f96c…`) to realign with hermes-agent v1.0.2. The plan carried a load-bearing premise: "Node 26 bundles npm 12, which blocks package postinstall scripts by default" — inherited from hermes-agent's own runtime report (node 26.12.1 reporting npm 12.2.2). That premise matters because npm 12 would make `npm install -g @anthropic-ai/claude-code` exit 0 while skipping Claude Code's postinstall, leaving the `claude` binary broken behind a green build.

Local runtime smoke of the actually-built image contradicted the premise in a productive way: the pinned nikolaik base reports **Node v26.15.0 with npm 11.21.3** — the same Node major as hermes-agent's environment, but not the same npm. Nothing was broken by this (npm 11 runs postinstall scripts by default and accepted the scoped `--allow-scripts` flag without warning), but the version claim in the plan, and the reasoning attached to it, belonged to a different base image build. The same smoke captured the rest of the evidence the docs needed: Python 3.14.11, Debian 13 (trixie), base user `pn` absent from this base (the `id pn`/`userdel` guard no-ops cleanly), and `/home/hermes` correctly `10000:10000` mode 700. Grounded in commit 3a464b5 on `feat/base-bump-py314-node26`.

## Guidance

1. **Measure transitive toolchain versions on the pinned digest; never inherit them from a sibling image.** Bundled tools (npm with Node, pip with Python) are properties of the specific base image build, not of the language major. Before a plan or doc asserts "Node X bundles npm Y", run it against the exact pinned image:

   ```bash
   docker run --rm nikolaik/python-nodejs:python3.14-nodejs26@sha256:5674f96c29b35b6dba2229f6255375c285692cc6874bf276feda0fea417aa2ad npm -v
   # → 11.21.3 (not the npm 12.2.2 reported by hermes-agent's node 26.12.1)
   ```

   Tag + digest dual pinning makes this measurement stable: re-running it later hits the identical image layers.

2. **Scoped `--allow-scripts=<pkg>` is forward-compatible — adopt it preemptively when mirroring a proven pattern from a sibling image.** The flag is harmless where postinstall is not blocked (npm 11.21.3 accepted it with no warning) and required where it is (npm 12). Scoped to the one package that needs it, it documents intent at the install site and removes the dependency on which npm major the next base refresh ships. From this repo's Dockerfile (commit 3a464b5):

   ```dockerfile
   # npm 12 blocks package postinstall scripts by default (npm 11 accepts the
   # flag harmlessly); the scoped allow keeps Claude Code's postinstall — which
   # installs the claude binary — runnable (mirrors the hermes-agent wrapper).
   RUN npm install -g --allow-scripts=@anthropic-ai/claude-code @anthropic-ai/claude-code
   ```

   Keep the scope tight (the single package), not a blanket allow — that is the shape proven in the hermes-agent wrapper image.

3. **Gate the release on a runtime smoke, not on build-green.** The pattern is `docker build` the image, then exercise the delivered binaries as the image's real user:

   ```bash
   docker build -t hermes-sandbox:smoke .
   docker run -d --name smoke hermes-sandbox:smoke
   docker exec -u hermes smoke claude --version   # claude 2.1.346 — proves postinstall ran
   docker exec -u hermes smoke node -v            # v26.15.0
   docker exec -u hermes smoke python3 -V         # Python 3.14.11
   docker exec -u hermes smoke npm -v             # 11.21.3
   docker exec -u hermes smoke cat /etc/os-release  # Debian 13 (trixie)
   docker exec -u hermes smoke sh -c 'id pn || echo absent'  # guard no-op expected
   ```

   This single gate catches both failure classes: the silent-postinstall class (`claude --version` fails with spawn/permission errors if the binary never installed) and version-claim drift (measured versions go straight into README and decision docs as evidence).

4. **Open question — do not treat as a finding:** whether npm 12's postinstall blocking actually manifests on a nikolaik base is **unverified**. The pinned base this release ships carries npm 11, so the block was never observed here. The plan deliberately defers that confirmation to the post-release smoke. Guidance 2 is adopted on forward-compatibility grounds, not because the failure was reproduced on this base.

## Why This Matters

The trap this guidance defuses is silence. An npm layer that skips postinstall exits 0, prints at most a warning, and produces an image where `claude` is broken — CI green, Docker Hub push signed, and the failure surfaces only when a user opens a session in the deployed sandbox. The same silence applies to version premises: "Node 26 bundles npm 12" looked authoritative because it came from a merged sibling project's runtime report at the same Node major, yet the base this repo pins ships npm 11 on Node 26.15. Nothing fails when a plan premise like that is wrong — the wrong reasoning simply gets designed around. Measuring the pinned digest and running the exec-based smoke convert both failure modes into hard, local, pre-release failures, and the smoke output doubles as the evidence block that makes the README and decision-doc claims traceable to measurement instead of inheritance.

## When to Apply

- Any base image bump or re-pin — including "minor" refreshes, whenever the digest changes.
- Any plan premise that quotes bundled tool versions (npm, pip, openssl, sshd) sourced from another image's report rather than from the pinned image itself.
- Mirroring a tool-install flag or pattern from a sibling image built on a different base: adopt the flag preemptively only when it is forward-compatible (harmless where the condition does not hold), and note that condition in the Dockerfile comment.
- Any image whose delivered binary depends on a package lifecycle script (`postinstall`), where the install layer can pass while the artifact never materializes.

## Examples

Before — the shape that breaks silently under npm 12 and carries no intent under npm 11:

```dockerfile
RUN npm install -g @anthropic-ai/claude-code
```

After (actual, commit 3a464b5) — scoped allow, forward-compatible across npm majors, intent documented at the site:

```dockerfile
# npm 12 blocks package postinstall scripts by default (npm 11 accepts the
# flag harmlessly); the scoped allow keeps Claude Code's postinstall — which
# installs the claude binary — runnable (mirrors the hermes-agent wrapper).
RUN npm install -g --allow-scripts=@anthropic-ai/claude-code @anthropic-ai/claude-code
```

Measurement and smoke evidence captured for this release (amd64, docker 29.x, built image from the pinned digest): `claude 2.1.346`, `node v26.15.0`, `Python 3.14.11`, `npm 11.21.3`, `Debian 13 (trixie)`, `pn` absent, `/home/hermes` `10000:10000` mode 700. `claude --version` was verified as user `hermes`, including over an SSH session against the image's package-default sshd. Arm64 remains build-verified only — no runtime harness exists for it in this pipeline, so claims in docs must stay scoped to amd64.

## Related

- `docs/solutions/tooling-decisions/hermes-sandbox-base-image-version.md` — the version-alignment policy this learning complements: tag majors do not imply transitive toolchain parity between images
- `docs/solutions/tooling-decisions/sshd-container-configuration-lessons.md` — §11 digest pinning (the discipline that makes on-digest measurement reproducible); §13 the `id`-based user guard verified no-op this release
- `docs/plans/2026-12-13-001-feat-base-bump-py314-node26-plan.md` — the implementation record (KTD2 scoped flag, KTD4 smoke gate, deferred npm-12 confirmation)
- `docs/solutions/tooling-decisions/shared-workflows-docker-ci.md` — why the runtime smoke exists: CI PR builds are build-only validation
