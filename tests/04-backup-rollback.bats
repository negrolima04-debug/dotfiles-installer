#!/usr/bin/env bats
# Backup antes de tocar em qualquer coisa, e rollback byte a byte.

load ajuda

setup() {
    criar_lar
}

teardown() {
    limpar_lar
}

# ---------------------------------------------------------------------------
# Backup
# ---------------------------------------------------------------------------
@test "backup: o original vai para .dotfiles-backup/<carimbo>/ preservando a estrutura" {
    mkdir -p "$LAR/.config/app"
    printf 'configuração original\n' > "$LAR/.config/app/conf.ini"
    man=$(escrever_manifesto 'copia  arquivos/.editorconfig-exemplo  .config/app/conf.ini  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    guardado=$(find "$LAR/.dotfiles-backup" -path '*/arquivos/.config/app/conf.ini')
    [ -f "$guardado" ]
    [ "$(cat "$guardado")" = 'configuração original' ]
}

@test "backup: preserva modo e mtime do arquivo original" {
    printf 'segredo\n' > "$LAR/.netrc"
    chmod 600 "$LAR/.netrc"
    touch -d '2020-01-02 03:04:05' "$LAR/.netrc"
    modo_antes=$(stat -c '%a' "$LAR/.netrc")
    mtime_antes=$(stat -c '%Y' "$LAR/.netrc")

    man=$(escrever_manifesto 'copia  arquivos/.editorconfig-exemplo  .netrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    guardado=$(find "$LAR/.dotfiles-backup" -path '*/arquivos/.netrc')
    [ "$(stat -c '%a' "$guardado")" = "$modo_antes" ]
    [ "$(stat -c '%Y' "$guardado")" = "$mtime_antes" ]
}

@test "backup: acontece ANTES da primeira modificação" {
    # Se o backup fosse feito arquivo a arquivo intercalado com a escrita, o
    # backup do segundo arquivo poderia sair já modificado. Aqui os dois
    # originais têm que estar íntegros no backup.
    printf 'original A\n' > "$LAR/.a"
    printf 'original B\n' > "$LAR/.b"
    man=$(escrever_manifesto \
        'copia  arquivos/.editorconfig-exemplo     .a  *' \
        'copia  arquivos/.gitignore-global-exemplo .b  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    ses=$(find "$LAR/.dotfiles-backup" -mindepth 1 -maxdepth 1 -type d)
    [ "$(cat "$ses/arquivos/.a")" = 'original A' ]
    [ "$(cat "$ses/arquivos/.b")" = 'original B' ]
}

@test "backup: o índice registra 'ausente' para o que ainda não existia" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    ses=$(find "$LAR/.dotfiles-backup" -mindepth 1 -maxdepth 1 -type d)
    grep -q $'^ausente\t\.vimrc\t' "$ses/indice.tsv"
}

@test "backup: symlink pré-existente é registrado com o alvo original" {
    ln -s /etc/hostname "$LAR/.vimrc"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    ses=$(find "$LAR/.dotfiles-backup" -mindepth 1 -maxdepth 1 -type d)
    grep -q $'^symlink\t\.vimrc\t/etc/hostname\t' "$ses/indice.tsv"
}

@test "backup: se o backup falha, NADA é instalado" {
    printf 'original\n' > "$LAR/.alvo"
    man=$(escrever_manifesto 'copia  arquivos/.editorconfig-exemplo  .alvo  *')
    # Ocupa o diretório de backup com um arquivo comum: mkdir -p vai falhar.
    printf 'nao sou um diretorio\n' > "$LAR/.dotfiles-backup"
    antes=$(cat "$LAR/.alvo")

    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 1 ]
    [[ $output == *"ABORTADO"* ]] || [[ $output == *"backup"* ]]
    [ "$(cat "$LAR/.alvo")" = "$antes" ]
}

@test "backup: --listar-backups mostra os carimbos" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar --carimbo 20200101-000000
    rodar_instalador --listar-backups
    [ "$status" -eq 0 ]
    [[ $output == *"20200101-000000"* ]]
}

