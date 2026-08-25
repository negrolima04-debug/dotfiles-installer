#!/usr/bin/env bash
#
# install.sh — instalador idempotente de dotfiles, com backup e rollback.
#
# Filosofia: o instalador só escreve depois de já ter salvo tudo que vai tocar.
# Ele avalia o mundo inteiro primeiro, aborta se qualquer coisa estiver errada,
# faz o backup completo e só então modifica. Se o backup falhar, nada é feito.
#
# Uso resumido (detalhes em --ajuda):
#   ./install.sh                       # simulação (padrão)
#   ./install.sh --aplicar             # instala de verdade
#   ./install.sh --perfil trabalho --aplicar
#   ./install.sh --reverter            # desfaz o backup mais recente
#
set -o errexit
set -o nounset
set -o pipefail

VERSAO='1.0.0'

# --- localização do repositório --------------------------------------------
# readlink -f resolve o script mesmo quando chamado através de um symlink.
RAIZ=$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")

# shellcheck source=lib/comum.sh
source "$RAIZ/lib/comum.sh"
# shellcheck source=lib/manifesto.sh
source "$RAIZ/lib/manifesto.sh"
# shellcheck source=lib/backup.sh
source "$RAIZ/lib/backup.sh"
# shellcheck source=lib/ligar.sh
source "$RAIZ/lib/ligar.sh"
# shellcheck source=lib/reverter.sh
source "$RAIZ/lib/reverter.sh"

# --- padrões ---------------------------------------------------------------
MANIFESTO="$RAIZ/dotfiles.conf"
DESTINO_HOME=${HOME:-}
PERFIS=()
SIMULAR=1              # simulação é o padrão; --aplicar desliga
MODO_PEDIDO=''         # '' | simular | aplicar (o que o usuário pediu na linha)
ACAO='instalar'        # instalar | reverter | listar-backups | listar-perfis
CARIMBO_REVERTER=''
CARIMBO_FORCADO=''     # só para os testes: fixa o carimbo da sessão

ajuda() {
    cat <<'FIM'
install.sh — instalador idempotente de dotfiles, com backup e rollback.

USO
  ./install.sh [opções]

MODOS
  (nenhum)                Simula a instalação. É o padrão, de propósito:
                          nada é escrito até você pedir com --aplicar.
  --aplicar               Executa a instalação de verdade.
  --simular               Força a simulação (útil junto com --reverter).
  --reverter [CARIMBO]    Desfaz uma instalação: restaura os arquivos salvos e
                          remove o que o instalador criou. Sem CARIMBO, usa o
                          backup mais recente. Combine com --simular para ver
                          o que seria desfeito.
  --listar-backups        Mostra os carimbos de backup disponíveis.
  --listar-perfis         Mostra os perfis declarados no manifesto.

OPÇÕES
  --perfil NOME           Instala só as entradas do perfil NOME. Pode repetir.
                          Sem --perfil, instala tudo (equivale a --perfil '*').
  --manifesto ARQUIVO     Usa outro manifesto (padrão: ./dotfiles.conf).
  --destino DIR           Instala em DIR em vez de $HOME. Serve para testar
                          num HOME falso sem risco nenhum.
  --detalhado, -v         Mais mensagens.
  --silencioso, -q        Só erros.
  --ajuda, -h             Esta ajuda.
  --versao                Versão.

CÓDIGOS DE SAÍDA
  0  tudo certo (ou simulação concluída)
  1  erro de execução (manifesto inválido, dependência faltando, backup falhou…)
  2  erro de uso (opção desconhecida, argumento faltando)
FIM
}

