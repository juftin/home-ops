# syntax=docker/dockerfile:1
FROM ghcr.io/getpaseo/paseo:0.17.3

USER root

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    bash /tmp/install-agent-tools.sh

ENV PATH="/opt/agent-tools/bin:${PATH}"
USER 1000:1000
