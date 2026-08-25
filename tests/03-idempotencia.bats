#!/usr/bin/env bats
# Idempotência de verdade: a segunda execução não pode mudar NADA.
#
# O critério não é "não deu erro" nem "os arquivos ainda estão lá". É a
# comparação do estado COMPLETO do HOME falso — lista de caminhos, tipo de cada
# um, permissões, alvo dos symlinks e sha256 do conteúdo — antes e depois da
# segunda execução. Se um único byte, modo ou link mudar, o teste falha.

load ajuda

setup() {
    criar_lar
}

teardown() {
    limpar_lar
}

manifesto_completo() {
    escrever_manifesto \
        'symlink  arquivos/.bashrc-exemplo           .bashrc            *' \
        'symlink  arquivos/.vimrc-exemplo            .vimrc             *' \
        'copia    arquivos/.gitconfig-exemplo        .gitconfig         *' \
        'copia    arquivos/.gitignore-global-exemplo .gitignore_global  *' \
        'copia    arquivos/.editorconfig-exemplo     .config/.editorconfig *' \
        'anexar   arquivos/trecho-comum.sh           .bashrc.local      *' \
        'anexar   arquivos/trecho-trabalho.sh        .bashrc.local      *'
}

@test "idempotência: estado completo do HOME é idêntico após a segunda execução" {
    man=$(manifesto_completo)
    printf 'configuração antiga do usuário\n' > "$LAR/.bashrc.local"

    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]

    antes=$(instantaneo "$LAR")

    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]

    depois=$(instantaneo "$LAR")

    if [ "$antes" != "$depois" ]; then
        printf 'ESTADO MUDOU NA SEGUNDA EXECUÇÃO:\n' >&2
        diff <(printf '%s\n' "$antes") <(printf '%s\n' "$depois") >&2 || true
        return 1
    fi
}

@test "idempotência: mtime de todo arquivo também fica inalterado" {
    man=$(manifesto_completo)
    rodar_instalador --manifesto "$man" --aplicar
    antes=$(instantaneo_com_mtime "$LAR")
    sleep 1                      # garante que uma reescrita mudaria o mtime
    rodar_instalador --manifesto "$man" --aplicar
    depois=$(instantaneo_com_mtime "$LAR")
    [ "$antes" = "$depois" ]
}

@test "idempotência: a segunda execução relata 'nada a fazer' e não cria backup novo" {
    man=$(manifesto_completo)
    rodar_instalador --manifesto "$man" --aplicar
    n1=$(find "$LAR/.dotfiles-backup" -mindepth 1 -maxdepth 1 -type d | wc -l)
    rodar_instalador --manifesto "$man" --aplicar
    n2=$(find "$LAR/.dotfiles-backup" -mindepth 1 -maxdepth 1 -type d | wc -l)
    [[ $output == *"nada a fazer"* ]]
    [ "$n1" -eq 1 ]
    [ "$n2" -eq 1 ]
}

@test "idempotência: uma execução sem mudanças não cria .dotfiles-backup nenhum" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    ln -s "$RAIZ_REPO/arquivos/.vimrc-exemplo" "$LAR/.vimrc"
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ ! -e "$LAR/.dotfiles-backup" ]
}

@test "idempotência: cinco execuções seguidas produzem o mesmo estado" {
    man=$(manifesto_completo)
    rodar_instalador --manifesto "$man" --aplicar
    referencia=$(instantaneo "$LAR")
    for _ in 1 2 3 4; do
        rodar_instalador --manifesto "$man" --aplicar
        [ "$status" -eq 0 ]
        [ "$(instantaneo "$LAR")" = "$referencia" ]
    done
}

# ---------------------------------------------------------------------------
# O caso que quase todo instalador erra: o bloco duplicado
# ---------------------------------------------------------------------------
@test "anexar: reexecutar NÃO duplica o bloco" {
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    for _ in 1 2 3; do
        rodar_instalador --manifesto "$man" --aplicar
        [ "$status" -eq 0 ]
    done
    ini='# >>> dotfiles-installer:trecho-comum.sh >>>'
    fim='# <<< dotfiles-installer:trecho-comum.sh <<<'
    [ "$(contar_ocorrencias "$LAR/.perfil" "$ini")" -eq 1 ]
    [ "$(contar_ocorrencias "$LAR/.perfil" "$fim")" -eq 1 ]
    # E o corpo do trecho aparece uma vez só.
    [ "$(contar_ocorrencias "$LAR/.perfil" 'export DOCKER_BUILDKIT=1')" -eq 1 ]
}