# --- leitura das opções ----------------------------------------------------
while (( $# > 0 )); do
    case $1 in
        --aplicar)         MODO_PEDIDO='aplicar' ;;
        --simular)         MODO_PEDIDO='simular' ;;
        --reverter)
            ACAO='reverter'
            if (( $# > 1 )) && [[ $2 != -* ]]; then
                CARIMBO_REVERTER=$2; shift
            fi ;;
        --listar-backups)  ACAO='listar-backups' ;;
        --listar-perfis)   ACAO='listar-perfis' ;;
        --perfil)
            (( $# > 1 )) || { erro "--perfil exige um nome"; exit 2; }
            PERFIS+=("$2"); shift ;;
        --perfil=*)        PERFIS+=("${1#*=}") ;;
        --manifesto)
            (( $# > 1 )) || { erro "--manifesto exige um caminho"; exit 2; }
            MANIFESTO=$2; shift ;;
        --manifesto=*)     MANIFESTO=${1#*=} ;;
        --destino)
            (( $# > 1 )) || { erro "--destino exige um diretório"; exit 2; }
            DESTINO_HOME=$2; shift ;;
        --destino=*)       DESTINO_HOME=${1#*=} ;;
        --carimbo)         # não documentado: fixa o carimbo, usado nos testes
            (( $# > 1 )) || { erro "--carimbo exige um valor"; exit 2; }
            CARIMBO_FORCADO=$2; shift ;;
        --detalhado|-v)    DOTF_VERBOSIDADE=2 ;;
        --silencioso|-q)   DOTF_VERBOSIDADE=0 ;;
        --ajuda|-h)        ajuda; exit 0 ;;
        --versao)          printf 'install.sh %s\n' "$VERSAO"; exit 0 ;;
        --)                shift; break ;;
        -*)                erro "opção desconhecida: $1"; erro "use --ajuda"; exit 2 ;;
        *)                 erro "argumento inesperado: $1"; erro "use --ajuda"; exit 2 ;;
    esac
    shift
done

# Resolve o modo só depois de ler TUDO, para que a ordem das opções não importe:
#   - instalar  : simula, a não ser que venha --aplicar
#   - reverter  : age, a não ser que venha --simular (recuperação é explícita)
if [[ $ACAO == 'reverter' ]]; then
    [[ $MODO_PEDIDO == 'simular' ]] && SIMULAR=1 || SIMULAR=0
else
    [[ $MODO_PEDIDO == 'aplicar' ]] && SIMULAR=0 || SIMULAR=1
fi

[[ -n $DESTINO_HOME ]] || { erro "HOME não está definido e --destino não foi passado"; exit 2; }
if [[ ! -d $DESTINO_HOME ]]; then
    erro "diretório de destino não existe: $DESTINO_HOME"
    exit 1
fi
DESTINO_HOME=$(realpath -- "$DESTINO_HOME")

