#!/usr/bin/env bash
# lib/manifesto.sh — leitura e validação do manifesto declarativo (dotfiles.conf).
#
# Formato: uma diretiva por linha, campos separados por espaços em branco.
# Linhas vazias e linhas começando com `#` são ignoradas.
#
#   symlink  <origem>  <destino>  <perfis>
#   copia    <origem>  <destino>  <perfis>
#   anexar   <origem>  <destino>  <perfis>
#   exigir   <comando> <perfis>
#
# origem  : caminho relativo à raiz do repositório (tipicamente arquivos/algo).
# destino : caminho relativo ao HOME de destino. Nunca absoluto, nunca com `..`.
# perfis  : lista separada por vírgulas, sem espaços. `*` = todos os perfis.
#
# Como os campos são separados por espaço, nomes de arquivo com espaço NÃO são
# suportados — e o parser recusa a linha em vez de adivinhar.

[[ -n "${DOTF_MANIFESTO_CARREGADO:-}" ]] && return 0
DOTF_MANIFESTO_CARREGADO=1

# Vetores paralelos preenchidos por `manifesto_ler`.
MAN_MODO=()
MAN_ORIGEM=()
MAN_DESTINO=()
MAN_PERFIS=()
MAN_LINHA=()      # número da linha no arquivo, para mensagens de erro
# Diretivas `exigir`: comando + perfis.
MAN_EXIGIR_CMD=()
MAN_EXIGIR_PERFIS=()

MODOS_VALIDOS='symlink copia anexar'

manifesto_zerar() {
    MAN_MODO=(); MAN_ORIGEM=(); MAN_DESTINO=(); MAN_PERFIS=(); MAN_LINHA=()
    MAN_EXIGIR_CMD=(); MAN_EXIGIR_PERFIS=()
}

