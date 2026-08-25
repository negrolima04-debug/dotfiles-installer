#!/usr/bin/env bash
# lib/reverter.sh — desfaz uma instalação a partir de uma sessão de backup.
#
# Lê `indice.tsv` de trás para frente (última modificação desfeita primeiro) e,
# para cada entrada:
#
#   ausente  -> apaga o que o instalador criou
#   arquivo  -> devolve o arquivo original (conteúdo, modo e mtime)
#   symlink  -> recria o link original apontando para onde apontava
#
# O objetivo declarado é voltar byte a byte. Depois de restaurar cada arquivo o
# hash é reconferido contra o que o índice guardou; divergência é erro.

[[ -n "${DOTF_REVERTER_CARREGADO:-}" ]] && return 0
DOTF_REVERTER_CARREGADO=1

# reverter_sessao <home> <carimbo> <simular:0|1>
# Retorna 0 se tudo foi restaurado, 1 se houve qualquer falha.
reverter_sessao() {
    local home=$1 carimbo=$2 simular=$3
    local sessao="$home/.dotfiles-backup/$carimbo"
    local indice="$sessao/indice.tsv"

    if [[ ! -d $sessao ]]; then
        erro "sessão de backup não encontrada: $sessao"
        return 1
    fi
    if [[ ! -f $indice ]]; then
        erro "índice ausente na sessão $carimbo (backup incompleto ou corrompido)"
        return 1
    fi

    # Lê tudo primeiro para poder percorrer na ordem inversa.
    local tipos=() rels=() dados=() modos=()
    local tipo rel dado modo
    while IFS=$'\t' read -r tipo rel dado modo; do
        [[ -z $tipo ]] && continue
        tipos+=("$tipo"); rels+=("$rel"); dados+=("$dado"); modos+=("$modo")
    done < "$indice"

    local total=${#tipos[@]}
    if (( total == 0 )); then
        aviso "a sessão $carimbo não registrou nenhuma alteração; nada a reverter"
        return 0
    fi

    info "revertendo a sessão $carimbo ($total item(ns))"

    local i falhas=0 restaurados=0 removidos=0
    for (( i = total - 1; i >= 0; i-- )); do
        tipo=${tipos[i]}; rel=${rels[i]}; dado=${dados[i]}; modo=${modos[i]}
        local abs="$home/$rel"
        local guardado="$sessao/arquivos/$rel"

        case $tipo in
            ausente)
                if [[ -L $abs || -e $abs ]]; then
                    if (( simular )); then
                        msg "  [simulado] remover  $rel (não existia antes)"
                    else
                        if rm -f -- "$abs"; then
                            msg "  removido  $rel"
                            removidos=$((removidos + 1))
                        else
                            erro "  não consegui remover $abs"
                            falhas=$((falhas + 1))
                        fi
                    fi
                else
                    detalhe "  $rel já não existe; nada a remover"
                fi
                ;;

            arquivo)
                if [[ ! -f $guardado ]]; then
                    erro "  cópia de backup ausente para $rel"
                    falhas=$((falhas + 1)); continue
                fi
                if (( simular )); then
                    msg "  [simulado] restaurar $rel (arquivo)"
                    continue
                fi
                mkdir -p -- "$(dirname -- "$abs")" || { falhas=$((falhas + 1)); continue; }
                rm -f -- "$abs"
                if ! cp --preserve=mode,timestamps -- "$guardado" "$abs"; then
                    erro "  falha ao restaurar $rel"
                    falhas=$((falhas + 1)); continue
                fi
                local h; h=$(hash_arquivo "$abs")
                if [[ -n $dado && $dado != '-' && $h != "$dado" ]]; then
                    erro "  $rel restaurado, mas o hash não bate (esperado $dado, obtido $h)"
                    falhas=$((falhas + 1)); continue
                fi
                msg "  restaurado $rel"
                restaurados=$((restaurados + 1))
                ;;

            symlink)
                if (( simular )); then
                    msg "  [simulado] restaurar $rel (symlink -> $dado)"
                    continue
                fi
                mkdir -p -- "$(dirname -- "$abs")" || { falhas=$((falhas + 1)); continue; }
                rm -f -- "$abs"
                if ! ln -s -- "$dado" "$abs"; then
                    erro "  falha ao recriar o symlink $rel"
                    falhas=$((falhas + 1)); continue
                fi
                msg "  restaurado $rel (symlink -> $dado)"
                restaurados=$((restaurados + 1))
                ;;

            *)
                erro "  entrada de índice com tipo desconhecido '$tipo' para $rel"
                falhas=$((falhas + 1))
                ;;
        esac
    done

    if (( simular )); then
        info "simulação: nada foi alterado"
        return 0
    fi

    if (( falhas > 0 )); then
        erro "reversão terminou com $falhas falha(s); a sessão $carimbo foi mantida em disco"
        return 1
    fi

    ok "reversão concluída: $restaurados restaurado(s), $removidos removido(s)"

    # A sessão só é descartada quando tudo deu certo. Assim, se algo falhou, o
    # usuário ainda tem o backup para tentar de novo à mão.
    if [[ ${DOTF_MANTER_BACKUP:-0} == 1 ]]; then
        info "backup mantido em $sessao (DOTF_MANTER_BACKUP=1)"
    else
        rm -rf -- "$sessao" && detalhe "sessão $carimbo removida"
        # Remove .dotfiles-backup/ se ficou vazio, para o HOME voltar ao original.
        rmdir -- "$home/.dotfiles-backup" 2>/dev/null || true
    fi
    return 0
}
