# Hermes Sandbox

A minimal SSH backend sandbox for [Hermes Agent](https://hermes-agent.nousresearch.com/) — provides Python 3.14 and Node.js 26 runtimes with SSH access as user `hermes`. The Claude Code CLI (`@anthropic-ai/claude-code`) ships preinstalled, unpinned — each image build installs the latest version available at build time.

## Quick Start

### Build

```bash
docker build -t hermes-sandbox .
```

### Run

The image ships no `sshd_config`, so sshd runs with package defaults and listens on **container port 22**. Map a host port to it and mount your authorized_keys:

```bash
# sshd's package-default StrictModes check enforces ownership on the mounted
# keys file — hand it to the hermes user (UID 10000) first:
sudo chown 10000:10000 /path/to/authorized_keys

docker run -d \
  -p 2222:22 \
  -v /path/to/authorized_keys:/home/hermes/.ssh/authorized_keys:ro \
  hermes-sandbox
```

> **Note:** The container starts as root (required for sshd privilege separation) and SSH sessions run as user `hermes` (UID 10000:10000). With package defaults (`StrictModes yes`), the bind-mounted `authorized_keys` must pass sshd's ownership check — `chown 10000:10000` on the host file as shown above; a file owned by any other non-root user is rejected. To relax this — and to move sshd to port 2222 and enforce key-only authentication — supply your own `sshd_config`; see [Configuration](#configuration). Password login is not usable either way: the `hermes` account is password-locked.

### Connect

```bash
ssh -p 2222 hermes@localhost
```

## Included Packages

| Package | Purpose |
|---------|---------|
| `bash` | Default shell for Hermes Agent's persistent session |
| `ripgrep` | Fast file search used by agent skills |
| `git` | Version control for code manipulation tasks |
| `ffmpeg` | Media processing capabilities |
| `xz-utils` | Archive compression/decompression |
| `openssh-server` | SSH server for agent connections |
| `openssh-client` | SSH client for rsync and remote operations |
| `rsync` | File synchronization between agent and sandbox |

> **Note:** The npm global package `@anthropic-ai/claude-code` (Claude Code CLI) is also preinstalled — unpinned, so each image build ships the latest version available at build time.

## Kubernetes Deployment

The image bakes no SSH configuration — the pattern below is deployment-managed: the operator supplies the `sshd_config` via ConfigMap (or an Ansible template, or whatever method they choose).

### ConfigMap for sshd Configuration

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: hermes-sshd-config
data:
  sshd_config: |
    Port 2222
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    UsePAM yes
    PermitRootLogin no
    AllowUsers hermes
    AuthorizedKeysFile %h/.ssh/authorized_keys
    StrictModes no
```

### Secret for SSH Keys

Create a Secret containing your authorized_keys:

```bash
kubectl create secret generic hermes-ssh-keys \
  --from-file=authorized_keys=~/.ssh/authorized_keys
```

### Deployment

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: hermes-sandbox
spec:
  replicas: 1
  selector:
    matchLabels:
      app: hermes-sandbox
  template:
    metadata:
      labels:
        app: hermes-sandbox
    spec:
      containers:
        - name: sandbox
          image: hermes-sandbox:latest
          ports:
            - containerPort: 2222
          volumeMounts:
            - name: sshd-config
              mountPath: /etc/ssh/sshd_config
              subPath: sshd_config
              readOnly: true
            - name: ssh-keys
              mountPath: /home/hermes/.ssh/authorized_keys
              subPath: authorized_keys
              readOnly: true
          securityContext:
            capabilities:
              drop: ["ALL"]
              add:
                - SETUID
                - SETGID
                - SYS_CHROOT
                - CHOWN
                - AUDIT_WRITE
            readOnlyRootFilesystem: false
            allowPrivilegeEscalation: true
            # If the cluster enforces RuntimeDefault seccomp and sshd fails to
            # accept connections (chroot(2) blocked), uncomment:
            # seccompProfile:
            #   type: Unconfined
      volumes:
        - name: sshd-config
          configMap:
            name: hermes-sshd-config
        - name: ssh-keys
          secret:
            secretName: hermes-ssh-keys
            defaultMode: 0600
```

`containerPort` (2222) must match `Port` in the ConfigMap. The `subPath` mount replaces only the `/etc/ssh/sshd_config` file — it does not shadow the rest of `/etc/ssh`, where entrypoint.sh generates host keys at startup.

### Service

```yaml
apiVersion: v1
kind: Service
metadata:
  name: hermes-sandbox
spec:
  selector:
    app: hermes-sandbox
  ports:
    - port: 22
      targetPort: 2222
      protocol: TCP
```

The Service maps external port 22 to the container's configured SSH port (2222, set in the ConfigMap), so agents connect on the standard SSH port.

## Configuration

### SSH

- **Port:** the image's sshd listens on **22** (package default — no `sshd_config` is baked into the image). Port 2222 and all hardening below come from an operator-supplied `sshd_config` — Kubernetes ConfigMap, Ansible template, or your chosen method. The minimal deployment pattern:

```text
Port 2222
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM yes
PermitRootLogin no
AllowUsers hermes
AuthorizedKeysFile %h/.ssh/authorized_keys
StrictModes no
```

- **Authentication:** key-based only (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`) — applied by the operator's config, not the image. The bare image leaves sshd's package defaults, but the `hermes` account is password-locked, so password logins cannot succeed.
- **Authorized keys:** Mounted at `/home/hermes/.ssh/authorized_keys`
- **StrictModes:** the package default `StrictModes yes` enforces ownership checks on bind-mounted keys (see Quick Start); the deployment pattern above sets `StrictModes no` so host bind mounts work regardless of the host file's owner.
- **ControlMaster:** Client-side feature — configure in your `~/.ssh/config` (not in sshd_config). The server supports multiplexed connections transparently.
- **Host keys:** Generated at startup by entrypoint.sh. Mount custom host keys at `/etc/ssh/` to override and maintain consistency across restarts.

### User

- **Username:** `hermes`
- **UID:GID:** `10000:10000`
- **Home:** `/home/hermes` (owned `10000:10000`, mode `700`)
- **Shell:** `/bin/bash`
- **Password:** locked — password login is not possible

## Security Notes

- sshd runs as root (required for privilege separation and session handoff to the `hermes` user); SSH sessions run as non-root user `hermes` (UID 10000)
- The image ships **no** `sshd_config` (removed deliberately) and runs sshd with package defaults — the hardening claims below describe the **deployment-managed configuration**, not image-baked settings
- Key-based authentication only (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`) — deployment-applied; the bare image's package defaults would allow password prompts, but the `hermes` account is password-locked so they cannot succeed
- Root login disabled (`PermitRootLogin no`) and SSH access restricted to the `hermes` user (`AllowUsers hermes`) — deployment-applied
- `allowPrivilegeEscalation: true` is required — sshd calls `setuid()` to drop from root to the authenticated user; `no_new_privs` blocks this and every SSH session fails
- `capabilities: drop: ["ALL"]` without re-adding required capabilities is incompatible — sshd needs `SETUID`, `SETGID`, and `SYS_CHROOT` for privilege separation. The Deployment example shows the correct minimal `securityContext` with `drop: ["ALL"]` plus explicit re-adds
- Clusters enforcing `RuntimeDefault` seccomp may block sshd's `chroot(2)` syscall even with `SYS_CHROOT` capability. If sshd fails to accept connections, set `seccompProfile.type: Unconfined` in the container's `securityContext`
- SSH authorized_keys mounted read-only at runtime (not baked into image)
- `StrictModes` and mount ownership: package-default `StrictModes yes` rejects a bind-mounted `authorized_keys` unless it is owned by UID 10000 (`chown 10000:10000` on the host file); K8s Secret `subPath` mounts (root-owned, mode 0600) satisfy the check as-is, and the deployment pattern sets `StrictModes no` to keep host bind mounts simple
- No Playwright, Chromium, or docker-cli installed

## Base Image

Built on [nikolaik/python-nodejs:python3.14-nodejs26](https://hub.docker.com/r/nikolaik/python-nodejs) — Debian 13 (trixie) with Python 3.14 and Node.js 26 pre-installed.
