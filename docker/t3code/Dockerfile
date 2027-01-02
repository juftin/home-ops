# syntax=docker/dockerfile:1
FROM docker.io/library/docker:27-cli AS docker-cli
FROM docker.io/library/debian:trixie

COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker-cli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx

# renovate: datasource=github-releases depName=pingdotgg/t3code
ARG T3CODE_VERSION=0.1.17
ARG T3CODE_X64_SHA256=bf4f5fb427ccc44d980f67884252febc8f34f5902ac07734c1cac2b2b33f332e
ARG T3CODE_ARM64_SHA256=16e3f22dcad0a3263d8c8908961ab085a7ccdfcbc69abd9400f262a7def0f931

# System libraries and fonts required by T3 Code's headless Chromium preview browser
# (matches `t3 browser setup`).
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bash build-essential ca-certificates curl git libatomic1 openssh-client python3 tar unzip xz-utils zsh \
        fontconfig \
        fonts-liberation \
        libasound2 \
        libatk-bridge2.0-0 \
        libatk1.0-0 \
        libatspi2.0-0 \
        libdbus-1-3 \
        libexpat1 \
        libgbm1 \
        libglib2.0-0 \
        libnss3 \
        libx11-6 \
        libxcb1 \
        libxcomposite1 \
        libxdamage1 \
        libxext6 \
        libxfixes3 \
        libxkbcommon0 \
        libxrandr2 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 1000 --shell /bin/bash agent

RUN set -eux; \
    case "$(uname -m)" in \
        x86_64) ARCH=x64; T3CODE_SHA256="${T3CODE_X64_SHA256}" ;; \
        aarch64|arm64) ARCH=arm64; T3CODE_SHA256="${T3CODE_ARM64_SHA256}" ;; \
        *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;; \
    esac; \
    ARCHIVE="t3-${T3CODE_VERSION}-linux-${ARCH}.tar.gz"; \
    TMP_DIR="$(mktemp -d)"; \
    trap 'rm -rf "${TMP_DIR}"' EXIT; \
    curl --fail --silent --show-error --location --retry 3 \
        --connect-timeout 15 --max-time 300 \
        "https://github.com/pingdotgg/t3code/releases/download/v${T3CODE_VERSION}/${ARCHIVE}" \
        -o "${TMP_DIR}/${ARCHIVE}"; \
    printf '%s  %s\n' "${T3CODE_SHA256}" "${TMP_DIR}/${ARCHIVE}" | sha256sum --check; \
    mkdir -p /opt/t3code /etc/profile.d; \
    tar -xzf "${TMP_DIR}/${ARCHIVE}" --strip-components=1 -C /opt/t3code; \
    chmod -R a+rX /opt/t3code; \
    printf 'export PATH="/opt/t3code:${PATH}"\n' > /etc/profile.d/t3code.sh; \
    /opt/t3code/t3 --version

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    --mount=type=bind,source=agent-tools/mise.toml,target=/tmp/agent-mise.toml \
    --mount=type=bind,source=agent-tools/config.agents.toml,target=/tmp/agent-mise-agents.toml \
    bash /tmp/install-agent-tools.sh

ENV DOCKER_HOST="unix:///var/run/docker.sock" \
    HOME="/home/agent" \
    MISE_ENV="agents" \
    PATH="/opt/t3code:/opt/agent-tools/bin:${PATH}"
USER agent
