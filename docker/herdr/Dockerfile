# syntax=docker/dockerfile:1
FROM docker.io/library/debian:bookworm

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bash build-essential ca-certificates curl git openssh-client python3 unzip xz-utils zsh \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 1000 --shell /bin/bash node

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    --mount=type=bind,source=agent-tools/mise.toml,target=/tmp/agent-mise.toml \
    bash /tmp/install-agent-tools.sh

ENV PATH="/opt/herdr/bin:/opt/agent-tools/bin:${PATH}"

# renovate: datasource=github-releases depName=herdrdev/herdr
ARG HERDR_VERSION=0.9.5
ARG HERDR_X86_64_SHA256=14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d
ARG HERDR_AARCH64_SHA256=17d7536f2da50859523680ef279dffcac8e4a235f4e46fe8da6c2ec44141897c
# renovate: datasource=github-tags depName=devswha/ovis
ARG OVIS_VERSION=0.5.17
ARG OVIS_SHA256=fe14a3e2af966cd94ece2c2bc571e33c854332d906cb6a4caf63b9424f88f9d4

RUN set -eux; \
    case "$(uname -m)" in \
        x86_64) ARCH=x86_64; HERDR_SHA256="${HERDR_X86_64_SHA256}" ;; \
        aarch64|arm64) ARCH=aarch64; HERDR_SHA256="${HERDR_AARCH64_SHA256}" ;; \
        *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/herdr/bin /opt/herdr/ovis; \
    TMP_DIR="$(mktemp -d)"; \
    trap 'rm -rf "${TMP_DIR}"' EXIT; \
    curl --fail --silent --show-error --location --retry 3 \
        "https://github.com/herdrdev/herdr/releases/download/v${HERDR_VERSION}/herdr-linux-${ARCH}" \
        -o "${TMP_DIR}/herdr"; \
    printf '%s  %s\n' "${HERDR_SHA256}" "${TMP_DIR}/herdr" | sha256sum --check; \
    install -m 0755 "${TMP_DIR}/herdr" /opt/herdr/bin/herdr; \
    curl --fail --silent --show-error --location --retry 3 \
        "https://codeload.github.com/devswha/ovis/tar.gz/refs/tags/v${OVIS_VERSION}" \
        -o "${TMP_DIR}/ovis.tar.gz"; \
    printf '%s  %s\n' "${OVIS_SHA256}" "${TMP_DIR}/ovis.tar.gz" | sha256sum --check; \
    tar -xzf "${TMP_DIR}/ovis.tar.gz" --strip-components=1 -C /opt/herdr/ovis; \
    cd /opt/herdr/ovis; \
    BUN_INSTALL_CACHE_DIR="${TMP_DIR}/bun-cache" bun install --frozen-lockfile; \
    bun run build; \
    chmod -R a+rX /opt/herdr; \
    mkdir -p /etc/profile.d; \
    printf 'export PATH="/opt/herdr/bin:${PATH}"\n' > /etc/profile.d/herdr.sh; \
    /opt/herdr/bin/herdr --version

USER node
