#!/usr/bin/env bash
set -euo pipefail

DOTFILES_DIR="${HOME}/.local/share/dotfiles"
ZSH_PLUGINS=(fast-syntax-highlighting zsh-autosuggestions zsh-completions)
git -C "${DOTFILES_DIR}" submodule update --init --depth 1 -- \
    bootstrap/oh-my-bash bootstrap/oh-my-zsh "${ZSH_PLUGINS[@]/#/bootstrap/}"

link_dotfile() {
    local source=$1 destination=$2
    if [[ ! -e "${destination}" && ! -L "${destination}" ]]; then
        ln -s "${DOTFILES_DIR}/${source}" "${destination}"
    fi
}

for file in .bashrc .profile .shell_startup .shell_vars .shell_aliases .shell_functions .zprofile .zshrc; do
    link_dotfile "shell/${file}" "${HOME}/${file}"
done
link_dotfile bootstrap/oh-my-bash "${HOME}/.oh-my-bash"
link_dotfile bootstrap/oh-my-zsh "${HOME}/.oh-my-zsh"
for plugin in "${ZSH_PLUGINS[@]}"; do
    link_dotfile "bootstrap/${plugin}" "${DOTFILES_DIR}/bootstrap/oh-my-zsh/custom/plugins/${plugin}"
done

if [[ ! -e "${HOME}/.bash_profile" && ! -L "${HOME}/.bash_profile" ]]; then
    cat > "${HOME}/.bash_profile" <<'EOF'
source "${HOME}/.local/share/dotfiles/shell/.bash_profile"
if [[ $- == *i* && -r "${HOME}/.bashrc" ]]; then
    source "${HOME}/.bashrc"
fi
EOF
fi

link_dotfile git/.gitconfig "${HOME}/.gitconfig"
link_dotfile git/.gitignore "${HOME}/.gitignore"
mkdir -p "${HOME}/.config"
link_dotfile tools/starship/starship.toml "${HOME}/.config/starship.toml"
link_dotfile tools/direnv "${HOME}/.config/direnv"
link_dotfile tools/nvim "${HOME}/.config/nvim"
