#!/usr/bin/env bash
# lib/backup.sh — sessão de backup: copia tudo que será tocado ANTES da
# primeira modificação, e grava um índice que o rollback sabe ler.
#
# Estrutura em disco:
#
#   $HOME/.dotfiles-backup/<carimbo>/
#       indice.tsv            <- o que fazer para desfazer
#       arquivos/<destino relativo ao HOME>   <- cópia fiel do original
#
# indice.tsv tem 4 colunas separadas por TAB:
#   <tipo_original>  <destino_relativo>  <hash_ou_alvo>  <modo_aplicado>
# onde tipo_original ∈ ausente | arquivo | symlink
#   - ausente : não existia; desfazer = apagar o que criamos
#   - arquivo : existia como arquivo comum; hash é o sha256 do original
#   - symlink : existia como link; hash_ou_alvo é o alvo original

[[ -n "${DOTF_BACKUP_CARREGADO:-}" ]] && return 0
DOTF_BACKUP_CARREGADO=1

BACKUP_DIR_RAIZ=''     # $HOME/.dotfiles-backup
BACKUP_SESSAO=''       # caminho completo da sessão corrente ('' = ainda não criada)
BACKUP_CARIMBO=''      # o carimbo de tempo da sessão
BACKUP_ITENS=0         # quantos itens já foram registrados

# backup_iniciar <home> [carimbo]
# NÃO cria diretório nenhum: só prepara os caminhos. A criação é preguiçosa
# (ver `backup_garantir_sessao`) para que uma execução sem mudanças não deixe
# rastro no HOME — condição necessária para a idempotência ser observável.
backup_iniciar() {
    local home=$1
    BACKUP_DIR_RAIZ="$home/.dotfiles-backup"
    BACKUP_CARIMBO=${2:-$(carimbo_de_tempo)}
    BACKUP_SESSAO=''
    BACKUP_ITENS=0

    # Se já existe uma sessão com esse carimbo (duas execuções no mesmo
    # segundo), desambigua com um sufixo.
    local base=$BACKUP_CARIMBO n=1
    while [[ -e "$BACKUP_DIR_RAIZ/$BACKUP_CARIMBO" ]]; do
        BACKUP_CARIMBO="$base.$n"
        n=$((n + 1))
        (( n > 999 )) && { erro "não consegui um carimbo livre em $BACKUP_DIR_RAIZ"; return 1; }
    done
    return 0
}

# backup_garantir_sessao — cria o diretório da sessão na primeira necessidade.
backup_garantir_sessao() {
    [[ -n $BACKUP_SESSAO ]] && return 0
    [[ -n $BACKUP_DIR_RAIZ ]] || { erro "backup_garantir_sessao chamado sem backup_iniciar"; return 1; }

    local alvo="$BACKUP_DIR_RAIZ/$BACKUP_CARIMBO"
    mkdir -p -- "$alvo/arquivos" || { erro "não consegui criar o diretório de backup: $alvo"; return 1; }
    : > "$alvo/indice.tsv" || { erro "não consegui criar o índice de backup em $alvo"; return 1; }
    BACKUP_SESSAO=$alvo
    detalhe "sessão de backup criada: $BACKUP_SESSAO"
    return 0
}

# backup_registrar <home> <destino_relativo> <modo_aplicado>
# Salva o estado atual de $home/$destino_relativo. Chamado para TODO destino
# que a instalação vai tocar, inclusive os que ainda não existem.
# Retorna 1 se qualquer passo falhar — o chamador deve abortar sem instalar.
backup_registrar() {
    local home=$1 rel=$2 modo=$3
    local abs="$home/$rel"
    local tipo; tipo=$(tipo_de_caminho "$abs")

    backup_garantir_sessao || return 1

    local dados=''
    case $tipo in
        ausente)
            dados='-'
            ;;
        symlink)
            dados=$(readlink -- "$abs") || { erro "não consegui ler o symlink $abs"; return 1; }
            # Guarda também o link em si, para restaurar idêntico.
            mkdir -p -- "$(dirname -- "$BACKUP_SESSAO/arquivos/$rel")" || return 1
            cp -P -- "$abs" "$BACKUP_SESSAO/arquivos/$rel" \
                || { erro "falha ao copiar o symlink $abs para o backup"; return 1; }
            ;;
        arquivo)
            dados=$(hash_arquivo "$abs") || { erro "não consegui calcular o hash de $abs"; return 1; }
            mkdir -p -- "$(dirname -- "$BACKUP_SESSAO/arquivos/$rel")" || return 1
            # --preserve=mode,timestamps: o rollback precisa devolver o arquivo
            # com as mesmas permissões e mtime do original.
            cp --preserve=mode,timestamps -- "$abs" "$BACKUP_SESSAO/arquivos/$rel" \
                || { erro "falha ao copiar $abs para o backup"; return 1; }
            ;;
        diretorio)
            erro "destino é um diretório, o instalador não substitui diretórios: $abs"
            return 1
            ;;
        *)
            erro "destino é de um tipo que não sei tratar ($tipo): $abs"
            return 1
            ;;
    esac

    printf '%s\t%s\t%s\t%s\n' "$tipo" "$rel" "$dados" "$modo" >> "$BACKUP_SESSAO/indice.tsv" \
        || { erro "falha ao gravar o índice de backup"; return 1; }
    BACKUP_ITENS=$((BACKUP_ITENS + 1))
    detalhe "backup: $rel ($tipo)"
    return 0
}

# backup_abortar — remove a sessão parcial. Usado quando o backup falha no meio:
# preferimos não deixar backup pela metade do que deixar o usuário achando que
# tem uma cópia completa.
backup_abortar() {
    [[ -n $BACKUP_SESSAO && -d $BACKUP_SESSAO ]] || return 0
    rm -rf -- "$BACKUP_SESSAO"
    detalhe "sessão de backup incompleta removida: $BACKUP_SESSAO"
    BACKUP_SESSAO=''
    return 0
}

# backup_listar <home> — imprime os carimbos existentes, do mais antigo ao mais novo.
backup_listar() {
    local raiz="$1/.dotfiles-backup"
    [[ -d $raiz ]] || return 0
    local d
    for d in "$raiz"/*/; do
        [[ -d $d ]] || continue
        d=${d%/}
        printf '%s\n' "${d##*/}"
    done | sort
}

# backup_mais_recente <home> — imprime o carimbo mais recente, ou nada.
backup_mais_recente() {
    backup_listar "$1" | tail -n 1
}
