#!/usr/bin/env bash
# Install pinned runtime artifacts on the pod-local volume, separate from user state.
set -euo pipefail

# renovate: datasource=github-releases depName=herdrdev/herdr
HERDR_VERSION=0.9.5
HERDR_X86_64_SHA256=14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d
HERDR_AARCH64_SHA256=17d7536f2da50859523680ef279dffcac8e4a235f4e46fe8da6c2ec44141897c
# renovate: datasource=github-tags depName=devswha/ovis
OVIS_VERSION=0.5.15
OVIS_SHA256=d2c3fce7c6c394e96e0e4d44b38c06e14e721923c5297aa020c9965a33ab3801

case "$(uname -m)" in
    x86_64)
        ARCH=x86_64
        HERDR_SHA256=${HERDR_X86_64_SHA256}
        ;;
    aarch64|arm64)
        ARCH=aarch64
        HERDR_SHA256=${HERDR_AARCH64_SHA256}
        ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

mkdir -p /opt/herdr/bin /opt/herdr/ovis
TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT
curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/herdrdev/herdr/releases/download/v${HERDR_VERSION}/herdr-linux-${ARCH}" \
    -o "${TMP_DIR}/herdr"
printf '%s  %s\n' "${HERDR_SHA256}" "${TMP_DIR}/herdr" | sha256sum --check
install -m 0755 "${TMP_DIR}/herdr" /opt/herdr/bin/herdr
curl --fail --silent --show-error --location --retry 3 \
    "https://codeload.github.com/devswha/ovis/tar.gz/refs/tags/v${OVIS_VERSION}" \
    -o "${TMP_DIR}/ovis.tar.gz"
printf '%s  %s\n' "${OVIS_SHA256}" "${TMP_DIR}/ovis.tar.gz" | sha256sum --check
tar -xzf "${TMP_DIR}/ovis.tar.gz" --strip-components=1 -C /opt/herdr/ovis
cd /opt/herdr/ovis
bun install --frozen-lockfile
bun run build
herdr --version
