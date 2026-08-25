#!/usr/bin/env bats
# Os três modos de instalação, perfis, dependências e o modo simulação.

load ajuda

setup() {
    criar_lar
}

teardown() {
    limpar_lar
}

# ---------------------------------------------------------------------------
# Simulação
# ---------------------------------------------------------------------------
@test "simulação é o padrão: sem --aplicar, nada é escrito" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    antes=$(instantaneo "$LAR")
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 0 ]
    [ ! -e "$LAR/.vimrc" ]
    depois=$(instantaneo "$LAR")
    [ "$antes" = "$depois" ]
}

@test "simulação marca cada linha com [simulado]" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --simular
    [ "$status" -eq 0 ]
    [[ $output == *"[simulado]"* ]]
}

@test "simulação e aplicação descrevem exatamente as mesmas ações" {
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo   .vimrc    *' \
        'copia    arquivos/.gitconfig-exemplo .gitconfig *' \
        'anexar   arquivos/trecho-comum.sh   .perfil   *')
    rodar_instalador --manifesto "$man"
    simulado=$(printf '%s\n' "$output" | grep -c 'simulado')
    rodar_instalador --manifesto "$man" --aplicar
    feitos=$(printf '%s\n' "$output" | grep -c 'feito')
    [ "$simulado" -eq 3 ]
    [ "$feitos" -eq 3 ]
}

# ---------------------------------------------------------------------------
# Modo symlink
# ---------------------------------------------------------------------------
@test "symlink: cria o link apontando para o arquivo do repositório" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ -L "$LAR/.vimrc" ]
    [ "$(readlink "$LAR/.vimrc")" = "$RAIZ_REPO/arquivos/.vimrc-exemplo" ]
}

@test "symlink: cria os diretórios intermediários do destino" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .config/nvim/init.vim  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ -L "$LAR/.config/nvim/init.vim" ]
}

