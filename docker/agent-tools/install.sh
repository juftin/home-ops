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
mise install --system
mise reshim --system
for command in node npm npx python python3 uv uvx task pnpm pnpx bun codex opencode claude agy gh fzf starship zoxide; do
    ln -s "/usr/local/share/mise/shims/${command}" "${BIN_DIR}/${command}"
done

# `mise install --system` cannot install non-binary backends, and a pypi tool in
# /etc/mise/config.toml would make every unprivileged `mise install` try to update
# the system copy. Install Spec Kit directly as a uv tool in the shared prefix.
export UV_TOOL_DIR="${PREFIX}/uv-tools"
export UV_TOOL_BIN_DIR="${BIN_DIR}"
uv tool install --python "${BIN_DIR}/python" "git+https://github.com/juftin/spec-kit.git"

chmod -R a+rX "${PREFIX}"

# Ensure login shells keep baked-in agent tools and user-local binaries on PATH.
mkdir -p /etc/profile.d
cat > /etc/profile.d/agent-tools.sh <<'EOF'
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
fzf --version
starship --version
zoxide --version
zsh --version
specify --version
