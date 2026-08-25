#!/usr/bin/env bash
# lib/ligar.sh — os três modos de instalação (symlink, copia, anexar).
#
# Cada modo é dividido em duas funções:
#
#   ligar_avaliar   decide O QUE seria feito, sem escrever nada
#   ligar_aplicar   executa a decisão
#
# Essa separação é o que torna `--simular` honesto (é literalmente a mesma
# avaliação, só sem a segunda metade) e o que permite fazer TODO o backup antes
# da primeira modificação.

[[ -n "${DOTF_LIGAR_CARREGADO:-}" ]] && return 0
DOTF_LIGAR_CARREGADO=1

# Prefixo dos marcadores do modo `anexar`. Mudar isto quebra a idempotência de
# instalações já feitas — os blocos antigos deixariam de ser reconhecidos.
: "${DOTF_MARCADOR_PREFIXO:=dotfiles-installer}"

# Resultado da última avaliação. São variáveis globais de propósito: se
# `ligar_avaliar` imprimisse o resultado e o chamador o capturasse com `$(...)`,
# tudo rodaria num subshell e a descrição nunca voltaria.
LIGAR_ACAO=''
LIGAR_DESCRICAO=''

# ---------------------------------------------------------------------------
# Marcadores
# ---------------------------------------------------------------------------
# ligar_nome_bloco <origem_relativa> — nome estável do bloco, derivado da origem.
ligar_nome_bloco() {
    local base=${1##*/}
    printf '%s' "${base//[^A-Za-z0-9._-]/_}"
}

ligar_marcador_ini() { printf '# >>> %s:%s >>>' "$DOTF_MARCADOR_PREFIXO" "$1"; }
ligar_marcador_fim() { printf '# <<< %s:%s <<<' "$DOTF_MARCADOR_PREFIXO" "$1"; }

# ligar_contar_marcador <arquivo> <marcador> — quantas linhas são exatamente ele.
ligar_contar_marcador() {
    [[ -f $1 ]] || { printf '0'; return 0; }
    local n
    n=$(grep -c -x -F -- "$2" "$1" 2>/dev/null) || n=0
    printf '%s' "$n"
}

# ligar_conteudo_bloco <arquivo> <ini> <fim> — imprime o miolo do bloco.
ligar_conteudo_bloco() {
    awk -v ini="$2" -v fim="$3" '
        $0 == fim { dentro = 0 }
        dentro    { print }
        $0 == ini { dentro = 1 }
    ' "$1"
}

# ligar_reescrever_bloco <arquivo> <ini> <fim> <arquivo_novo_conteudo> <saida>
# Reescreve o bloco NO LUGAR onde ele já estava (não move para o fim do
# arquivo) e mantém todo o resto intacto.
ligar_reescrever_bloco() {
    awk -v ini="$2" -v fim="$3" -v novo="$4" '
        $0 == ini {
            print ini
            while ((getline linha < novo) > 0) print linha
            close(novo)
            print fim
            pulando = 1
            next
        }
        $0 == fim { if (pulando) { pulando = 0; next } }
        !pulando  { print }
    ' "$1" > "$5"
}

# ---------------------------------------------------------------------------
# Avaliação
# ---------------------------------------------------------------------------
# ligar_avaliar <modo> <origem_abs> <home> <destino_rel> [ja_planejado]
# Preenche LIGAR_ACAO e LIGAR_DESCRICAO. Ações possíveis:
#   nada            já está no estado desejado
#   criar           destino não existe; será criado
#   substituir      destino existe com conteúdo diferente; backup + troca
#   conflito        destino é symlink apontando para OUTRO lugar; backup + troca
#   anexar-bloco    arquivo existe sem o bloco; o bloco será acrescentado
#   atualizar-bloco bloco existe com conteúdo diferente; será substituído
#   falha           não dá para prosseguir (motivo em LIGAR_DESCRICAO)
ligar_avaliar() {
    local modo=$1 origem=$2 home=$3 rel=$4 ja_planejado=${5:-0}
    local abs="$home/$rel"
    LIGAR_DESCRICAO=''
    LIGAR_ACAO='falha'

    case $modo in
        symlink) ligar_avaliar_symlink "$origem" "$abs" "$rel" ;;
        copia)   ligar_avaliar_copia   "$origem" "$abs" "$rel" ;;
        anexar)  ligar_avaliar_anexar  "$origem" "$abs" "$rel" "$ja_planejado" ;;
        *)       LIGAR_DESCRICAO="modo desconhecido: $modo"; LIGAR_ACAO=falha ;;
    esac
    return 0
}

