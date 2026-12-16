# syntax=docker/dockerfile:1
FROM docker.io/library/debian:trixie

# renovate: datasource=deb depName=rex repository=https://pkgs.superlogical.com/rex/apt?suite=stable&components=main&binaryArch=amd64
ARG REX_VERSION=1.0.1
ARG REX_AMD64_SHA256=184bdd3c16baac8f9aa5b9624b129962ad3e9e6b717b13a6388be1ee07a13810
ARG REX_ARM64_SHA256=17e27134ab9568cac696ab0661597b4d7789d606fb035dc684b6e2d9e86f280a

RUN set -eux; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bash build-essential ca-certificates curl git openssh-client python3 unzip xz-utils \
        fzf starship zoxide zsh; \
    ARCH="$(dpkg --print-architecture)"; \
    case "${ARCH}" in \
        amd64) REX_SHA256="${REX_AMD64_SHA256}" ;; \
        arm64) REX_SHA256="${REX_ARM64_SHA256}" ;; \
        *) echo "Unsupported architecture: ${ARCH}" >&2; exit 1 ;; \
    esac; \
    ARCHIVE="rex_${REX_VERSION}_${ARCH}.deb"; \
    TMP_DIR="$(mktemp -d)"; \
    chmod 0755 "${TMP_DIR}"; \
    trap 'rm -rf "${TMP_DIR}"' EXIT; \
    curl --fail --silent --show-error --location --retry 3 \
        --connect-timeout 15 --max-time 300 \
        "https://pkgs.superlogical.com/rex/apt/pool/main/r/rex/${ARCHIVE}" \
        -o "${TMP_DIR}/${ARCHIVE}"; \
    printf '%s  %s\n' "${REX_SHA256}" "${TMP_DIR}/${ARCHIVE}" | sha256sum --check; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        "${TMP_DIR}/${ARCHIVE}"; \
    rm -rf /var/lib/apt/lists/*; \
    useradd --create-home --uid 1000 --shell /usr/bin/zsh node; \
    /usr/bin/rex version; \
    /usr/bin/zsh --version

RUN --mount=type=bind,source=agent-tools/install.sh,target=/tmp/install-agent-tools.sh \
    --mount=type=bind,source=agent-tools/mise.toml,target=/tmp/agent-mise.toml \
    bash /tmp/install-agent-tools.sh && \
    printf '\nexport PATH="/opt/agent-tools/bin:${HOME}/.local/bin:${PATH}"\n' >> /etc/zsh/zshenv

ENV PATH="/opt/agent-tools/bin:${PATH}"
USER node
