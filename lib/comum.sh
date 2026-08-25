#!/usr/bin/env bash
# lib/comum.sh — utilitários compartilhados: registro (log), cores, erros,
# verificação de dependências e manipulação segura de caminhos.
#
# Este arquivo é sempre carregado com `source`; nunca é executado direto.

# Evita carregar duas vezes (as libs se referenciam entre si).
[[ -n "${DOTF_COMUM_CARREGADO:-}" ]] && return 0
DOTF_COMUM_CARREGADO=1

# ---------------------------------------------------------------------------
# Cores — só quando a saída é um terminal e NO_COLOR não está definido.
# ---------------------------------------------------------------------------
if [[ -t 2 && -z "${NO_COLOR:-}" ]]; then
    C_VERM=$'\033[31m'; C_VERD=$'\033[32m'; C_AMAR=$'\033[33m'
    C_AZUL=$'\033[34m'; C_CINZ=$'\033[90m'; C_NEG=$'\033[1m'; C_ZERO=$'\033[0m'
else
    C_VERM=''; C_VERD=''; C_AMAR=''; C_AZUL=''; C_CINZ=''; C_NEG=''; C_ZERO=''
fi

# Nível de verbosidade: 0 = silencioso, 1 = normal, 2 = detalhado.
: "${DOTF_VERBOSIDADE:=1}"

# ---------------------------------------------------------------------------
# Registro
# ---------------------------------------------------------------------------
msg()      { (( DOTF_VERBOSIDADE >= 1 )) && printf '%s\n' "$*" >&2; return 0; }
info()     { (( DOTF_VERBOSIDADE >= 1 )) && printf '%s[info]%s %s\n'  "$C_AZUL" "$C_ZERO" "$*" >&2; return 0; }
ok()       { (( DOTF_VERBOSIDADE >= 1 )) && printf '%s[ok]%s   %s\n'    "$C_VERD" "$C_ZERO" "$*" >&2; return 0; }
aviso()    { (( DOTF_VERBOSIDADE >= 1 )) && printf '%s[aviso]%s %s\n' "$C_AMAR" "$C_ZERO" "$*" >&2; return 0; }
erro()     { printf '%s[erro]%s %s\n' "$C_VERM" "$C_ZERO" "$*" >&2; return 0; }
detalhe()  { (( DOTF_VERBOSIDADE >= 2 )) && printf '%s[..]%s   %s\n' "$C_CINZ" "$C_ZERO" "$*" >&2; return 0; }

# morrer <mensagem...> — imprime erro e encerra com código 1.
morrer() {
    erro "$*"
    exit 1
}

# ---------------------------------------------------------------------------
# Dependências
# ---------------------------------------------------------------------------
# Comandos faltando acumulados por `exigir_comando`.
DOTF_COMANDOS_FALTANDO=()

# exigir_comando <comando> [motivo]
# Não aborta: acumula o que falta para que `conferir_dependencias` relate
# TODOS os comandos ausentes de uma vez. Retorna 0 se existe, 1 se falta.
exigir_comando() {
    local cmd=$1 motivo=${2:-}
    if command -v -- "$cmd" >/dev/null 2>&1; then
        detalhe "dependência satisfeita: $cmd"
        return 0
    fi
    local reg=$cmd
    [[ -n $motivo ]] && reg="$cmd (necessário para: $motivo)"
    # Não duplica.
    local j
    for j in ${DOTF_COMANDOS_FALTANDO+"${DOTF_COMANDOS_FALTANDO[@]}"}; do
        [[ $j == "$reg" ]] && return 1
    done
    DOTF_COMANDOS_FALTANDO+=("$reg")
    return 1
}

# conferir_dependencias — retorna 1 e lista tudo que falta.
conferir_dependencias() {
    local n=${#DOTF_COMANDOS_FALTANDO[@]}
    (( n == 0 )) && return 0
    erro "faltam $n comando(s) exigido(s) pelo manifesto:"
    local c
    for c in "${DOTF_COMANDOS_FALTANDO[@]}"; do
        erro "  - $c"
    done
    return 1
}

# zerar_dependencias — usado pelos testes e entre execuções.
zerar_dependencias() { DOTF_COMANDOS_FALTANDO=(); }

# ---------------------------------------------------------------------------
# Caminhos
# ---------------------------------------------------------------------------
# caminho_absoluto <caminho> — canoniza sem exigir que exista (GNU realpath -m).
caminho_absoluto() {
    realpath -m -- "$1"
}

# caminho_dentro_de <caminho> <raiz>
# Verdadeiro se <caminho> está sob <raiz> (ou é a própria raiz seria falso:
# exigimos que esteja ESTRITAMENTE dentro). Comparação feita sobre caminhos
# canonizados, então `..` e symlinks intermediários não escapam.
caminho_dentro_de() {
    local alvo raiz
    alvo=$(caminho_absoluto "$1") || return 1
    raiz=$(caminho_absoluto "$2") || return 1
    [[ $alvo == "$raiz" ]] && return 1
    [[ $alvo == "$raiz"/* ]]
}

# caminho_alvo_seguro <home> <destino_relativo>
# Canoniza o destino resolvendo symlinks apenas dos diretórios intermediários,
# NUNCA do último componente. Isso importa: se `~/.bashrc` já é um link para
# `/etc/skel/bashrc`, seguir o último componente daria um caminho fora do HOME
# e o instalador recusaria substituir um link que ele tem todo o direito de
# substituir. Resolver os intermediários, por outro lado, é obrigatório — é
# assim que se pega um `~/.config` que virou link para `/etc`.
# Imprime o caminho resolvido. Retorna 1 se ele cair fora do HOME.
caminho_alvo_seguro() {
    local home=$1 rel=$2
    local pai base pai_canon alvo home_canon
    pai=$(dirname -- "$home/$rel")
    base=$(basename -- "$rel")
    pai_canon=$(realpath -m -- "$pai") || return 1
    alvo="$pai_canon/$base"
    home_canon=$(realpath -m -- "$home") || return 1
    [[ $alvo == "$home_canon" ]] && return 1
    [[ $alvo == "$home_canon"/* ]] || return 1
    printf '%s' "$alvo"
}

# hash_arquivo <caminho> — sha256 do conteúdo, ou vazio se não for arquivo comum.
hash_arquivo() {
    [[ -f $1 && ! -L $1 ]] || { printf ''; return 1; }
    local h
    h=$(sha256sum -- "$1") || return 1
    printf '%s' "${h%% *}"
}

# tipo_de_caminho <caminho> — imprime: ausente | symlink | arquivo | diretorio | outro
tipo_de_caminho() {
    if [[ -L $1 ]]; then printf 'symlink'
    elif [[ ! -e $1 ]]; then printf 'ausente'
    elif [[ -d $1 ]]; then printf 'diretorio'
    elif [[ -f $1 ]]; then printf 'arquivo'
    else printf 'outro'
    fi
}

# escapar_regex <texto> — escapa metacaracteres para uso em grep -E/sed.
escapar_regex() {
    printf '%s' "$1" | sed -e 's/[][\.*^$(){}?+|/\\]/\\&/g'
}

# carimbo_de_tempo — identificador de sessão de backup: AAAAMMDD-HHMMSS.
# Em UTC para não depender do fuso da máquina.
carimbo_de_tempo() {
    date -u +%Y%m%d-%H%M%S
}
