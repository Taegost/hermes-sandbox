# Concepts

Shared domain vocabulary for this project — entities, named processes, and status concepts with project-specific meaning. Seeded with core domain vocabulary, then accretes as ce-compound and ce-compound-refresh process learnings; direct edits are fine. Glossary only, not a spec or catch-all.

## Hermes Agent

The AI agent platform this sandbox serves. Hermes Agent opens a persistent bash session over SSH (ControlMaster reuse), runs arbitrary shell commands, rsyncs skills and credentials in before commands, and rsyncs modified files back out on teardown. It does not install its own runtime — whatever the agent's tasks need must already be present in the sandbox.

## Sandbox

The execution environment (Docker container) where Hermes Agent runs commands. The sandbox provides Python and Node.js runtimes, system packages, and SSH access. It is ephemeral — host keys are generated at startup, and the container can be destroyed and recreated without losing state (files are rsynced back to the agent on teardown).

## SSH Backend

A specific type of sandbox that uses SSH for communication with Hermes Agent. The image itself runs sshd on OpenSSH package defaults (port 22, no baked configuration); the deployment's managed configuration (e.g., the homelab Kubernetes ConfigMap) applies the non-standard port (2222) and passwordless key-based authentication. Supports ControlMaster connection reuse with a 5-minute keepalive. Authorized keys are mounted at runtime via Kubernetes Secrets, not baked into the image.

## Runtime Smoke

The local verification gate a release tag must pass before it is cut: build the image from the pinned base digest, run it, and execute the delivered binaries (`claude --version`, `node -v`, `python3 -V`) as the `hermes` user. Build-green CI does not substitute — PR builds are build-only validation with no runtime check, and arm64 has no runtime harness anywhere in the pipeline, so runtime claims stay scoped to amd64.

## Deployment-Managed Configuration

Service configuration (sshd in particular) supplied by the operator's deployment — a Kubernetes ConfigMap, an Ansible template, or whatever method they choose — rather than baked into the image. The image runs OpenSSH package defaults and owns no SSH configuration; port choice and all auth hardening belong to the deployment.
