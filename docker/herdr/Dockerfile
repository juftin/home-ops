# syntax=docker/dockerfile:1
FROM docker.io/oven/bun:1.4.4-debian AS bun

FROM docker.io/library/node:24.22.1-bookworm

COPY --from=bun /usr/local/bin/bun /usr/local/bin/bun

# renovate: datasource=github-releases depName=herdrdev/herdr
ARG HERDR_VERSION=0.9.5
ARG HERDR_X86_64_SHA256=14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d
ARG HERDR_AARCH64_SHA256=17d7536f2da50859523680ef279dffcac8e4a235f4e46fe8da6c2ec44141897c
# renovate: datasource=github-tags depName=devswha/ovis
ARG OVIS_VERSION=0.5.16
ARG OVIS_SHA256=74e4071d80d733cce4582b60c8ebfffa15c5bb071e9bda94aa8322ba2aa5b971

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

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    bash /tmp/install-agent-tools.sh

ENV PATH="/opt/herdr/bin:/opt/agent-tools/bin:${PATH}"
USER node
