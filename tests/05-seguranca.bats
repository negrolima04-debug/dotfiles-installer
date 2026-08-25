#!/usr/bin/env bats
# Segurança: nada escapa do HOME, links quebrados são recusados e conflitos
# são reportados em vez de resolvidos em silêncio.

load ajuda

setup() {
    criar_lar
}

teardown() {
    limpar_lar
}

# ---------------------------------------------------------------------------
# Alvo fora do HOME
# ---------------------------------------------------------------------------
@test "segurança: destino absoluto é recusado pelo manifesto" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  /tmp/fora-do-home  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"destino deve ser relativo ao HOME"* ]]
    [ ! -e /tmp/fora-do-home ]
}

@test "segurança: destino com '..' é recusado" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  ../escapei  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"não pode conter '..'"* ]]
    [ ! -e "$(dirname "$LAR")/escapei" ]
}

@test "segurança: '..' no meio do caminho também é recusado" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .config/../../escapei  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"não pode conter '..'"* ]]
}

@test "segurança: diretório intermediário que é symlink para fora do HOME é recusado" {
    # O caso sutil: o manifesto parece inofensivo (.config/x), mas .config já é
    # um link para fora. Só canonizar os diretórios intermediários pega isto.
    fora=$(mktemp -d "$BATS_TEST_TMPDIR/fora.XXXXXX")
    ln -s "$fora" "$LAR/.config"
    man=$(escrever_manifesto 'copia  arquivos/.editorconfig-exemplo  .config/.editorconfig  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"resolve para fora"* ]]
    [ ! -e "$fora/.editorconfig" ]
}

@test "segurança: um destino fora do HOME impede a instalação inteira" {
    fora=$(mktemp -d "$BATS_TEST_TMPDIR/fora.XXXXXX")
    ln -s "$fora" "$LAR/.config"
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo         .vimrc                *' \
        'copia    arquivos/.editorconfig-exemplo  .config/.editorconfig *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [ ! -e "$LAR/.vimrc" ]      # a entrada boa também não foi aplicada
}

@test "segurança: destino dentro de .dotfiles-backup é recusado" {
    man=$(escrever_manifesto 'copia  arquivos/.editorconfig-exemplo  .dotfiles-backup/x  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *".dotfiles-backup"* ]]
}

@test "segurança: --destino que não existe é erro" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --destino "$BATS_TEST_TMPDIR/nao-existe" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"não existe"* ]]
}

# ---------------------------------------------------------------------------
# Symlink com alvo inexistente
# ---------------------------------------------------------------------------
@test "segurança: symlink para alvo inexistente é recusado no manifesto" {
    man=$(escrever_manifesto 'symlink  arquivos/fantasma  .fantasma  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"origem não existe"* ]]
    [ ! -e "$LAR/.fantasma" ]
}

@test "segurança: a avaliação recusa symlink cujo alvo não existe" {
    # Teste de unidade da regra em si (o manifesto já barra o caso comum; esta
    # é a segunda linha de defesa, para quando a origem some entre uma coisa e
    # outra ou é ela mesma um link quebrado).
    source "$RAIZ_REPO/lib/comum.sh"
    source "$RAIZ_REPO/lib/ligar.sh"
    ln -s /caminho/que/nunca/existiu "$BATS_TEST_TMPDIR/origem-quebrada"
    ligar_avaliar symlink "$BATS_TEST_TMPDIR/origem-quebrada" "$LAR" '.destino'
    [ "$LIGAR_ACAO" = 'falha' ]
    [[ $LIGAR_DESCRICAO == *"não existe"* ]]
    [ ! -e "$LAR/.destino" ]
}

@test "segurança: o instalador nunca cria um link apontando para o nada" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ -e "$LAR/.vimrc" ]        # -e segue o link: o alvo existe mesmo
}

