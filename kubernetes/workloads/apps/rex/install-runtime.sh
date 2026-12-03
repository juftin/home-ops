#!/usr/bin/env bash
set -euo pipefail

REX_VERSION=1.0.1
ARCH=$(dpkg --print-architecture)
case "${ARCH}" in
    amd64) REX_SHA256=184bdd3c16baac8f9aa5b9624b129962ad3e9e6b717b13a6388be1ee07a13810 ;;
    arm64) REX_SHA256=17e27134ab9568cac696ab0661597b4d7789d606fb035dc684b6e2d9e86f280a ;;
    *) echo "Unsupported architecture: ${ARCH}" >&2; exit 1 ;;
esac

ARCHIVE="rex_${REX_VERSION}_${ARCH}.deb"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT

curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 300 \
    "https://pkgs.superlogical.com/rex/apt/pool/main/r/rex/${ARCHIVE}" \
    -o "${TMP_DIR}/${ARCHIVE}"
printf '%s  %s\n' "${REX_SHA256}" "${TMP_DIR}/${ARCHIVE}" | sha256sum --check

dpkg-deb --extract "${TMP_DIR}/${ARCHIVE}" /opt/rex
/opt/rex/usr/bin/rex version
