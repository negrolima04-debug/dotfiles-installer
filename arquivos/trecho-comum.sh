# Trecho comum, acrescentado a ~/.bashrc.local pelo modo `anexar`.
# Tudo aqui dentro fica entre os marcadores do instalador — reinstalar
# substitui este bloco, nunca acrescenta um segundo.

export DOTFILES_PERFIL="${DOTFILES_PERFIL:-base}"

# PATH pessoal, sem duplicar se o .bashrc for lido duas vezes.
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) PATH="$HOME/.local/bin:$PATH" ;;
esac
export PATH

# Menos ruído em ferramentas que perguntam demais.
export PIP_DISABLE_PIP_VERSION_CHECK=1
export DOCKER_BUILDKIT=1

# Onde ficam os backups deste instalador, para achar rápido.
export DOTFILES_BACKUP="$HOME/.dotfiles-backup"
