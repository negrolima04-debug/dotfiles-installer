#!/usr/bin/env bash
# tests/ajuda.bash — infraestrutura comum dos testes.
#
# REGRA NÚMERO UM: nenhum teste toca no HOME de verdade.
#
# Todo teste roda num HOME falso criado com `mktemp -d`. Antes de qualquer
# coisa, `proteger_home` confere que o HOME apontado pelo teste não é o HOME
# real e está mesmo debaixo do diretório temporário. Se não estiver, o teste
# aborta na hora — um instalador de dotfiles mal testado apaga a configuração
# da máquina de quem está desenvolvendo, e isso não pode acontecer por descuido.

RAIZ_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALADOR="$RAIZ_REPO/install.sh"

# Guarda o HOME real ANTES de qualquer teste mexer nele.
HOME_REAL=${HOME_REAL:-${HOME:-}}
export HOME_REAL

# ---------------------------------------------------------------------------
# Proteção
# ---------------------------------------------------------------------------
# proteger_home <caminho> — aborta o teste se o caminho não for um HOME falso.
proteger_home() {
    local alvo=${1:-}
    if [[ -z $alvo ]]; then
        printf 'PROTEÇÃO: HOME de teste vazio\n' >&2
        return 1
    fi
    local canon
    canon=$(realpath -m -- "$alvo")
    local real_canon
    real_canon=$(realpath -m -- "${HOME_REAL:-/nao-existe}")

    if [[ $canon == "$real_canon" ]]; then
        printf 'PROTEÇÃO: o teste tentou usar o HOME REAL (%s). Abortado.\n' "$canon" >&2
        return 1
    fi
    if [[ $canon == "$real_canon"/* ]]; then
        printf 'PROTEÇÃO: o HOME de teste (%s) está dentro do HOME real. Abortado.\n' "$canon" >&2
        return 1
    fi
    # Cinto e suspensório: tem que estar debaixo de um diretório temporário.
    if [[ $canon != /tmp/* && $canon != "${TMPDIR:-/tmp}"* && $canon != /var/tmp/* ]]; then
        printf 'PROTEÇÃO: o HOME de teste (%s) não está num diretório temporário. Abortado.\n' "$canon" >&2
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Ciclo de vida
# ---------------------------------------------------------------------------
# criar_lar — cria o HOME falso e exporta LAR. Usar no `setup`.
criar_lar() {
    LAR=$(mktemp -d "${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}/lar.XXXXXX")
    proteger_home "$LAR" || {
        printf 'não consigo criar um HOME de teste seguro\n' >&2
        exit 1
    }
    export LAR
}

# limpar_lar — remove o HOME falso. Usar no `teardown`.
limpar_lar() {
    [[ -n ${LAR:-} ]] || return 0
    proteger_home "$LAR" || return 1   # nunca apagar sem reconferir
    rm -rf -- "$LAR"
    return 0
}

# ---------------------------------------------------------------------------
# Execução do instalador
# ---------------------------------------------------------------------------
# rodar_instalador <args...> — sempre com HOME falso, sem cor, sem interferência.
rodar_instalador() {
    proteger_home "${LAR:-}" || return 1
    run env HOME="$LAR" NO_COLOR=1 TMPDIR="${BATS_TEST_TMPDIR:-/tmp}" \
        "$INSTALADOR" "$@"
}

# ---------------------------------------------------------------------------
# Manifestos de teste
# ---------------------------------------------------------------------------
# escrever_manifesto <conteúdo...> — grava um manifesto e ecoa o caminho.
# FORA do HOME falso, de propósito: o manifesto não faz parte do estado que os
# testes de idempotência e de rollback comparam.
escrever_manifesto() {
    local arq="${BATS_TEST_TMPDIR:-/tmp}/manifesto.conf"
    printf '%s\n' "$@" > "$arq"
    printf '%s' "$arq"
}

# ---------------------------------------------------------------------------
# Captura de estado — o coração dos testes de idempotência e de rollback
# ---------------------------------------------------------------------------
# instantaneo <diretorio> [--sem-backup]
# Imprime uma descrição completa e ordenada do diretório: para cada caminho,
# o tipo, o modo octal, o alvo (se for link) e o sha256 (se for arquivo comum).
# Duas execuções idênticas produzem saídas idênticas byte a byte.
instantaneo() {
    local raiz=$1 excluir_backup=${2:-}
    proteger_home "$raiz" || return 1
    (
        cd -- "$raiz" || exit 1
        find . -mindepth 1 -print0 \
        | sort -z \
        | while IFS= read -r -d '' p; do
            if [[ $excluir_backup == '--sem-backup' ]]; then
                case $p in ./.dotfiles-backup|./.dotfiles-backup/*) continue ;; esac
            fi
            if [[ -L $p ]]; then
                printf '%s\tsymlink\t%s\t%s\n' "$p" "$(stat -c '%a' -- "$p")" "$(readlink -- "$p")"
            elif [[ -d $p ]]; then
                printf '%s\tdir\t%s\t-\n' "$p" "$(stat -c '%a' -- "$p")"
            elif [[ -f $p ]]; then
                printf '%s\tarquivo\t%s\t%s\n' "$p" "$(stat -c '%a' -- "$p")" "$(sha256sum -- "$p" | cut -d' ' -f1)"
            else
                printf '%s\toutro\t-\t-\n' "$p"
            fi
        done
    )
}

# instantaneo_com_mtime — igual, mas inclui o mtime. Usado para provar que o
# rollback devolve o arquivo idêntico, inclusive na data de modificação.
instantaneo_com_mtime() {
    local raiz=$1 excluir_backup=${2:-}
    proteger_home "$raiz" || return 1
    (
        cd -- "$raiz" || exit 1
        find . -mindepth 1 -print0 \
        | sort -z \
        | while IFS= read -r -d '' p; do
            if [[ $excluir_backup == '--sem-backup' ]]; then
                case $p in ./.dotfiles-backup|./.dotfiles-backup/*) continue ;; esac
            fi
            if [[ -L $p ]]; then
                printf '%s\tsymlink\t%s\n' "$p" "$(readlink -- "$p")"
            elif [[ -d $p ]]; then
                printf '%s\tdir\n' "$p"
            elif [[ -f $p ]]; then
                printf '%s\tarquivo\t%s\t%s\t%s\n' "$p" \
                    "$(stat -c '%a' -- "$p")" "$(stat -c '%Y' -- "$p")" \
                    "$(sha256sum -- "$p" | cut -d' ' -f1)"
            fi
        done
    )
}

# contar_ocorrencias <arquivo> <texto> — quantas linhas são exatamente <texto>.
# `grep -c` já imprime 0 quando não acha (e sai com 1), então o `|| printf 0`
# ingênuo imprimiria "0\n0" e quebraria a comparação numérica.
contar_ocorrencias() {
    local n
    n=$(grep -c -x -F -- "$2" "$1" 2>/dev/null) || n=0
    printf '%s' "${n:-0}"
}