ligar_avaliar_symlink() {
    local origem=$1 abs=$2 rel=$3

    # Regra de segurança: nunca criar link para um alvo que não existe.
    if [[ ! -e $origem ]]; then
        LIGAR_DESCRICAO="alvo do symlink não existe: $origem"
        LIGAR_ACAO=falha; return 0
    fi

    local tipo; tipo=$(tipo_de_caminho "$abs")
    case $tipo in
        ausente)
            LIGAR_DESCRICAO="criar symlink $rel -> $origem"
            LIGAR_ACAO=criar ;;
        symlink)
            local atual atual_canon origem_canon
            atual=$(readlink -- "$abs")
            # Link relativo se resolve a partir do diretório que o contém.
            if [[ $atual == /* ]]; then
                atual_canon=$(realpath -m -- "$atual")
            else
                atual_canon=$(realpath -m -- "$(dirname -- "$abs")/$atual")
            fi
            origem_canon=$(realpath -m -- "$origem")
            if [[ $atual_canon == "$origem_canon" ]]; then
                LIGAR_DESCRICAO="symlink $rel já aponta para $origem"
                LIGAR_ACAO=nada
            else
                LIGAR_DESCRICAO="CONFLITO: $rel é symlink para $atual (esperado $origem)"
                LIGAR_ACAO=conflito
            fi ;;
        arquivo)
            LIGAR_DESCRICAO="substituir arquivo $rel por symlink -> $origem"
            LIGAR_ACAO=substituir ;;
        diretorio)
            LIGAR_DESCRICAO="$rel é um diretório; o instalador não substitui diretórios"
            LIGAR_ACAO=falha ;;
        *)
            LIGAR_DESCRICAO="$rel é de um tipo inesperado ($tipo)"
            LIGAR_ACAO=falha ;;
    esac
}

ligar_avaliar_copia() {
    local origem=$1 abs=$2 rel=$3

    if [[ ! -f $origem ]]; then
        LIGAR_DESCRICAO="origem da cópia não é um arquivo comum: $origem"
        LIGAR_ACAO=falha; return 0
    fi

    local tipo; tipo=$(tipo_de_caminho "$abs")
    case $tipo in
        ausente)
            LIGAR_DESCRICAO="copiar $origem -> $rel"
            LIGAR_ACAO=criar ;;
        arquivo)
            local h1 h2
            h1=$(hash_arquivo "$origem"); h2=$(hash_arquivo "$abs")
            if [[ $h1 == "$h2" ]]; then
                LIGAR_DESCRICAO="cópia $rel já está idêntica à origem"
                LIGAR_ACAO=nada
            else
                LIGAR_DESCRICAO="substituir $rel pela cópia de $origem (conteúdo diferente)"
                LIGAR_ACAO=substituir
            fi ;;
        symlink)
            LIGAR_DESCRICAO="CONFLITO: $rel é symlink para $(readlink -- "$abs"), mas o manifesto pede cópia"
            LIGAR_ACAO=conflito ;;
        diretorio)
            LIGAR_DESCRICAO="$rel é um diretório; o instalador não substitui diretórios"
            LIGAR_ACAO=falha ;;
        *)
            LIGAR_DESCRICAO="$rel é de um tipo inesperado ($tipo)"
            LIGAR_ACAO=falha ;;
    esac
}

# ligar_avaliar_anexar <origem> <abs> <rel> [ja_planejado]
# `ja_planejado` = 1 quando uma entrada ANTERIOR do mesmo plano já vai criar
# este arquivo. Sem essa informação, dois `anexar` para um mesmo destino que
# ainda não existe seriam ambos avaliados como "criar" — e o segundo truncaria
# o arquivo, apagando o bloco que o primeiro tinha acabado de escrever.
ligar_avaliar_anexar() {
    local origem=$1 abs=$2 rel=$3 ja_planejado=${4:-0}

    if [[ ! -f $origem ]]; then
        LIGAR_DESCRICAO="trecho a anexar não é um arquivo comum: $origem"
        LIGAR_ACAO=falha; return 0
    fi

    local nome ini fim
    nome=$(ligar_nome_bloco "$origem")
    ini=$(ligar_marcador_ini "$nome")
    fim=$(ligar_marcador_fim "$nome")

    local tipo; tipo=$(tipo_de_caminho "$abs")
    case $tipo in
        ausente)
            if (( ja_planejado )); then
                LIGAR_DESCRICAO="acrescentar o bloco '$nome' a $rel (criado por uma entrada anterior)"
                LIGAR_ACAO=anexar-bloco
            else
                LIGAR_DESCRICAO="criar $rel com o bloco '$nome'"
                LIGAR_ACAO=criar
            fi
            return 0 ;;
        symlink)
            # Escrever aqui alteraria o arquivo do outro lado do link — que
            # pode até estar fora do HOME. E trocar o link por um arquivo comum
            # descartaria em silêncio a configuração do usuário. Recusa.
            LIGAR_DESCRICAO="$rel é symlink para $(readlink -- "$abs"); 'anexar' não escreve através de links"
            LIGAR_ACAO=falha; return 0 ;;
        arquivo) : ;;
        *)
            LIGAR_DESCRICAO="$rel é de um tipo inesperado ($tipo) para o modo anexar"
            LIGAR_ACAO=falha; return 0 ;;
    esac

    local n_ini n_fim
    n_ini=$(ligar_contar_marcador "$abs" "$ini")
    n_fim=$(ligar_contar_marcador "$abs" "$fim")

    if (( n_ini == 0 && n_fim == 0 )); then
        LIGAR_DESCRICAO="acrescentar o bloco '$nome' ao fim de $rel"
        LIGAR_ACAO=anexar-bloco; return 0
    fi
    if (( n_ini != 1 || n_fim != 1 )); then
        LIGAR_DESCRICAO="marcadores de '$nome' inconsistentes em $rel (abre: $n_ini, fecha: $n_fim); corrija à mão"
        LIGAR_ACAO=falha; return 0
    fi

    local atual desejado
    atual=$(ligar_conteudo_bloco "$abs" "$ini" "$fim")
    desejado=$(cat -- "$origem")
    if [[ $atual == "$desejado" ]]; then
        LIGAR_DESCRICAO="bloco '$nome' já está atualizado em $rel"
        LIGAR_ACAO=nada
    else
        LIGAR_DESCRICAO="atualizar o bloco '$nome' dentro de $rel (sem duplicar)"
        LIGAR_ACAO=atualizar-bloco
    fi
}

# ---------------------------------------------------------------------------
# Aplicação
# ---------------------------------------------------------------------------
# ligar_aplicar <modo> <origem_abs> <home> <destino_rel> <acao>
ligar_aplicar() {
    local modo=$1 origem=$2 home=$3 rel=$4 acao=$5
    local abs="$home/$rel"

    [[ $acao == nada  ]] && return 0
    [[ $acao == falha ]] && { erro "não aplico ação 'falha' em $rel"; return 1; }

    local pai; pai=$(dirname -- "$abs")
    mkdir -p -- "$pai" || { erro "não consegui criar o diretório $pai"; return 1; }

    case $modo in
        symlink)
            # -n evita seguir um link-para-diretório existente; -f troca em cima.
            rm -f -- "$abs" || { erro "não consegui remover $abs"; return 1; }
            ln -s -- "$origem" "$abs" || { erro "não consegui criar o symlink $abs"; return 1; }
            ;;
        copia)
            rm -f -- "$abs" || { erro "não consegui remover $abs"; return 1; }
            cp --preserve=mode,timestamps -- "$origem" "$abs" \
                || { erro "não consegui copiar $origem para $abs"; return 1; }
            ;;
        anexar)
            ligar_aplicar_anexar "$origem" "$abs" "$acao" || return 1
            ;;
        *)
            erro "modo desconhecido na aplicação: $modo"; return 1 ;;
    esac
    return 0
}

ligar_aplicar_anexar() {
    local origem=$1 abs=$2 acao=$3
    local nome ini fim
    nome=$(ligar_nome_bloco "$origem")
    ini=$(ligar_marcador_ini "$nome")
    fim=$(ligar_marcador_fim "$nome")

    case $acao in
        criar)
            {
                printf '%s\n' "$ini"
                cat -- "$origem"
                printf '%s\n' "$fim"
            } > "$abs" || { erro "não consegui criar $abs"; return 1; }
            ;;
        anexar-bloco)
            # Garante que o arquivo termina em nova linha antes de acrescentar,
            # senão o marcador gruda na última linha do usuário.
            if [[ -s $abs ]] && (( $(tail -c 1 -- "$abs" | wc -l) == 0 )); then
                printf '\n' >> "$abs" || return 1
            fi
            {
                printf '%s\n' "$ini"
                cat -- "$origem"
                printf '%s\n' "$fim"
            } >> "$abs" || { erro "não consegui acrescentar o bloco em $abs"; return 1; }
            ;;
        atualizar-bloco)
            local tmp; tmp=$(mktemp -- "${abs}.dotf-XXXXXX") || { erro "mktemp falhou perto de $abs"; return 1; }
            if ! ligar_reescrever_bloco "$abs" "$ini" "$fim" "$origem" "$tmp"; then
                rm -f -- "$tmp"; erro "falha ao reescrever o bloco em $abs"; return 1
            fi
            # Mantém as permissões originais do arquivo do usuário.
            chmod --reference="$abs" -- "$tmp" 2>/dev/null || true
            mv -f -- "$tmp" "$abs" || { rm -f -- "$tmp"; erro "não consegui gravar $abs"; return 1; }
            ;;
        *)
            erro "ação inesperada para o modo anexar: $acao"; return 1 ;;
    esac
    return 0
}
