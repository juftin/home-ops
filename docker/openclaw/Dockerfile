# syntax=docker/dockerfile:1
FROM docker.io/library/docker:27-cli AS docker-cli
FROM ghcr.io/openclaw/openclaw:2026.12.16

USER root

COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker-cli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl git libatomic1 make tar zsh \
    && rm -rf /var/lib/apt/lists/*

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    --mount=type=bind,source=agent-tools/mise.toml,target=/tmp/agent-mise.toml \
    --mount=type=bind,source=agent-tools/config.agents.toml,target=/tmp/agent-mise-agents.toml \
    bash /tmp/install-agent-tools.sh

ENV DOCKER_HOST="unix:///var/run/docker.sock" \
    MISE_ENV="agents" \
    PATH="/opt/agent-tools/bin:${PATH}"
USER 1000:1000
