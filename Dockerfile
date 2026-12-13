FROM nikolaik/python-nodejs:python3.14-nodejs26@sha256:5674f96c29b35b6dba2229f6255375c285692cc6874bf276feda0fea417aa2ad

# Install system packages required by Hermes Agent's shell-based workflow
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        bash \
        ripgrep \
        git \
        ffmpeg \
        xz-utils \
        openssh-server \
        openssh-client \
        rsync && \
    rm -f /etc/ssh/ssh_host_* && \
    rm -rf /var/lib/apt/lists/*

# Install Claude Code CLI (latest at build time).
# npm 12 blocks package postinstall scripts by default (npm 11 accepts the
# flag harmlessly); the scoped allow keeps Claude Code's postinstall — which
# installs the claude binary — runnable (mirrors the hermes-agent wrapper).
RUN npm install -g --allow-scripts=@anthropic-ai/claude-code @anthropic-ai/claude-code

# Remove base image user 'pn' to avoid confusion
RUN if id pn > /dev/null 2>&1; then userdel -r pn || true; fi

# Create hermes user with specific UID:GID
RUN groupadd -g 10000 hermes && \
    useradd -m -u 10000 -g 10000 -s /bin/bash hermes

# Create SSH directory with correct permissions
RUN mkdir -p /home/hermes/.ssh && \
    chmod 700 /home/hermes/.ssh && \
    chown hermes:hermes /home/hermes/.ssh

# Create sshd privilege separation directory
RUN mkdir -p /var/run/sshd

# Copy entrypoint script
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# The image ships no sshd_config: sshd runs package defaults (port 22).
# Port/auth hardening is applied by the deployment's managed configuration
# (e.g., a Kubernetes ConfigMap) — see README.
EXPOSE 22

# sshd runs as root (it drops privileges to the authenticated user).
ENTRYPOINT ["/entrypoint.sh"]
