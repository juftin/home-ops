#!/usr/bin/env bash
# Bake shared coding CLIs into /opt/agent-tools during container image builds.
set -euo pipefail

PREFIX="/opt/agent-tools"
BIN_DIR="${PREFIX}/bin"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT

mkdir -p "${BIN_DIR}"
export PATH="${BIN_DIR}:${PATH}"
curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 300 \
    https://mise.run -o "${TMP_DIR}/install-mise.sh"
MISE_INSTALL_PATH="${BIN_DIR}/mise" sh "${TMP_DIR}/install-mise.sh"

mkdir -p /etc/mise
install -m 0644 /tmp/agent-mise.toml /etc/mise/config.toml
install -m 0644 /tmp/agent-mise-agents.toml /etc/mise/config.agents.toml
export MISE_ENV="agents"
mise install --system
mise reshim --system

chmod -R a+rX "${PREFIX}"

# Ensure login shells keep baked-in agent tools, MISE_ENV, and user-local binaries on PATH.
mkdir -p /etc/profile.d
cat > /etc/profile.d/agent-tools.sh <<'EOF'
export MISE_ENV="${MISE_ENV:-agents}"
export PATH="/opt/agent-tools/bin:${HOME}/.local/bin:${PATH}"
EOF

codex --version
opencode --version
claude --version
agy --version
gh --version
mise --version
uv --version
task --version
node --version
npm --version
pnpm --version
bun --version
go version
rustc --version
rg --version
jc --version
jq --version
yq --version
helm version
fzf --version
starship --version
zoxide --version
zsh --version
specify --version
