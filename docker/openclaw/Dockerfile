# syntax=docker/dockerfile:1
FROM ghcr.io/openclaw/openclaw:2026.12.16

USER root

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl git make zsh \
    && rm -rf /var/lib/apt/lists/*

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    --mount=type=bind,source=agent-tools/mise.toml,target=/tmp/agent-mise.toml \
    bash /tmp/install-agent-tools.sh

ENV PATH="/opt/agent-tools/bin:${PATH}"
USER 1000:1000
