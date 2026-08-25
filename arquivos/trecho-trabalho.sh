# Trecho do perfil `trabalho`, acrescentado a ~/.bashrc.local.
# Marcadores próprios: convive com o bloco comum no mesmo arquivo.

export DOTFILES_PERFIL=trabalho

# Proxy corporativo — descomente e ajuste na máquina do trabalho.
# export HTTP_PROXY=http://proxy.interno:3128
# export HTTPS_PROXY=$HTTP_PROXY
# export NO_PROXY=localhost,127.0.0.1,.interno

# Git com a identidade do trabalho só nos repositórios sob ~/trabalho.
# (o pareamento é feito pelo includeIf do próprio git, veja ~/.gitconfig)
export GIT_COMMITTER_DATE_STRICT=1

alias vpn='printf "conecte a VPN pelo cliente da empresa\\n"'
alias k='kubectl'
alias tf='terraform'

# Diretório de trabalho padrão ao abrir um terminal novo.
if [[ -d "$HOME/trabalho" && "$PWD" == "$HOME" ]]; then
    cd "$HOME/trabalho" || true
fi
