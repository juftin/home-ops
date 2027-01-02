#!/usr/bin/env bash
# Install common CLI tools and create the non-root agent user for isolated sandboxes.
set -euo pipefail

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    bash \
    ca-certificates \
    curl \
    git \
    jq \
    libatomic1 \
    make \
    openssh-client \
    tar \
    tini \
    zsh
rm -rf /var/lib/apt/lists/*

if ! id -u agent >/dev/null 2>&1; then
    groupadd --gid 1000 agent
    useradd --uid 1000 --gid 1000 --create-home --home-dir /home/agent --shell /bin/bash agent
fi

mkdir -p /home/agent/workspace
chown -R 1000:1000 /home/agent