# ---------------------------------------------------------------------------
# Symlink já correto vs. conflito
# ---------------------------------------------------------------------------
@test "conflito: symlink já apontando para o lugar certo é 'nada a fazer'" {
    ln -s "$RAIZ_REPO/arquivos/.vimrc-exemplo" "$LAR/.vimrc"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    antes=$(instantaneo "$LAR")
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [[ $output == *"já aponta para"* ]]
    [[ $output == *"nada a fazer"* ]]
    [ "$(instantaneo "$LAR")" = "$antes" ]
}

@test "conflito: symlink relativo que resolve para o alvo certo também é 'nada a fazer'" {
    ln -s "$(realpath --relative-to="$LAR" "$RAIZ_REPO/arquivos/.vimrc-exemplo")" "$LAR/.vimrc"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [[ $output == *"nada a fazer"* ]]
}

@test "conflito: symlink apontando para OUTRO lugar é reportado como CONFLITO" {
    printf 'outro alvo\n' > "$LAR/.outro"
    ln -s "$LAR/.outro" "$LAR/.vimrc"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 0 ]
    [[ $output == *"CONFLITO"* ]]
    [[ $output == *"1 conflito(s)"* ]]
}

@test "conflito: o conflito é resolvido com backup do link antigo" {
    printf 'outro alvo\n' > "$LAR/.outro"
    ln -s "$LAR/.outro" "$LAR/.vimrc"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ "$(readlink "$LAR/.vimrc")" = "$RAIZ_REPO/arquivos/.vimrc-exemplo" ]
    ses=$(find "$LAR/.dotfiles-backup" -mindepth 1 -maxdepth 1 -type d)
    grep -q $'^symlink\t\.vimrc\t' "$ses/indice.tsv"
    # E dá para voltar atrás.
    rodar_instalador --reverter
    [ "$(readlink "$LAR/.vimrc")" = "$LAR/.outro" ]
}

@test "conflito: copia para um destino que virou symlink é reportado como CONFLITO" {
    printf 'outro\n' > "$LAR/.outro"
    ln -s "$LAR/.outro" "$LAR/.gitconfig"
    man=$(escrever_manifesto 'copia  arquivos/.gitconfig-exemplo  .gitconfig  *')
    rodar_instalador --manifesto "$man"
    [[ $output == *"CONFLITO"* ]]
    [[ $output == *"o manifesto pede cópia"* ]]
}

@test "conflito: 'anexar' se recusa a escrever através de um symlink" {
    printf 'arquivo de fora\n' > "$BATS_TEST_TMPDIR/de-fora"
    ln -s "$BATS_TEST_TMPDIR/de-fora" "$LAR/.perfil"
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"não escreve através de links"* ]]
    [ "$(cat "$BATS_TEST_TMPDIR/de-fora")" = 'arquivo de fora' ]
}

@test "segurança: destino que é diretório é recusado, não apagado" {
    mkdir -p "$LAR/.vimrc"
    printf 'não me apague\n' > "$LAR/.vimrc/importante"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"não substitui diretórios"* ]]
    [ -f "$LAR/.vimrc/importante" ]
}

@test "segurança: uma entrada com falha impede a instalação inteira" {
    mkdir -p "$LAR/.vimrc"
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo   .vimrc   *' \
        'symlink  arquivos/.bashrc-exemplo  .bashrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [ ! -e "$LAR/.bashrc" ]
    [ ! -e "$LAR/.dotfiles-backup" ]
}

# ---------------------------------------------------------------------------
# A proteção dos próprios testes
# ---------------------------------------------------------------------------
@test "proteção: a função proteger_home recusa o HOME real" {
    run proteger_home "$HOME_REAL"
    [ "$status" -ne 0 ]
    [[ $output == *"HOME REAL"* ]]
}

@test "proteção: a função proteger_home recusa um caminho fora de /tmp" {
    run proteger_home /etc
    [ "$status" -ne 0 ]
}

@test "proteção: a função proteger_home aceita o HOME falso do teste" {
    run proteger_home "$LAR"
    [ "$status" -eq 0 ]
}
