#!/usr/bin/env bash
# Verify dotfiles syncing, legacy CLI cleanup, git fallback, and baked-in CLI checks without network access.
set -Eeuo pipefail

ROOT_DIR="$(git rev-parse --show-toplevel)"
INSTALLER="${ROOT_DIR}/kubernetes/workloads/apps/agent-tools/install-agents.sh"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "${TEST_DIR}"' EXIT
export MOCK_BIN="${TEST_DIR}/bin" MOCK_LOG="${TEST_DIR}/commands.log"
export AGENT_TOOLS_BIN_DIR="${TEST_DIR}/agent-tools-bin"
mkdir -p "${MOCK_BIN}" "${AGENT_TOOLS_BIN_DIR}"

cat > "${MOCK_BIN}/mock" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

command_name="${0##*/}"
echo "${command_name} $*" >> "${MOCK_LOG}"
case "${command_name}" in
    codex|opencode|claude|agy|gh|uv|specify)
        echo "${command_name} fixture-version"
        ;;
    git)
        [[ "${FAIL_GIT:-0}" != 1 ]] || exit 1
        case "$1" in
            clone)
                target="${!#}"
                mkdir -p "${target}/bootstrap"
                cat > "${target}/bootstrap/bootstrap.sh" <<'BOOTSTRAP'
#!/usr/bin/env bash
set -euo pipefail
echo "bootstrap $*" >> "${MOCK_LOG}"
BOOTSTRAP
                chmod +x "${target}/bootstrap/bootstrap.sh"
                ;;
            -C)
                ;;
            *) exit 1 ;;
        esac
        ;;
    *) exit 1 ;;
esac
EOF
chmod +x "${MOCK_BIN}/mock"

ln -s mock "${MOCK_BIN}/git"
for command_name in codex opencode claude agy gh uv specify; do
    ln -s "${MOCK_BIN}/mock" "${AGENT_TOOLS_BIN_DIR}/${command_name}"
done
export PATH="${MOCK_BIN}:/usr/bin:/bin"

for app_home in node rex; do
    export HOME="${TEST_DIR}/${app_home}"
    unset DOTFILES_REPO DOTFILES_DIR
    if [[ "${app_home}" == rex ]]; then
        export DOTFILES_REPO=juftin/dotfiles
        export DOTFILES_DIR="${HOME}/.local/share/dotfiles"
    fi
    expected_dotfiles_repo="${DOTFILES_REPO:-jufty-bot/dotfiles}"
    expected_dotfiles_dir="${DOTFILES_DIR:-${HOME}/.dotfiles}"

    # Seed a stale legacy binary in $HOME/.local/bin and an unrelated user binary.
    mkdir -p "${HOME}/.local/bin"
    printf '#!/usr/bin/env bash\necho stale\n' > "${HOME}/.local/bin/codex"
    printf '#!/usr/bin/env bash\necho custom\n' > "${HOME}/.local/bin/my-custom-tool"
    chmod +x "${HOME}/.local/bin/codex" "${HOME}/.local/bin/my-custom-tool"

    bash "${INSTALLER}" > "${TEST_DIR}/install.log" 2>&1
    test ! -e "${HOME}/.local/bin/codex"
    test -x "${HOME}/.local/bin/my-custom-tool"
    grep -Fxq "git clone --depth 1 https://github.com/${expected_dotfiles_repo}.git ${expected_dotfiles_dir}" "${MOCK_LOG}"
    grep -q 'bootstrap --agents' "${MOCK_LOG}"

    # A second start pulls updates instead of re-cloning.
    bash "${INSTALLER}" > "${TEST_DIR}/upgrade.log" 2>&1
    grep -Fxq "git -C ${expected_dotfiles_dir} remote set-url origin https://github.com/${expected_dotfiles_repo}.git" "${MOCK_LOG}"
    grep -Fxq "git -C ${expected_dotfiles_dir} pull --ff-only" "${MOCK_LOG}"

    # Git sync failures must not block startup when baked-in tools are present.
    FAIL_GIT=1 bash "${INSTALLER}" > "${TEST_DIR}/fallback.log" 2>&1
    grep -q 'Dotfiles sync failed' "${TEST_DIR}/fallback.log"
done
unset DOTFILES_REPO DOTFILES_DIR

# Missing baked-in CLI must fail loudly even when running inside a custom container image.
rm "${AGENT_TOOLS_BIN_DIR}/specify"
if PATH="${MOCK_BIN}:/bin" bash "${INSTALLER}" > "${TEST_DIR}/missing-cli.log" 2>&1; then
    echo 'Installer accepted a missing baked-in CLI' >&2
    exit 1
fi

echo 'Shared agent installer regression checks passed'
