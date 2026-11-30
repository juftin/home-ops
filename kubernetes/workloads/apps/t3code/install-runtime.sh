#!/usr/bin/env bash
# Install pinned official T3 Code release on the pod-local volume, separate from user state.
set -euo pipefail

# renovate: datasource=github-releases depName=pingdotgg/t3code
T3CODE_VERSION=0.1.13
T3CODE_X64_SHA256=64e0f8446d3f618b157d4e5a0a6808ab3c8bf1a1b3e44eab3100e554be05e5d7
T3CODE_ARM64_SHA256=c553c17db07030d032808989427db5022bf04027ebcec2218c69fb1a5fa1377f

case "$(uname -m)" in
    x86_64)
        ARCH=x64
        T3CODE_SHA256=${T3CODE_X64_SHA256}
        ;;
    aarch64|arm64)
        ARCH=arm64
        T3CODE_SHA256=${T3CODE_ARM64_SHA256}
        ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

ARCHIVE="t3-${T3CODE_VERSION}-linux-${ARCH}.tar.gz"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT

curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 300 \
    "https://github.com/pingdotgg/t3code/releases/download/v${T3CODE_VERSION}/${ARCHIVE}" \
    -o "${TMP_DIR}/${ARCHIVE}"
printf '%s  %s\n' "${T3CODE_SHA256}" "${TMP_DIR}/${ARCHIVE}" | sha256sum --check

mkdir -p /opt/t3code
find /opt/t3code -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
tar -xzf "${TMP_DIR}/${ARCHIVE}" --strip-components=1 -C /opt/t3code
/opt/t3code/t3 --version