@test "anexar: bloco alterado é SUBSTITUÍDO no lugar, não acrescentado" {
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    printf 'ANTES DO BLOCO\n' > "$LAR/.perfil"
    rodar_instalador --manifesto "$man" --aplicar
    printf 'DEPOIS DO BLOCO\n' >> "$LAR/.perfil"

    # Estraga o miolo do bloco, como faria uma edição manual.
    sed -i 's/export DOCKER_BUILDKIT=1/export DOCKER_BUILDKIT=0/' "$LAR/.perfil"

    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [[ $output == *"atualizar o bloco"* ]]

    ini='# >>> dotfiles-installer:trecho-comum.sh >>>'
    [ "$(contar_ocorrencias "$LAR/.perfil" "$ini")" -eq 1 ]
    [ "$(contar_ocorrencias "$LAR/.perfil" 'export DOCKER_BUILDKIT=1')" -eq 1 ]
    [ "$(contar_ocorrencias "$LAR/.perfil" 'export DOCKER_BUILDKIT=0')" -eq 0 ]
    # O bloco ficou onde estava: o texto do usuário continua antes e depois.
    [ "$(head -n 1 "$LAR/.perfil")" = 'ANTES DO BLOCO' ]
    [ "$(tail -n 1 "$LAR/.perfil")" = 'DEPOIS DO BLOCO' ]
}

@test "anexar: atualizar o bloco preserva byte a byte o texto fora dele" {
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    {
        printf 'alfa\nbeta\n'
        printf 'gama com acento: ção\n'
    } > "$LAR/.perfil"
    rodar_instalador --manifesto "$man" --aplicar
    printf 'delta\n' >> "$LAR/.perfil"

    fora_antes=$(grep -v -F 'dotfiles-installer' "$LAR/.perfil" | head -n 3; tail -n 1 "$LAR/.perfil")
    sed -i 's/export DOCKER_BUILDKIT=1/export DOCKER_BUILDKIT=0/' "$LAR/.perfil"
    rodar_instalador --manifesto "$man" --aplicar

    fora_depois=$(grep -v -F 'dotfiles-installer' "$LAR/.perfil" | head -n 3; tail -n 1 "$LAR/.perfil")
    [ "$fora_antes" = "$fora_depois" ]
    [ "$(head -n 1 "$LAR/.perfil")" = 'alfa' ]
    [ "$(sed -n '3p' "$LAR/.perfil")" = 'gama com acento: ção' ]
}

@test "anexar: um instalador ingênuo duplicaria — este não" {
    # Demonstração explícita: simula o comportamento errado (concatenar sempre)
    # e mostra que o nosso resultado é diferente.
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    linhas_uma=$(wc -l < "$LAR/.perfil")
    rodar_instalador --manifesto "$man" --aplicar
    linhas_duas=$(wc -l < "$LAR/.perfil")
    [ "$linhas_uma" -eq "$linhas_duas" ]

    # O ingênuo: `cat trecho >> arquivo` sem marcador nenhum.
    cp "$LAR/.perfil" "$LAR/.ingenuo"
    cat "$RAIZ_REPO/arquivos/trecho-comum.sh" >> "$LAR/.ingenuo"
    linhas_ingenuo=$(wc -l < "$LAR/.ingenuo")
    [ "$linhas_ingenuo" -gt "$linhas_duas" ]
}

@test "idempotência: simular depois de instalar não reporta mudança nenhuma" {
    man=$(manifesto_completo)
    rodar_instalador --manifesto "$man" --aplicar
    rodar_instalador --manifesto "$man" --simular
    [ "$status" -eq 0 ]
    [[ $output == *"0 mudança(s)"* ]]
    [[ $output != *"[simulado]"* ]]
}