(( ${#PERFIS[@]} == 0 )) && PERFIS=('*')

# ---------------------------------------------------------------------------
# Ações auxiliares
# ---------------------------------------------------------------------------
if [[ $ACAO == 'listar-backups' ]]; then
    saida=$(backup_listar "$DESTINO_HOME")
    if [[ -z $saida ]]; then
        info "nenhum backup em $DESTINO_HOME/.dotfiles-backup"
    else
        printf '%s\n' "$saida"
    fi
    exit 0
fi

if [[ $ACAO == 'reverter' ]]; then
    if [[ -z $CARIMBO_REVERTER ]]; then
        CARIMBO_REVERTER=$(backup_mais_recente "$DESTINO_HOME")
        [[ -n $CARIMBO_REVERTER ]] || { erro "não há nenhum backup em $DESTINO_HOME/.dotfiles-backup"; exit 1; }
        info "usando o backup mais recente: $CARIMBO_REVERTER"
    fi
    reverter_sessao "$DESTINO_HOME" "$CARIMBO_REVERTER" "$SIMULAR" || exit 1
    exit 0
fi

# ---------------------------------------------------------------------------
# Leitura do manifesto
# ---------------------------------------------------------------------------
# Num clone recém-feito ainda não existe `dotfiles.conf` (ele é local, e está
# no .gitignore). Em vez de dar erro, o instalador cai no exemplo — assim
# `./install.sh` funciona já na primeira vez, em modo simulação.
if [[ ! -f $MANIFESTO && $MANIFESTO == "$RAIZ/dotfiles.conf" && -f "$RAIZ/dotfiles.conf.exemplo" ]]; then
    aviso "dotfiles.conf não existe; usando dotfiles.conf.exemplo"
    aviso "para personalizar: cp dotfiles.conf.exemplo dotfiles.conf"
    MANIFESTO="$RAIZ/dotfiles.conf.exemplo"
fi

manifesto_ler "$MANIFESTO" "$RAIZ" || exit 1

if [[ $ACAO == 'listar-perfis' ]]; then
    manifesto_perfis_disponiveis
    exit 0
fi

# ---------------------------------------------------------------------------
# Seleção por perfil
# ---------------------------------------------------------------------------
SEL_MODO=(); SEL_ORIGEM=(); SEL_DESTINO=(); SEL_LINHA=()
for (( i = 0; i < ${#MAN_MODO[@]}; i++ )); do
    if manifesto_perfil_casa "${MAN_PERFIS[i]}" "${PERFIS[@]}"; then
        SEL_MODO+=("${MAN_MODO[i]}")
        SEL_ORIGEM+=("${MAN_ORIGEM[i]}")
        SEL_DESTINO+=("${MAN_DESTINO[i]}")
        SEL_LINHA+=("${MAN_LINHA[i]}")
    fi
done

info "manifesto: $MANIFESTO"
info "destino:   $DESTINO_HOME"
info "perfis:    ${PERFIS[*]}"
info "entradas selecionadas: ${#SEL_MODO[@]} de ${#MAN_MODO[@]}"

if (( ${#SEL_MODO[@]} == 0 )); then
    aviso "nenhuma entrada casa com o(s) perfil(is) ${PERFIS[*]}; nada a fazer"
    exit 0
fi

# ---------------------------------------------------------------------------
# Dependências — todas as que faltam, de uma vez
# ---------------------------------------------------------------------------
zerar_dependencias
manifesto_registrar_dependencias "${PERFIS[@]}"
if ! conferir_dependencias; then
    erro "instale o que falta e rode de novo; nada foi modificado"
    exit 1
fi

# ---------------------------------------------------------------------------
# Segurança: todo destino tem que cair dentro do HOME de destino
# ---------------------------------------------------------------------------
ALVO_ABS=()
problemas=0
for (( i = 0; i < ${#SEL_MODO[@]}; i++ )); do
    if alvo=$(caminho_alvo_seguro "$DESTINO_HOME" "${SEL_DESTINO[i]}"); then
        ALVO_ABS+=("$alvo")
    else
        erro "linha ${SEL_LINHA[i]}: destino '${SEL_DESTINO[i]}' resolve para fora de $DESTINO_HOME — recusado"
        ALVO_ABS+=('')
        problemas=$((problemas + 1))
    fi
done
if (( problemas > 0 )); then
    erro "$problemas destino(s) fora do HOME; nada foi modificado"
    exit 1
fi

# ---------------------------------------------------------------------------
# Avaliação (o "plano") — nenhuma escrita acontece aqui
# ---------------------------------------------------------------------------
PLANO_ACAO=(); PLANO_DESC=()
falhas=0
# Destinos que uma entrada anterior do plano já vai criar. Importa para o modo
# `anexar`: dois trechos podem apontar para o mesmo arquivo, e o segundo tem de
# saber que o arquivo vai existir quando chegar a vez dele.
destinos_planejados=''
for (( i = 0; i < ${#SEL_MODO[@]}; i++ )); do
    origem_abs="$RAIZ/${SEL_ORIGEM[i]}"
    ja_planejado=0
    if [[ $destinos_planejados == *"|${SEL_DESTINO[i]}|"* ]]; then
        ja_planejado=1
    fi
    # Chamada direta (não `$(...)`): a avaliação devolve o resultado em
    # variáveis globais, e um subshell as jogaria fora.
    ligar_avaliar "${SEL_MODO[i]}" "$origem_abs" "$DESTINO_HOME" "${SEL_DESTINO[i]}" "$ja_planejado"
    if [[ $LIGAR_ACAO != nada && $LIGAR_ACAO != falha ]]; then
        destinos_planejados="${destinos_planejados}|${SEL_DESTINO[i]}|"
    fi
    PLANO_ACAO+=("$LIGAR_ACAO")
    PLANO_DESC+=("$LIGAR_DESCRICAO")
    if [[ $LIGAR_ACAO == falha ]]; then
        falhas=$((falhas + 1))
    fi
done

# ---------------------------------------------------------------------------
# Relatório do plano
# ---------------------------------------------------------------------------
n_nada=0; n_mudar=0; n_conflito=0
for (( i = 0; i < ${#PLANO_ACAO[@]}; i++ )); do
    acao=${PLANO_ACAO[i]}
    marca=''
    case $acao in
        nada)     marca="${C_CINZ}nada${C_ZERO}     "; n_nada=$((n_nada + 1)) ;;
        criar)    marca="${C_VERD}criar${C_ZERO}    "; n_mudar=$((n_mudar + 1)) ;;
        substituir) marca="${C_AMAR}substituir${C_ZERO}"; n_mudar=$((n_mudar + 1)) ;;
        conflito) marca="${C_AMAR}conflito${C_ZERO} "; n_mudar=$((n_mudar + 1)); n_conflito=$((n_conflito + 1)) ;;
        anexar-bloco)    marca="${C_VERD}anexar${C_ZERO}   "; n_mudar=$((n_mudar + 1)) ;;
        atualizar-bloco) marca="${C_AMAR}atualizar${C_ZERO}"; n_mudar=$((n_mudar + 1)) ;;
        falha)    marca="${C_VERM}FALHA${C_ZERO}    " ;;
    esac
    prefixo=''
    if (( SIMULAR )) && [[ $acao != nada ]]; then
        prefixo='[simulado] '
    fi
    msg "  ${prefixo}${marca} ${PLANO_DESC[i]}"
done

if (( falhas > 0 )); then
    erro "$falhas entrada(s) não podem ser aplicadas; nada foi modificado"
    exit 1
fi

if (( SIMULAR )); then
    info "simulação: $n_mudar mudança(s) seriam feitas, $n_nada já em ordem, $n_conflito conflito(s)"
    info "para aplicar de verdade: $0 --aplicar"
    exit 0
fi

if (( n_mudar == 0 )); then
    ok "nada a fazer: as $n_nada entrada(s) já estão no estado desejado"
    exit 0
fi

# ---------------------------------------------------------------------------
# FASE 1 — backup completo, ANTES de qualquer modificação
# ---------------------------------------------------------------------------
backup_iniciar "$DESTINO_HOME" ${CARIMBO_FORCADO:+"$CARIMBO_FORCADO"} || exit 1
info "backup em $DESTINO_HOME/.dotfiles-backup/$BACKUP_CARIMBO"

ja_salvos=''
for (( i = 0; i < ${#PLANO_ACAO[@]}; i++ )); do
    if [[ ${PLANO_ACAO[i]} == nada ]]; then continue; fi
    # Dois `anexar` podem escrever no mesmo arquivo. O backup do original é um
    # só: registrar de novo depois de aplicar o primeiro bloco guardaria um
    # "original" já modificado.
    if [[ $ja_salvos == *"|${SEL_DESTINO[i]}|"* ]]; then
        detalhe "backup de '${SEL_DESTINO[i]}' já registrado; não repito"
        continue
    fi
    ja_salvos="${ja_salvos}|${SEL_DESTINO[i]}|"
    if ! backup_registrar "$DESTINO_HOME" "${SEL_DESTINO[i]}" "${SEL_MODO[i]}"; then
        erro "o backup falhou em '${SEL_DESTINO[i]}'"
        backup_abortar
        erro "ABORTADO: nenhum arquivo foi modificado"
        exit 1
    fi
done
ok "backup concluído: $BACKUP_ITENS item(ns) em $BACKUP_CARIMBO"

# ---------------------------------------------------------------------------
# FASE 2 — aplicação
# ---------------------------------------------------------------------------
aplicados=0
erros_aplicacao=0
for (( i = 0; i < ${#PLANO_ACAO[@]}; i++ )); do
    acao=${PLANO_ACAO[i]}
    if [[ $acao == nada ]]; then continue; fi
    origem_abs="$RAIZ/${SEL_ORIGEM[i]}"
    if ligar_aplicar "${SEL_MODO[i]}" "$origem_abs" "$DESTINO_HOME" "${SEL_DESTINO[i]}" "$acao"; then
        msg "  ${C_VERD}feito${C_ZERO}    ${PLANO_DESC[i]}"
        aplicados=$((aplicados + 1))
    else
        erros_aplicacao=$((erros_aplicacao + 1))
    fi
done

if (( erros_aplicacao > 0 )); then
    erro "$erros_aplicacao falha(s) durante a aplicação"
    erro "desfaça com: $0 --reverter $BACKUP_CARIMBO"
    exit 1
fi

ok "instalação concluída: $aplicados alteração(ões), $n_nada já em ordem"
info "para desfazer: $0 --reverter $BACKUP_CARIMBO"
exit 0
