#!/usr/bin/env bats
# Leitura e validação do manifesto. Nada aqui deve escrever no HOME.

load ajuda

setup() {
    criar_lar
}

teardown() {
    limpar_lar
}

@test "manifesto: o exemplo distribuído é válido e simula sem erro" {
    rodar_instalador --manifesto "$RAIZ_REPO/dotfiles.conf.exemplo"
    [ "$status" -eq 0 ]
    [[ $output == *"simulação:"* ]]
}

@test "manifesto: arquivo inexistente é erro claro" {
    rodar_instalador --manifesto "$LAR/nao-existe.conf"
    [ "$status" -eq 1 ]
    [[ $output == *"manifesto não encontrado"* ]]
}

@test "manifesto: comentários e linhas em branco são ignorados" {
    man=$(escrever_manifesto \
        '# comentário no início' \
        '' \
        '   ' \
        'symlink  arquivos/.vimrc-exemplo  .vimrc  *   # comentário no fim' \
        '')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 0 ]
    [[ $output == *"entradas selecionadas: 1 de 1"* ]]
}

@test "manifesto: modo desconhecido é recusado" {
    man=$(escrever_manifesto 'linkar  arquivos/.vimrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *"modo desconhecido 'linkar'"* ]]
}

@test "manifesto: número errado de campos é recusado com o número da linha" {
    man=$(escrever_manifesto \
        '# linha 1' \
        'symlink  arquivos/.vimrc-exemplo  .vimrc')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *":2:"* ]]
    [[ $output == *"precisa de 3 campos"* ]]
}

@test "manifesto: origem que não existe no repositório é recusada" {
    man=$(escrever_manifesto 'symlink  arquivos/nunca-existiu  .qualquer  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *"origem não existe no repositório"* ]]
}

@test "manifesto: origem absoluta é recusada" {
    man=$(escrever_manifesto 'symlink  /etc/hostname  .hostname  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *"origem deve ser relativa"* ]]
}

@test "manifesto: destino com til é recusado com dica" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  ~/.vimrc  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *"não use '~' no destino"* ]]
}

@test "manifesto: lista de perfis malformada é recusada" {
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  base,,dev')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *"lista de perfis malformada"* ]]
}

@test "manifesto: destino repetido entre duas entradas é recusado" {
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo   .vimrc  *' \
        'copia    arquivos/.bashrc-exemplo  .vimrc  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *"aparece duas vezes"* ]]
}

@test "manifesto: dois 'anexar' no mesmo destino são permitidos" {
    man=$(escrever_manifesto \
        'anexar  arquivos/trecho-comum.sh     .perfil  *' \
        'anexar  arquivos/trecho-trabalho.sh  .perfil  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 0 ]
    [[ $output == *"entradas selecionadas: 2 de 2"* ]]
}

@test "manifesto: 'anexar' com origem que é diretório é recusado" {
    man=$(escrever_manifesto 'anexar  arquivos  .perfil  *')
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 1 ]
    [[ $output == *"exige que a origem seja um arquivo"* ]]
}

@test "manifesto: o perfil '*' não é expandido como glob de arquivos" {
    # Regressão: `campos=(\$linha)` fazia expansão de nome de arquivo e o
    # perfil `*` virava a lista do diretório atual.
    man=$(escrever_manifesto 'symlink  arquivos/.vimrc-exemplo  .vimrc  *')
    cd "$RAIZ_REPO"
    rodar_instalador --manifesto "$man"
    [ "$status" -eq 0 ]
    [[ $output == *"entradas selecionadas: 1 de 1"* ]]
}

@test "manifesto: --listar-perfis mostra os perfis declarados" {
    man=$(escrever_manifesto \
        'symlink  arquivos/.vimrc-exemplo   .vimrc     base,dev' \
        'copia    arquivos/.bashrc-exemplo  .bashrc    trabalho' \
        'exigir   git                                  *')
    rodar_instalador --manifesto "$man" --listar-perfis
    [ "$status" -eq 0 ]
    [[ $output == *"base"* ]]
    [[ $output == *"dev"* ]]
    [[ $output == *"trabalho"* ]]
}
