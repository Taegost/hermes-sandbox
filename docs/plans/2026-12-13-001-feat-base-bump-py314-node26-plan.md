---
title: "feat: Bump base image to Python 3.14 / Node 26 (align with hermes-agent v1.0.2)"
type: feat
date: 2026-12-13
status: completed
---

# feat: Bump base image to Python 3.14 / Node 26 (align with hermes-agent v1.0.2)

## Summary

Bump the sandbox base from `nikolaik/python-nodejs:python3.13-nodejs22` to `python3.14-nodejs26` (digest-pinned), add the scoped npm `--allow-scripts` flag so Claude Code's postinstall runs under npm 12, refresh README and the two decision docs to match, verify by local runtime smoke plus the PR build-only CI, and release as `v2.0.0` with an ordered rollout to the homelab deployment.

---

## Problem Frame

hermes-agent upgraded to v1.0.2 (PR Taegost/hermes-agent#4, merged), which runs Python 3.14.9 and Node 26.12.1. The sandbox still ships Python 3.13.18 / Node 22.23.4, violating this repo's own policy — `docs/solutions/tooling-decisions/hermes-sandbox-base-image-version.md`: match the platform's official runtime versions, because the sandbox pre-provides everything the agent executes and version drift breaks code silently between environments.

The bump carries one non-obvious trap: Node 26 bundles npm 12, which blocks package postinstall scripts by default. The current `npm install -g @anthropic-ai/claude-code` would exit 0 with a warning while leaving `claude` broken — a green build proving nothing. The hermes-agent wrapper image hit the same issue and resolved it with `--allow-scripts=@anthropic-ai/claude-code`.

---

## Requirements

**Image and runtime**

- R1. Image builds from `nikolaik/python-nodejs:python3.14-nodejs26@sha256:5674f96c29b35b6dba2229f6255375c285692cc6874bf276feda0fea417aa2ad` (tag + digest dual form per repo convention).
- R2. Claude Code's postinstall scripts execute during build (scoped allow), and `claude --version` succeeds as user `hermes` in the built image.
- R3. Python 3.14.x and Node 26.x resolve on PATH for user `hermes` in the built image.

**Documentation**

- R4. README runtime and OS claims match evidence captured from the built image; its operational instructions (ports, auth) hold for a bare `docker run`, with port-2222/hardening setup deferred to the deployment-managed configuration.
- R5. Both decision docs (`hermes-sandbox-base-image-version.md`, `sshd-container-configuration-lessons.md`) read consistently — narrative and examples updated together, not just the tag strings.

**Release and rollout**

- R6. `v2.0.0` is tagged only after the local runtime smoke passes; the tag build pushes and signs on Docker Hub.
- R7. The homelab deployment manifest moves to the new image only after the tag exists on Docker Hub, and the rollout is verified by pod recreation plus one live Hermes session.

---

## Key Technical Decisions

### KTD1. Digest-pinned tag + digest dual form retained

`FROM nikolaik/python-nodejs:python3.14-nodejs26@sha256:<digest>` keeps the readable tag alongside the immutable digest, per the repo's documented pinning practice. The weekly scheduled rebuild therefore cannot silently pick up upstream base changes — refresh stays a deliberate PR like this one. Digest taken from the Docker Hub registry API and re-verified by the local pull during smoke.

### KTD2. Scoped `--allow-scripts=@anthropic-ai/claude-code`

Mirrors the proven flag in the hermes-agent wrapper Dockerfile. Scoped to the one package rather than a blanket allow, so npm 12's postinstall block is lifted only where needed.

### KTD3. Claude Code stays unpinned

`@anthropic-ai/claude-code` installs latest at build time, per the unpin-paradigm decision from PR #3. Consequence accepted: the weekly `latest` rebuild ships unvalidated Claude versions; the per-release smoke test is the control.

### KTD4. Local amd64 runtime smoke gates the tag; arm64 is build-verified only

Build-green cannot prove the two claims that matter (claude executes, runtimes resolve). Local `docker build` + `docker run` smoke on amd64 (docker 29.x available on this host) gates `v2.0.0`. Arm64 has no runtime harness anywhere in the pipeline — recorded as build-verified only.

---

## Scope Boundaries

- Out: PVC state migration or rebuild tooling — rollout probes for old-runtime artifacts only (see Risks).
- Out: arm64 runtime verification (KTD4).
- Out: pinning Claude Code (KTD3 keeps the existing posture).
- Out: restoring image-level sshd hardening — sshd configuration is deployment-managed by deliberate user decision; the image runs package defaults.
- Out: `entrypoint.sh` stale comment refresh ("key types referenced in sshd_config").

### Deferred to Follow-Up Work

- Capture the npm 12 postinstall-blocking learning (`--allow-scripts` fix) in `docs/solutions/` via ts-compound after the release smoke confirms it.
- `ts-compound-refresh` pass over `docs/solutions/` once this lands, to catch stragglers beyond the two docs updated in R5.

---

## Risks & Dependencies

- R1. **npm 12 silently blocks postinstall → broken `claude` behind a green build.** Mitigation: U4 runtime smoke runs `claude --version` as `hermes`; the flag mirrors the hermes-agent wrapper's working usage (which also passes `--prefix` — flag scope is identical, prefix is not).
- R2. **Release ordering trap.** Bumping the homelab manifest before the tag exists on Docker Hub → `ImagePullBackOff` with the old pod already destroyed (sandbox hard-down). Mitigation: U5 ordering — merge → tag → verify tag on Hub → manifest bump → Argo sync.
- R3. **PVC-carried state meets new runtimes.** `/home/hermes`, `/opt/data`, `/workspace` persist across the `Recreate`: py3.13 venvs become invisible or broken; node_modules native addons built against the node22 ABI fail at require. Mitigation: the rollout probe invokes the persisted venv's own interpreter with one installed-package import and requires one native-addon module from PVC-persisted node_modules; rebuild venvs / `npm rebuild` where stale artifacts surface; rollback = manifest back to `v1`.
- R4. **Weekly schedule re-publishes `latest` unvalidated** (claude unpinned). Mitigation: accepted posture (KTD3); watch the first Monday cycle after merge.
- R5. **`userdel -r pn` guard** degrades safely if the new base drops user `pn`; a colliding GID fails loudly at `groupadd`, caught by CI. One-time `id pn` / `ls /home` eyeball in U4 evidence.

---

## High-Level Technical Design

```mermaid
flowchart TB
    A[U1 Dockerfile bump] --> B[U4 local build + runtime smoke]
    B -->|green| C[PR to main]
    C -->|CI build-only, amd64+arm64| D[Merge]
    D --> E[tag v2.0.0]
    E -->|CI push + Cosign sign| F[verify tag on Docker Hub]
    F --> G[homelab manifest v1 -> v2]
    G --> H[Argo sync, pod recreated]
    H --> I[verify pod + live Hermes session]
    F -.tag missing.-> G
```

The dashed edge is the failure the ordering exists to prevent: manifest bump before the tag resolves on Docker Hub.

---

## Documentation / Operational Notes

- README is synced to the Docker Hub description by the tag build — its claims must hold for a bare `docker run` without the deployment ConfigMap. R4's scoping note says image-level sshd runs package defaults; hardening is deployment-owned.
- Rollback: `v1` is stable (scheduled runs only move `latest`/`sha-` tags). Revert the homelab manifest to `v1`; mutable `2`/`v2`/`latest` stay on the new digest — no un-push. A code-level revert needs a revert commit on main plus a new tag.

---

## Implementation Units

### U1. Dockerfile base bump and npm flag

**Goal:** Image builds on the new base with Claude Code's postinstall allowed.

**Requirements:** R1 (digest-pinned new base), R2 (postinstall allowed), R3 (runtimes resolve).

**Files:** `Dockerfile`

**Approach:** Change line 1 `FROM` to `nikolaik/python-nodejs:python3.14-nodejs26@sha256:5674f96c29b35b6dba2229f6255375c285692cc6874bf276feda0fea417aa2ad`. Change the Claude Code install to `npm install -g --allow-scripts=@anthropic-ai/claude-code @anthropic-ai/claude-code` with a comment noting npm 12 (bundled with Node 26) blocks postinstall scripts by default. Keep the `id pn`/`userdel` guard, the `rm -f /etc/ssh/ssh_host_*` cleanup, and the unpinned claude package (KTD2, KTD3).

**Patterns to follow:** Commit 2da65c0 (PR #3) — body enumerates component version deltas and states the npm-flags situation explicitly.

**Test scenarios:**
- Happy path: `docker build .` succeeds; subsequent `docker run` layers (`groupadd`, `useradd`, npm install) all pass.
- Edge: base no longer ships user `pn` — guard no-ops, build still green.
- Error path: typo'd flag or package name fails the npm layer loudly at build (caught pre-PR).

**Test expectation: none as automated tests — repo has no test framework; runtime verification is U4's smoke.**

**Verification:** Local build succeeds; digest resolves on pull; npm layer shows the scoped flag in the Dockerfile source.

### U2. README refresh

**Goal:** README claims match the shipped image and scope security notes correctly.

**Requirements:** R4 (README matches evidence; security scoping).

**Dependencies:** U4 (evidence: `os-release`, `node -v`, `python3 -V` from the built image).

**Files:** `README.md`

**Approach:** Update line 3 ("Python 3.13 and Node.js 22 runtimes") and the Base Image section (link text, Debian release claim from captured `os-release`, version claims). Extend beyond the version strings: reconcile Quick Start, Connect, Configuration, and the Kubernetes examples with the package-default sshd reality — the bare image listens on port 22; port 2222 and hardening (key-only, `PermitRootLogin no`, `AllowUsers hermes`) are applied by the deployment-managed configuration, and the README says so, deferring setup to the operator's method. U4's smoke aligns to the corrected quick start.

#### U2.D2. README operational claims follow the image

**Decision:** README port/auth instructions describe the bare image's package-default behavior and defer port-2222/hardening setup to deployment-managed config.
**Why:** The tag build syncs README to the public Docker Hub description; instructions asserting 2222/key-only for the bare image ship broken since the image bakes no sshd_config.
**Source:** user, 2026-12-13 approved review agent documentation's proposal

#### U2.D1. Scope README security claims to deployment-managed config

**Decision:** Security notes describe deployment-enforced sshd behavior, explicitly not image-baked config.
**Why:** `sshd_config` removal at 28ca2c5 was deliberate — configuration is managed at deployment; image runs package defaults.
**Source:** user, 2026-12-13 "Deliberate, yes, it's managed via deployment now"

**Test expectation: none — documentation-only unit; accuracy checked against U4 evidence.**

**Verification:** Every version/OS string in README traces to U4-captured evidence; Docker Hub description (synced from README) holds for bare `docker run`.

### U3. Decision docs refresh

**Goal:** The two tooling-decision docs read consistently with the new base.

**Requirements:** R5 (narrative + examples move together).

**Files:** `docs/solutions/tooling-decisions/hermes-sandbox-base-image-version.md`, `docs/solutions/tooling-decisions/sshd-container-configuration-lessons.md`, `docs/solutions/tooling-decisions/shared-workflows-docker-ci.md`, `CONCEPTS.md`

**Approach:** In `hermes-sandbox-base-image-version.md`: update the "current aligned state" narrative (now Python 3.14 / Node 26, matching hermes-agent v1.0.2), refresh before/after examples, keep the original 3.11→3.13 history as history. In `sshd-container-configuration-lessons.md`: rewrite the guidance to teach the current pattern — the image runs sshd with package defaults and the operator owns configuration externally (Kubernetes ConfigMap, Ansible template, or whatever method they choose); replace the `COPY sshd_config`-based examples as current guidance, update the Context's base-tag reference and digest-pinning examples to the new tag+digest. In `shared-workflows-docker-ci.md`: refresh the stale trigger-behavior table (tag pushes emit both v-prefixed and unprefixed forms) and the caller example pin (@v2.0.0). In `CONCEPTS.md`: scope the SSH Backend entry's port-2222/key-auth claims to the deployment-applied configuration. Dated frontmatter (`date:`) stays — these are decision records, not living refs; the body reflects the current application.

#### U3.D2. sshd lessons doc teaches the deployment-managed pattern

**Decision:** Rewrite the sshd lessons doc to show how to supply sshd configuration externally (ConfigMap, Ansible template, or the operator's chosen method) instead of keeping the image-baked `COPY sshd_config` examples as history.
**Why:** The pattern changed; the old pattern should not be taught. The operator owns sshd setup and needs to know it.
**Source:** user, 2026-12-13 "update this document to inform the user how to set up the sshd config, but make sure they know it's on them to do it (via ConfigMap, Ansible template, or whatever method they choose)"

#### U3.D3. Stale docs fold into this PR's doc pass

**Decision:** `shared-workflows-docker-ci.md` (stale CI trigger table, @v1.0.0 caller example) and `CONCEPTS.md` (SSH Backend entry's image-level claims) are refreshed as part of this PR's documentation work.
**Why:** User directive — the stale documentation gets updated now, not deferred to a later pass.
**Source:** user, 2026-12-13 "For the residual concerns, I explicitly said to update the stale documentation"

#### U3.D1. Update decision docs in this PR

**Decision:** Stale version references in the two decision docs are refreshed as part of this change, not deferred.
**Why:** Precedent (PR #3) left docs stale; user chose in-PR update this time.
**Source:** user, 2026-12-13 "Update the decision docs."

**Test expectation: none — documentation-only unit.**

**Verification:** No `python3.13-nodejs22` present-as-current anywhere in the two docs (historical mentions explicitly dated); narrative matches examples.

### U4. Local build and runtime smoke

**Goal:** Prove what build-green cannot: claude executes, runtimes resolve, evidence captured for docs.

**Requirements:** R2 (`claude --version` as `hermes`), R3 (Python 3.14.x / Node 26.x on PATH).

**Dependencies:** U1 (Dockerfile bump).

**Files:** `Dockerfile` (verification target)

**Approach:** On this host (docker 29.4.2): build the image; run it. The image's sshd runs package defaults (port 22, StrictModes yes — no baked config since 28ca2c5), so the runtime gate is `docker exec -u hermes`: `claude --version`, `node -v`, `python3 -V`, `npm -v`, `which node`, `rsync --version`; capture `cat /etc/os-release` (README Debian claim), `id pn || echo absent`, `ls /home`. Exercise the key-auth path with explicit accommodation: map `-p 2222:22` and mount an authorized_keys file owned by UID 10000 (or mount a minimal sshd_config mirroring the deployment ConfigMap) — the image itself stays config-free.

#### U4.D1. exec-primary smoke with accommodated SSH path

**Decision:** `docker exec -u hermes` is the primary runtime gate; the SSH check runs only with explicit accommodation for package-default sshd.
**Why:** v2.0.0 is the first release without baked sshd_config — a bare `-p 2222:2222` run gets connection refused (port 22, StrictModes yes), failing the smoke for reasons unrelated to the base bump and inviting misdiagnosis as the npm postinstall failure.
**Source:** user, 2026-12-13 approved review agents adversarial and feasibility's proposal

**Execution note:** Smoke before opening the PR — it is the gate for every doc claim and the tag.

**Test scenarios:**
- Happy path: SSH key login as `hermes` via the accommodated path (`-p 2222:22` + UID-10000-owned keys, or mounted minimal config) succeeds; `claude --version` prints a version (postinstall ran); `node -v` → 26.x; `python3 -V` → 3.14.x.
- Edge: `pn` absent in new base — guard no-oped; `/home/hermes` ownership correct (10000:10000).
- Error path: `claude --version` fails with spawn/permission errors → postinstall blocked → fix before PR (flag scope wrong).

**Verification:** Captured evidence block (versions + os-release + `id pn`) attached to the PR description; all checks green.

### U5. Release and rollout

**Goal:** New image shipped as `v2.0.0` and deployed without the ordering trap.

**Requirements:** R6 (tag after smoke), R7 (ordered rollout, verified).

**Dependencies:** U4 (smoke gate), U1–U3 (merged content), CI PR build green (multi-arch).

**Files:** (operational — no repo files; homelab manifest lives in the homelab-k8s repo, `apps/hermes-agent/` deployment for the sandbox)

**Approach:** PR → CI build-only green (amd64 + arm64) → review fixes → merge → tag `v2.0.0` → CI pushes/signs the tag family → verify tag resolvable on Docker Hub → bump homelab sandbox manifest `v1` → `v2` → Argo sync → verify pod recreated and one live Hermes session (ssh connect, rsync, code exec). Rollout probe against PVC-persisted state: invoke the persisted venv's own interpreter and import one of its installed packages; require one native-addon module from PVC-persisted node_modules; rebuild venvs / `npm rebuild` where stale artifacts surface. If review fixes modify the Dockerfile or entrypoint.sh, re-run the U4 smoke before tagging.

#### U5.D2. Rollout probe exercises the failing artifact classes

**Decision:** The rollout verification probes the persisted venv's own interpreter plus one installed-package import, and requires one native-addon module from PVC-persisted node_modules, with venv rebuild and `npm rebuild` as remedies.
**Why:** `python3 -V` resolves the image interpreter regardless of venv state and an unspecified import proves nothing — both named PVC risks would go undetected while rollout is declared verified.
**Source:** user, 2026-12-13 approved review agent test-documentation's proposal

#### U5.D1. Release as v2.0.0

**Decision:** Major version bump — release tag is `v2.0.0` (existing tags end at v1.1.1).
**Why:** Python 3.13→3.14 and Node 22→26 are breaking runtime changes for code pinned to old versions; user set the rule "if breaking, v2.0.0" and the runtime majors qualify.
**Source:** user, 2026-12-13 "If there are some breaking changes, we'll bump to v2.0.0"

**Test expectation: none — operational unit; each step's verification is its check.**

**Verification:** Tag build green with push + Cosign sign; pod runs the new digest; live session succeeds. Rollback rehearsed mentally: manifest → `v1`.

---

## Sources & Research

- hermes-agent PR #4 (merged): https://github.com/Taegost/hermes-agent/pull/4 — v1.0.2 alignment target; report confirms py 3.14.9 / node 26.12.1 / npm 12.2.2, Debian 13.
- hermes-agent wrapper `Dockerfile` (main): `--allow-scripts=@anthropic-ai/claude-code` precedent on the same npm 12 runtime.
- Docker Hub registry API: `python3.14-nodejs26` tag exists (amd64 + arm64, manifest updated 2026-12-10), digest `sha256:5674f96c…`; config blob: `PYTHON_VERSION=3.14.11`, no default User.
- `docs/solutions/tooling-decisions/hermes-sandbox-base-image-version.md` — the alignment policy this plan executes.
- `docs/solutions/tooling-decisions/sshd-container-configuration-lessons.md` §11 — digest pinning convention; §13 — `id`-based user guard.
- `docs/solutions/tooling-decisions/shared-workflows-docker-ci.md` — CI trigger semantics (PR = build-only; tag = push + sign; weekly = latest/sha only).
- Commit 2da65c0 (PR #3) — prior alignment precedent, commit-body shape, npm 10 vs 12 flags note.
- Flow analysis grounded in the homelab-k8s sandbox deployment: pins `taegost/hermes-sandbox:v1`, `imagePullPolicy: Always`, strategy `Recreate`, PVC-backed `/home/hermes`, `/opt/data`, `/workspace`, sshd_config from ConfigMap.