# manifesto_ler <arquivo> <raiz_do_repo>
# Preenche os vetores. Retorna 1 (e explica) em qualquer erro de sintaxe ou
# validação. Não toca em nada no disco.
manifesto_ler() {
    local arquivo=$1 raiz=$2
    manifesto_zerar

    [[ -f $arquivo ]] || { erro "manifesto não encontrado: $arquivo"; return 1; }

    local numero=0 falhas=0 linha
    while IFS= read -r linha || [[ -n $linha ]]; do
        numero=$((numero + 1))

        # Remove comentário de fim de linha e espaços das pontas.
        linha=${linha%%#*}
        linha=${linha#"${linha%%[![:space:]]*}"}
        linha=${linha%"${linha##*[![:space:]]}"}
        [[ -z $linha ]] && continue

        # `read -ra` e não `campos=($linha)`: a segunda forma faz expansão de
        # glob, e o perfil `*` viraria a lista de arquivos do diretório atual.
        local campos=()
        read -r -a campos <<< "$linha"
        local modo=${campos[0]}

        if [[ $modo == exigir ]]; then
            if (( ${#campos[@]} != 3 )); then
                erro "$arquivo:$numero: 'exigir' precisa de 2 campos (comando perfis), veio ${#campos[@]}-1"
                falhas=$((falhas + 1)); continue
            fi
            MAN_EXIGIR_CMD+=("${campos[1]}")
            MAN_EXIGIR_PERFIS+=("${campos[2]}")
            continue
        fi

        if [[ " $MODOS_VALIDOS " != *" $modo "* ]]; then
            erro "$arquivo:$numero: modo desconhecido '$modo' (use: symlink, copia, anexar, exigir)"
            falhas=$((falhas + 1)); continue
        fi

        if (( ${#campos[@]} != 4 )); then
            erro "$arquivo:$numero: '$modo' precisa de 3 campos (origem destino perfis), veio $(( ${#campos[@]} - 1 ))"
            erro "$arquivo:$numero: lembre-se: nomes de arquivo com espaço não são suportados"
            falhas=$((falhas + 1)); continue
        fi

        local origem=${campos[1]} destino=${campos[2]} perfis=${campos[3]}

        # --- validação da origem -------------------------------------------
        if [[ $origem == /* ]]; then
            erro "$arquivo:$numero: origem deve ser relativa ao repositório, não absoluta: $origem"
            falhas=$((falhas + 1)); continue
        fi
        if [[ ! -e "$raiz/$origem" ]]; then
            erro "$arquivo:$numero: origem não existe no repositório: $origem"
            falhas=$((falhas + 1)); continue
        fi

        # --- validação do destino ------------------------------------------
        if [[ $destino == /* ]]; then
            erro "$arquivo:$numero: destino deve ser relativo ao HOME, não absoluto: $destino"
            falhas=$((falhas + 1)); continue
        fi
        if [[ $destino == '~'* ]]; then
            erro "$arquivo:$numero: não use '~' no destino; o caminho já é relativo ao HOME: $destino"
            falhas=$((falhas + 1)); continue
        fi
        # `..` em qualquer componente é recusado já aqui; a checagem final
        # contra o HOME real acontece em install.sh (defesa em profundidade).
        if [[ $destino == '..' || $destino == '../'* || $destino == *'/../'* || $destino == *'/..' ]]; then
            erro "$arquivo:$numero: destino não pode conter '..': $destino"
            falhas=$((falhas + 1)); continue
        fi
        if [[ $destino == .dotfiles-backup || $destino == .dotfiles-backup/* ]]; then
            erro "$arquivo:$numero: destino não pode ficar dentro de .dotfiles-backup/: $destino"
            falhas=$((falhas + 1)); continue
        fi

        # --- validação dos perfis ------------------------------------------
        if [[ -z $perfis || $perfis == *",,"* || $perfis == ","* || $perfis == *"," ]]; then
            erro "$arquivo:$numero: lista de perfis malformada: '$perfis'"
            falhas=$((falhas + 1)); continue
        fi

        # `anexar` exige que a origem seja um arquivo comum (o trecho a inserir).
        if [[ $modo == anexar && ! -f "$raiz/$origem" ]]; then
            erro "$arquivo:$numero: modo 'anexar' exige que a origem seja um arquivo: $origem"
            falhas=$((falhas + 1)); continue
        fi

        MAN_MODO+=("$modo")
        MAN_ORIGEM+=("$origem")
        MAN_DESTINO+=("$destino")
        MAN_PERFIS+=("$perfis")
        MAN_LINHA+=("$numero")
    done < "$arquivo"

    if (( falhas > 0 )); then
        erro "manifesto rejeitado: $falhas linha(s) inválida(s)"
        return 1
    fi

    # Destino duplicado entre entradas symlink/copia é conflito garantido.
    local i k
    for (( i = 0; i < ${#MAN_DESTINO[@]}; i++ )); do
        [[ ${MAN_MODO[i]} == anexar ]] && continue
        for (( k = i + 1; k < ${#MAN_DESTINO[@]}; k++ )); do
            [[ ${MAN_MODO[k]} == anexar ]] && continue
            if [[ ${MAN_DESTINO[i]} == "${MAN_DESTINO[k]}" ]]; then
                erro "$arquivo: destino '${MAN_DESTINO[i]}' aparece duas vezes (linhas ${MAN_LINHA[i]} e ${MAN_LINHA[k]})"
                return 1
            fi
        done
    done

    return 0
}

# manifesto_perfil_casa <lista_de_perfis_da_entrada> <perfis_pedidos...>
# Retorna 0 se a entrada pertence a pelo menos um dos perfis pedidos.
# `*` na entrada casa com qualquer perfil.
manifesto_perfil_casa() {
    local lista=$1; shift
    # `read -ra` e não `for item in $lista`: a segunda forma expande glob, e um
    # perfil `*` viraria a lista de arquivos do diretório atual.
    local itens=()
    IFS=',' read -r -a itens <<< "$lista"
    local pedido item
    for pedido in "$@"; do
        if [[ $pedido == '*' ]]; then return 0; fi
        for item in ${itens+"${itens[@]}"}; do
            if [[ $item == '*' || $item == "$pedido" ]]; then return 0; fi
        done
    done
    return 1
}

# manifesto_perfis_disponiveis — imprime, um por linha e ordenado, todo perfil
# citado no manifesto (exceto `*`).
manifesto_perfis_disponiveis() {
    local lista item itens
    {
        for lista in ${MAN_PERFIS+"${MAN_PERFIS[@]}"} ${MAN_EXIGIR_PERFIS+"${MAN_EXIGIR_PERFIS[@]}"}; do
            itens=()
            IFS=',' read -r -a itens <<< "$lista"
            for item in ${itens+"${itens[@]}"}; do
                if [[ $item == '*' ]]; then continue; fi
                printf '%s\n' "$item"
            done
        done
    } | sort -u
}

# manifesto_registrar_dependencias <perfis_pedidos...>
# Roda `exigir_comando` para toda diretiva `exigir` cujo perfil casa.
manifesto_registrar_dependencias() {
    local i
    for (( i = 0; i < ${#MAN_EXIGIR_CMD[@]}; i++ )); do
        if manifesto_perfil_casa "${MAN_EXIGIR_PERFIS[i]}" "$@"; then
            exigir_comando "${MAN_EXIGIR_CMD[i]}" "perfil ${MAN_EXIGIR_PERFIS[i]}" || true
        fi
    done
    return 0
}
