#!/usr/bin/env bash
# Sync agent dotfiles into the persistent home and verify baked-in coding CLIs.
set -euo pipefail

AGENT_TOOLS_BIN_DIR="${AGENT_TOOLS_BIN_DIR:-/opt/agent-tools/bin}"
export PATH="${AGENT_TOOLS_BIN_DIR}:${HOME}/.local/bin:${PATH}"
mkdir -p "${HOME}/.local/bin"

# Remove legacy pre-migration binaries from $HOME/.local/bin when superseded by
# the baked-in image tools so dotfiles prepending $HOME/.local/bin cannot shadow them.
for tool in codex opencode claude agy gh uv specify; do
    if [[ -x "${AGENT_TOOLS_BIN_DIR}/${tool}" && ( -e "${HOME}/.local/bin/${tool}" || -L "${HOME}/.local/bin/${tool}" ) ]]; then
        rm -f "${HOME}/.local/bin/${tool}"
    fi
done

export DOTFILES_DIR="${DOTFILES_DIR:-${HOME}/.dotfiles}"
DOTFILES_URL="https://github.com/${DOTFILES_REPO:-jufty-bot/dotfiles}.git"
if [ ! -d "${DOTFILES_DIR}" ]; then
    if ! git clone --depth 1 "${DOTFILES_URL}" "${DOTFILES_DIR}"; then
        echo "Dotfiles clone failed; skipping agent configuration." >&2
    fi
else
    if ! git -C "${DOTFILES_DIR}" remote set-url origin "${DOTFILES_URL}" ||
        ! git -C "${DOTFILES_DIR}" pull --ff-only; then
        echo "Dotfiles sync failed; using existing clone." >&2
    fi
fi

if [ -f "${DOTFILES_DIR}/bootstrap/bootstrap.sh" ]; then
    if ! bash "${DOTFILES_DIR}/bootstrap/bootstrap.sh" --agents; then
        echo "Dotfiles agent configuration incomplete or skipped." >&2
    fi
fi

codex --version
opencode --version
claude --version
agy --version
gh --version
uv --version
specify --version
