#!/usr/bin/env bash
# Bake shared coding CLIs into /opt/agent-tools during container image builds.
set -euo pipefail

PREFIX="/opt/agent-tools"
BIN_DIR="${PREFIX}/bin"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT

mkdir -p "${BIN_DIR}"
export PATH="${BIN_DIR}:${PATH}"
export NPM_CONFIG_PREFIX="${PREFIX}"
export npm_config_cache="${TMP_DIR}/npm-cache"
export UV_TOOL_DIR="${PREFIX}/uv-tools"
export UV_TOOL_BIN_DIR="${BIN_DIR}"
export UV_PYTHON_INSTALL_DIR="${PREFIX}/uv-python"
export UV_CACHE_DIR="${TMP_DIR}/uv-cache"

npm install --global --prefix "${PREFIX}" @openai/codex@latest
npm install --global --prefix "${PREFIX}" @opencode/cli@latest --allow-scripts=@opencode/cli
npm install --global --prefix "${PREFIX}" @anthropic-ai/claude-code@latest --allow-scripts=@anthropic-ai/claude-code

curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 300 \
    https://antigravity.google/cli/install.sh -o "${TMP_DIR}/install-agy.sh"
bash "${TMP_DIR}/install-agy.sh" --dir "${BIN_DIR}"

case "$(uname -m)" in
    x86_64) ARCH="amd64" ;;
    aarch64|arm64) ARCH="arm64" ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

GH_URL=$(curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 300 -o /dev/null -w "%{url_effective}" \
    https://github.com/cli/cli/releases/latest)
GH_TAG=$(basename "${GH_URL}")
GH_VER="${GH_TAG#v}"
curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 300 \
    "https://github.com/cli/cli/releases/download/${GH_TAG}/gh_${GH_VER}_linux_${ARCH}.tar.gz" | \
    tar --strip-components=2 -C "${TMP_DIR}" -xzf - --wildcards "*/bin/gh"
install -m 0755 "${TMP_DIR}/gh" "${BIN_DIR}/gh"

curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 300 \
    https://mise.run -o "${TMP_DIR}/install-mise.sh"
MISE_INSTALL_PATH="${BIN_DIR}/mise" sh "${TMP_DIR}/install-mise.sh"

mkdir -p /etc/mise
cat > /etc/mise/config.toml <<'EOF'
[tools]
node = "24.22.1"
uv = "0.13.12"
"aqua:go-task/task" = "3.55.0"
pnpm = "latest"
EOF
mise install --system
mise reshim --system
for command in node npm npx uv uvx task pnpm pnpx; do
    ln -s "/usr/local/share/mise/shims/${command}" "${BIN_DIR}/${command}"
done

uv tool install git+https://github.com/juftin/spec-kit.git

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
specify --version
