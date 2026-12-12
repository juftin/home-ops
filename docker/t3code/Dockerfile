# syntax=docker/dockerfile:1
FROM docker.io/library/node:24.22.1-bookworm

# renovate: datasource=github-releases depName=pingdotgg/t3code
ARG T3CODE_VERSION=0.1.15
ARG T3CODE_X64_SHA256=ea80913cdfb6c823614cac110dc86b32dc7a9fb3369cedacea029ef08414e7a4
ARG T3CODE_ARM64_SHA256=e7dc5bb8d5fd0059fbca314810fd12e5e42b65f4222514059e6cd1b8c4670015

# System libraries and fonts required by T3 Code's headless Chromium preview browser
# (matches `t3 browser setup`).
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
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
    && rm -rf /var/lib/apt/lists/*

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
    bash /tmp/install-agent-tools.sh

ENV PATH="/opt/t3code:/opt/agent-tools/bin:${PATH}"
USER node
