# syntax=docker/dockerfile:1
FROM docker.io/library/docker:27-cli AS docker-cli
FROM docker.io/library/debian:trixie

COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker-cli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx

RUN --mount=type=bind,source=agent-base/install.sh,target=/tmp/install-agent-base.sh \
    bash /tmp/install-agent-base.sh

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    --mount=type=bind,source=agent-tools/mise.toml,target=/tmp/agent-mise.toml \
    bash /tmp/install-agent-tools.sh

ENV DOCKER_HOST="unix:///var/run/docker.sock" \
    HOME="/home/agent" \
    PATH="/opt/agent-tools/bin:/home/agent/.local/bin:${PATH}"

USER 1000:1000
WORKDIR /home/agent/workspace
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["sleep", "infinity"]
