#!/usr/bin/env bash
set -euo pipefail

# renovate: datasource=deb depName=rex repository=https://pkgs.superlogical.com/rex/apt?suite=stable&components=main&binaryArch=amd64
REX_VERSION=1.0.1
REX_AMD64_SHA256=184bdd3c16baac8f9aa5b9624b129962ad3e9e6b717b13a6388be1ee07a13810
REX_ARM64_SHA256=17e27134ab9568cac696ab0661597b4d7789d606fb035dc684b6e2d9e86f280a

ARCH=$(dpkg --print-architecture)
case "${ARCH}" in
    amd64) REX_SHA256=${REX_AMD64_SHA256} ;;
    arm64) REX_SHA256=${REX_ARM64_SHA256} ;;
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

# Extract into a writable staging directory owned by the current UID so dpkg-deb
# does not try to chmod/utime the root-owned /opt/rex emptyDir mountpoint.
STAGE_DIR="${TMP_DIR}/stage"
mkdir -p "${STAGE_DIR}"

dpkg-deb --extract "${TMP_DIR}/${ARCHIVE}" "${STAGE_DIR}"
"${STAGE_DIR}/usr/bin/rex" version

# Use the image's Debian sources and keyring with writable APT state.
mkdir -p "${TMP_DIR}/apt/"{lists,cache} "${TMP_DIR}/shell"
printf '%s\n' '#clear APT::Update::Post-Invoke;' > "${TMP_DIR}/apt.conf"
APT_OPTIONS=(
    -c "${TMP_DIR}/apt.conf"
    -o "Dir::State::Lists=${TMP_DIR}/apt/lists"
    -o "Dir::Cache=${TMP_DIR}/apt/cache"
    -o Acquire::Languages=none
    -o APT::Update::Error-Mode=any
)
apt-get "${APT_OPTIONS[@]}" update
(
    cd "${TMP_DIR}/shell"
    apt-get "${APT_OPTIONS[@]}" download zsh zsh-common starship zoxide fzf
    for package in *.deb; do
        dpkg-deb --extract "${package}" "${STAGE_DIR}"
    done
)

cp -a "${STAGE_DIR}"/* /opt/rex/

# Point Zsh at the modules for the Debian architecture APT selected.
printf '\n%s\n' 'module_path=(/opt/rex/usr/lib/*/zsh/$ZSH_VERSION(N) "${module_path[@]}")' \
    >> /opt/rex/etc/zsh/zshenv

# Rex uses the account's login shell from passwd.
awk -F: -v OFS=: -v uid="$(id -u)" '$3 == uid {$7 = "/opt/rex/usr/bin/zsh"; found = 1} {print} END {exit !found}' \
    /etc/passwd > /opt/rex/passwd
/opt/rex/usr/bin/zsh --version
