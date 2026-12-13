---
title: "Match base image runtime versions to the platform's official image"
date: 2026-06-21
category: docs/solutions/tooling-decisions
module: docker-image
problem_type: tooling_decision
component: tooling
severity: medium
applies_when:
  - "Building a Docker image to serve as an SSH backend for Hermes Agent"
  - "Choosing a base image with specific Python and Node.js version requirements"
  - "Aligning container toolchain versions with an upstream project"
tags:
  - docker
  - base-image
  - python-version
  - nodejs-version
  - hermes-agent
  - ssh-backend
  - version-alignment
  - nikolaik
---

# Match base image runtime versions to the platform's official image

## Context

Recorded 2026-06-21: building a custom Docker image (`hermes-sandbox`) to serve as an SSH backend for Hermes Agent. The initial plan used `nikolaik/python-nodejs:python3.11-nodejs20` as the base image, which appeared to be a convenient multi-language image. However, research revealed that the official Hermes Docker image had already moved to Python 3.13 and Node.js 22 (based on `debian:13.4`), while Node.js 20 reached end-of-life in April 2026. The SSH backend itself imposes no version requirements — it only needs a bash shell — but the runtime environment should still align with what Hermes actually ships.

Current state (2026-12-13): the same rule was applied again when the platform moved. Hermes Agent v1.0.2 runs Python 3.14 and Node.js 26 (npm 12) on Debian 13 (trixie), so the sandbox base is now `nikolaik/python-nodejs:python3.14-nodejs26`, pinned tag + digest. The rule itself is unchanged — match the platform's official runtime versions.

## Guidance

When building a custom Docker image that integrates with an existing platform, **match the runtime versions of that platform rather than choosing versions independently**. In this case, use `python3.14-nodejs26` — pinned tag + digest — as the base image, matching hermes-agent v1.0.2. (The first application of this decision chose `python3.13-nodejs22`, then-current in June 2026; the platform has since moved on — see the dated history in Examples.)

Additionally, avoid multi-version side-by-side installs unless there is a concrete, documented need. The added image size, complexity, and maintenance burden are rarely justified for an SSH backend that only needs a single runtime per language.

## Why This Matters

1. **Version drift** — If the sandbox image ships different Python/Node versions than the Hermes agent itself, behavior differences can emerge silently. Code that works in one environment may break in the other due to language-level changes between minor/patch versions.

2. **EOL risk** — Running an end-of-life runtime in a backend image means no security patches, no bug fixes, and potential incompatibilities as dependencies drop support. (The original trigger for this decision was Node.js 20 reaching end-of-life in April 2026, in the historical 3.11→3.13 move below. Python 3.14 and Node.js 26 are the currently supported runtimes.)

3. **Simplicity** — Installing multiple versions of the same runtime side-by-side adds image bloat and decision overhead for future maintainers. A single aligned version is easier to reason about and debug.

4. **Single source of truth** — The official Hermes Docker image defines what the platform actually runs. The sandbox should mirror that, not invent its own version matrix.

## When to Apply

- Building any auxiliary or integration image that executes code on behalf of a primary platform
- The primary platform has an official Docker image with pinned runtime versions
- A runtime (Python, Node.js, Java, etc.) is approaching or past end-of-life
- There is no explicit requirement to support multiple runtime versions

## Examples

**Historical — the original decision (2026-06-21):**

Before (diverged versions):

```dockerfile
FROM nikolaik/python-nodejs:python3.11-nodejs20
```

- Python 3.11 vs platform's 3.13
- Node.js 20 (EOL April 2026) vs platform's 22
- Potential for subtle runtime differences and security exposure

After (aligned, as of the original decision):

```dockerfile
FROM nikolaik/python-nodejs:python3.13-nodejs22
```

- Matched the official Hermes Docker image of the time
- Superseded on 2026-12-13 — see the current alignment below

**Current — re-applied as the platform moved (2026-12-13):**

Before (drifted again as the platform moved; superseded):

```dockerfile
FROM nikolaik/python-nodejs:python3.13-nodejs22@sha256:fae60eff1ab41e4bae4ef271f49cd2459edb13b1e61495b6d211ed2ca1e0d3f9
```

- Python 3.13 / Node.js 22 vs hermes-agent v1.0.2's Python 3.14 / Node 26
- Silent drift risk: code that works in one environment may break in the other

After (aligned versions, digest-pinned):

```dockerfile
FROM nikolaik/python-nodejs:python3.14-nodejs26@sha256:5674f96c29b35b6dba2229f6255375c285692cc6874bf276feda0fea417aa2ad
```

- Matches hermes-agent v1.0.2: Python 3.14, Node.js 26, Debian 13 (trixie)
- Tag + digest dual form, so the weekly scheduled rebuild cannot silently pick up upstream base changes
- No unnecessary version divergence to debug

## Prevention

Before finalizing a base image tag:

1. Check the platform's official Docker image for its current Python and Node.js versions
2. Verify the chosen tag's runtimes match (or are compatible with) the official versions
3. Check EOL dates for all runtimes — avoid images with end-of-life components
4. Document the version alignment rationale in the plan or README so future maintainers understand the constraint
5. Pin the chosen tag with its digest (tag + digest dual form) so scheduled rebuilds cannot silently move the base — refreshing the digest is a deliberate change

## Related

- `docs/plans/2026-06-21-001-feat-hermes-sandbox-docker-image-plan.md` — implementation plan that uses this base image decision
- `docs/brainstorms/2026-06-21-docker-image-build-requirements.md` — requirements document specifying R1 (base image)
- `STRATEGY.md` — product strategy with Image Build & Validation track