@test "backup: dois 'anexar' no mesmo destino guardam UM único original" {
    printf 'original do usuário\n' > "$LAR/.perfil"
    man=$(escrever_manifesto \
        'anexar  arquivos/trecho-comum.sh     .perfil  *' \
        'anexar  arquivos/trecho-trabalho.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    ses=$(find "$LAR/.dotfiles-backup" -mindepth 1 -maxdepth 1 -type d)
    [ "$(grep -c $'\t\.perfil\t' "$ses/indice.tsv")" -eq 1 ]
    [ "$(cat "$ses/arquivos/.perfil")" = 'original do usuário' ]
}

# ---------------------------------------------------------------------------
# Rollback
# ---------------------------------------------------------------------------
@test "rollback: instalar e reverter devolve o HOME byte a byte ao original" {
    # Um HOME com cara de usado.
    mkdir -p "$LAR/.config/nvim"
    printf '# bashrc de dez anos\nexport PS1="> "\n' > "$LAR/.bashrc"
    printf '[user]\n\tname = Fulano\n' > "$LAR/.gitconfig"
    printf 'set number\n' > "$LAR/.vimrc"
    printf 'meu perfil\n' > "$LAR/.bashrc.local"
    printf 'algo\n' > "$LAR/.config/nvim/init.vim"
    chmod 600 "$LAR/.gitconfig"
    touch -d '2019-05-04 03:02:01' "$LAR/.bashrc"

    original=$(instantaneo_com_mtime "$LAR")

    man=$(escrever_manifesto \
        'symlink  arquivos/.bashrc-exemplo     .bashrc        *' \
        'symlink  arquivos/.vimrc-exemplo      .vimrc         *' \
        'copia    arquivos/.gitconfig-exemplo  .gitconfig     *' \
        'anexar   arquivos/trecho-comum.sh     .bashrc.local  *')

    rodar_instalador --manifesto "$man" --aplicar
    [ "$status" -eq 0 ]
    [ "$(instantaneo_com_mtime "$LAR")" != "$original" ]   # de fato mudou algo

    rodar_instalador --reverter
    [ "$status" -eq 0 ]

    final=$(instantaneo_com_mtime "$LAR")
    if [ "$original" != "$final" ]; then
        printf 'ROLLBACK NÃO RESTAUROU O ESTADO ORIGINAL:\n' >&2
        diff <(printf '%s\n' "$original") <(printf '%s\n' "$final") >&2 || true
        return 1
    fi
}

@test "rollback: o conteúdo dos arquivos volta idêntico, byte a byte" {
    printf 'linha 1\nlinha 2 com acento: ação\nlinha 3\n' > "$LAR/.bashrc"
    cp "$LAR/.bashrc" "$BATS_TEST_TMPDIR/referencia"
    man=$(escrever_manifesto 'symlink  arquivos/.bashrc-exemplo  .bashrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    rodar_instalador --reverter
    cmp "$LAR/.bashrc" "$BATS_TEST_TMPDIR/referencia"
}

@test "rollback: remove os symlinks que o instalador criou" {
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo   .vimrc   *' \
        'symlink  arquivos/.bashrc-exemplo  .bashrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ -L "$LAR/.vimrc" ]
    rodar_instalador --reverter
    [ ! -e "$LAR/.vimrc" ]
    [ ! -L "$LAR/.vimrc" ]
    [ ! -e "$LAR/.bashrc" ]
}

@test "rollback: remove o bloco anexado e devolve o arquivo original" {
    printf 'só as minhas linhas\ne mais uma\n' > "$LAR/.perfil"
    cp "$LAR/.perfil" "$BATS_TEST_TMPDIR/referencia"
    man=$(escrever_manifesto 'anexar  arquivos/trecho-comum.sh  .perfil  *')
    rodar_instalador --manifesto "$man" --aplicar
    grep -q 'dotfiles-installer' "$LAR/.perfil"
    rodar_instalador --reverter
    cmp "$LAR/.perfil" "$BATS_TEST_TMPDIR/referencia"
    run grep -c 'dotfiles-installer' "$LAR/.perfil"
    [ "$status" -ne 0 ]
}

@test "rollback: restaura um symlink pré-existente apontando para onde apontava" {
    printf 'alvo antigo\n' > "$LAR/.vimrc-antigo"
    ln -s "$LAR/.vimrc-antigo" "$LAR/.vimrc"
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    [ "$(readlink "$LAR/.vimrc")" = "$RAIZ_REPO/arquivos/.vimrc-exemplo" ]
    rodar_instalador --reverter
    [ -L "$LAR/.vimrc" ]
    [ "$(readlink "$LAR/.vimrc")" = "$LAR/.vimrc-antigo" ]
}

@test "rollback: --reverter sem carimbo usa o backup mais recente" {
    man1=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man1" --aplicar --carimbo 20200101-000000
    man2="$BATS_TEST_TMPDIR/m2.conf"
    printf '%s\n' 'symlink  arquivos/.bashrc-exemplo  .bashrc  *' > "$man2"
    rodar_instalador --manifesto "$man2" --aplicar --carimbo 20240101-000000

    rodar_instalador --reverter
    [ "$status" -eq 0 ]
    [[ $output == *"20240101-000000"* ]]
    [ ! -e "$LAR/.bashrc" ]     # a última instalação foi desfeita
    [ -L "$LAR/.vimrc" ]        # a primeira continua de pé
}

@test "rollback: --reverter aceita um carimbo específico" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar --carimbo 20200101-000000
    rodar_instalador --reverter 20200101-000000
    [ "$status" -eq 0 ]
    [ ! -e "$LAR/.vimrc" ]
}