@test "symlink: arquivo comum no destino vira link (com backup)" {
    printf 'meu vimrc antigo\n' > "$LAR/.vimrc"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ -L "$LAR/.vimrc" ]
    [[ $output == *"substituir"* ]]
    # O original ficou guardado.
    ls "$LAR/.dotfiles-backup"/*/arquivos/.vimrc
}

# ---------------------------------------------------------------------------
# Modo cópia
# ---------------------------------------------------------------------------
@test "copia: o destino é arquivo comum, não link, e o conteúdo bate" {
    man=$(escrever_manifesto 'copia  arquivos/.gitconfig-exemplo  .gitconfig  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ -f "$LAR/.gitconfig" ]
    [ ! -L "$LAR/.gitconfig" ]
    cmp "$LAR/.gitconfig" "$RAIZ_REPO/arquivos/.gitconfig-exemplo"
}

@test "copia: editar a cópia no HOME não altera o arquivo do repositório" {
    man=$(escrever_manifesto 'copia  arquivos/.gitconfig-exemplo  .gitconfig  *')
    antes=$(sha256sum "$RAIZ_REPO/arquivos/.gitconfig-exemplo" | cut -d' ' -f1)
    rodar_instalador --manifesto "$man" --aplicar
    printf '\n[user]\n\tname = Fulano\n' >> "$LAR/.gitconfig"
    depois=$(sha256sum "$RAIZ_REPO/arquivos/.gitconfig-exemplo" | cut -d' ' -f1)
    [ "$antes" = "$depois" ]
}

@test "copia: destino idêntico não é reescrito (mtime preservado)" {
    man=$(escrever_manifesto 'copia  arquivos/.gitconfig-exemplo  .gitconfig  *')
    rodar_instalador --manifesto "$man" --aplicar
    mtime1=$(stat -c '%Y' "$LAR/.gitconfig")
    rodar_instalador --manifesto "$man" --aplicar
    mtime2=$(stat -c '%Y' "$LAR/.gitconfig")
    [ "$mtime1" = "$mtime2" ]
    [[ $output == *"já está idêntica"* ]]
}

# ---------------------------------------------------------------------------
# Modo anexar
# ---------------------------------------------------------------------------
@test "anexar: cria o arquivo com os marcadores quando ele não existe" {
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ -f "$LAR/.perfil" ]
    [ "$(contar_ocorrencias "$LAR/.perfil" '# >>> dotfiles-installer:trecho-comum.sh >>>')" -eq 1 ]
    [ "$(contar_ocorrencias "$LAR/.perfil" '# <<< dotfiles-installer:trecho-comum.sh <<<')" -eq 1 ]
}

@test "anexar: preserva o conteúdo que já estava no arquivo" {
    printf 'linha do usuário 1\nlinha do usuário 2\n' > "$LAR/.perfil"
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$(head -n 1 "$LAR/.perfil")" = 'linha do usuário 1' ]
    [ "$(sed -n '2p' "$LAR/.perfil")" = 'linha do usuário 2' ]
}

@test "anexar: acrescenta nova linha antes do bloco se o arquivo não terminava com uma" {
    printf 'sem nova linha no fim' > "$LAR/.perfil"
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$(head -n 1 "$LAR/.perfil")" = 'sem nova linha no fim' ]
    [ "$(sed -n '2p' "$LAR/.perfil")" = '# >>> dotfiles-installer:trecho-comum.sh >>>' ]
}

@test "anexar: dois trechos diferentes convivem no mesmo arquivo" {
    man=$(escrever_manifesto \
        'anexar  arquivos/trecho-comum.sh     .perfil  *' \
        'anexar  arquivos/trecho-trabalho.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$(contar_ocorrencias "$LAR/.perfil" '# >>> dotfiles-installer:trecho-comum.sh >>>')" -eq 1 ]
    [ "$(contar_ocorrencias "$LAR/.perfil" '# >>> dotfiles-installer:trecho-trabalho.sh >>>')" -eq 1 ]
}

@test "anexar: marcadores desbalanceados param a instalação" {
    printf 'algo\n# >>> dotfiles-installer:trecho-comum.sh >>>\nsem fechamento\n' > "$LAR/.perfil"
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"marcadores"* ]]
    [[ $output == *"inconsistentes"* ]]
}

# ---------------------------------------------------------------------------
# Perfis
# ---------------------------------------------------------------------------
@test "perfil: --perfil instala só o subconjunto pedido" {
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo       .vimrc       base' \
        'copia    arquivos/.editorconfig-exemplo .editorconfig trabalho')
    rodar_instalador --manifesto "$man" --perfil trabalho --aplicar
    [ "$status" -eq 0 ]
    [ -f "$LAR/.editorconfig" ]
    [ ! -e "$LAR/.vimrc" ]
}

@test "perfil: um arquivo pode pertencer a vários perfis" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  base,dev,trabalho')
    rodar_instalador --manifesto "$man" --perfil dev --aplicar
    [ -L "$LAR/.vimrc" ]
    rm -f "$LAR/.vimrc"
    rodar_instalador --manifesto "$man" --perfil trabalho --aplicar
    [ -L "$LAR/.vimrc" ]
}

@test "perfil: entrada com '*' entra em qualquer perfil" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --perfil inventado --aplicar
    [ -L "$LAR/.vimrc" ]
}

@test "perfil: --perfil pode ser repetido e soma os subconjuntos" {
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo        .vimrc        base' \
        'copia    arquivos/.editorconfig-exemplo .editorconfig trabalho' \
        'copia    arquivos/.gitconfig-exemplo    .gitconfig    nunca')
    rodar_instalador --manifesto "$man" --perfil base --perfil trabalho --aplicar
    [ -L "$LAR/.vimrc" ]
    [ -f "$LAR/.editorconfig" ]
    [ ! -e "$LAR/.gitconfig" ]
}

@test "perfil: nenhum casamento avisa e sai com 0 sem tocar em nada" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  base')
    antes=$(instantaneo "$LAR")
    rodar_instalador --manifesto "$man" --perfil outro --aplicar
    [ "$status" -eq 0 ]
    [[ $output == *"nenhuma entrada casa"* ]]
    [ "$(instantaneo "$LAR")" = "$antes" ]
}

# ---------------------------------------------------------------------------
# Dependências
# ---------------------------------------------------------------------------
@test "dependências: comando ausente aborta antes de escrever qualquer coisa" {
    man=$(escrever_manifesto \
        'exigir   comando-que-nao-existe-xyz  *' \
        'symlink  arquivos/.vimrc-exemplo     .vimrc  *')
    antes=$(instantaneo "$LAR")
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"comando-que-nao-existe-xyz"* ]]
    [ ! -e "$LAR/.vimrc" ]
    [ "$(instantaneo "$LAR")" = "$antes" ]
}

@test "dependências: TODOS os comandos faltando são listados de uma vez" {
    man=$(escrever_manifesto \
        'exigir   falta-um-xyz    *' \
        'exigir   falta-dois-xyz  *' \
        'exigir   falta-tres-xyz  *' \
        'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"falta-um-xyz"* ]]
    [[ $output == *"falta-dois-xyz"* ]]
    [[ $output == *"falta-tres-xyz"* ]]
    [[ $output == *"faltam 3 comando(s)"* ]]
}

@test "dependências: só as do perfil pedido são conferidas" {
    man=$(escrever_manifesto \
        'exigir   so-no-outro-perfil-xyz  outro' \
        'symlink  arquivos/.vimrc-exemplo .vimrc  base')
    rodar_instalador --manifesto "$man" --perfil base --aplicar
    [ "$status" -eq 0 ]
    [ -L "$LAR/.vimrc" ]
}

# ---------------------------------------------------------------------------
# Interface de linha de comando
# ---------------------------------------------------------------------------
@test "cli: --ajuda sai com 0 e descreve os modos" {
    rodar_instalador --ajuda
    [ "$status" -eq 0 ]
    [[ $output == *"--reverter"* ]]
    [[ $output == *"--perfil"* ]]
}

@test "cli: opção desconhecida sai com 2" {
    rodar_instalador --invencao
    [ "$status" -eq 2 ]
    [[ $output == *"opção desconhecida"* ]]
}

@test "cli: --versao imprime a versão" {
    rodar_instalador --versao
    [ "$status" -eq 0 ]
    [[ $output == *"install.sh"* ]]
}

@test "cli: --destino instala fora do HOME do processo" {
    outro=$(mktemp -d "$BATS_TEST_TMPDIR/outro.XXXXXX")
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    run env HOME="$LAR" NO_COLOR=1 "$INSTALADOR" --manifesto "$man" --destino "$outro" --aplicar
    [ "$status" -eq 0 ]
    [ -L "$outro/.vimrc" ]
    [ ! -e "$LAR/.vimrc" ]
}