@test "rollback: carimbo que não existe é erro, sem mexer em nada" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    antes=$(instantaneo "$LAR")
    rodar_instalador --reverter 19700101-000000
    [ "$status" -eq 1 ]
    [[ $output == *"não encontrada"* ]]
    [ "$(instantaneo "$LAR")" = "$antes" ]
}

@test "rollback: sem nenhum backup, avisa e sai com erro" {
    rodar_instalador --reverter
    [ "$status" -eq 1 ]
    [[ $output == *"não há nenhum backup"* ]]
}

@test "rollback: --reverter --simular não altera nada" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    antes=$(instantaneo "$LAR")
    rodar_instalador --reverter --simular
    [ "$status" -eq 0 ]
    [[ $output == *"[simulado]"* ]]
    [ "$(instantaneo "$LAR")" = "$antes" ]
}

@test "rollback: --simular antes de --reverter também simula (ordem não importa)" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar
    antes=$(instantaneo "$LAR")
    rodar_instalador --simular --reverter
    [ "$status" -eq 0 ]
    [ "$(instantaneo "$LAR")" = "$antes" ]
}

@test "rollback: uma reversão bem-sucedida descarta a sessão de backup" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man" --aplicar --carimbo 20200101-000000
    [ -d "$LAR/.dotfiles-backup/20200101-000000" ]
    rodar_instalador --reverter 20200101-000000
    [ ! -d "$LAR/.dotfiles-backup/20200101-000000" ]
    # E o diretório raiz some junto, deixando o HOME como estava.
    [ ! -e "$LAR/.dotfiles-backup" ]
}

@test "rollback: ciclo instalar -> reverter -> instalar -> reverter é estável" {
    printf 'meu original\n' > "$LAR/.bashrc"
    original=$(instantaneo_com_mtime "$LAR")
    man=$(escrever_manifesto 'symlink  arquivos/.bashrc-exemplo  .bashrc  *')
    for _ in 1 2; do
        rodar_instalador --manifesto "$man" --aplicar
        [ "$status" -eq 0 ]
        rodar_instalador --reverter
        [ "$status" -eq 0 ]
        [ "$(instantaneo_com_mtime "$LAR")" = "$original" ]
    done
}
