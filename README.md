# dotfiles-installer

Instalador de dotfiles em Bash: **idempotente**, com **backup antes de tocar em
qualquer coisa** e **rollback** que devolve o `HOME` byte a byte.

Instalador de dotfiles é onde as pessoas perdem o `.bashrc` de dez anos. Quase
sempre por dois motivos:

1. **O instalador escreve antes de salvar.** Ele cria o symlink e *depois*
   pensa em backup — ou faz backup arquivo a arquivo, intercalado com a
   escrita, de modo que o "original" do terceiro arquivo já sai modificado.
2. **O append duplica.** O instalador faz `cat trecho >> ~/.bashrc`. Na segunda
   execução o trecho aparece duas vezes; na décima, dez. Ninguém percebe até o
   shell demorar dois segundos para abrir.

Este projeto resolve os dois. Ele avalia o mundo inteiro primeiro, aborta se
qualquer entrada estiver errada, **copia todos os originais numa só rodada** e
só então modifica alguma coisa. Se o backup falhar no meio, nada é instalado.
E o modo *append* delimita o trecho com marcadores, então reexecutar
**substitui o bloco no lugar** em vez de acrescentar um segundo.

---

## O que tem aqui

| Arquivo | O que faz |
| --- | --- |
| `install.sh` | O executável. Lê as opções, monta o plano, confere dependências e segurança, faz o backup e só então aplica. Também é a porta de entrada do `--reverter`. |
| `lib/comum.sh` | Registro colorido, `morrer`, `exigir_comando` (acumula o que falta em vez de abortar no primeiro), `hash_arquivo`, `tipo_de_caminho` e **`caminho_alvo_seguro`** — a função que decide se um destino cai dentro do `HOME`. |
| `lib/manifesto.sh` | Leitura e validação de `dotfiles.conf`. Cada linha inválida vira erro com número de linha; nenhuma é silenciosamente ignorada. Também casa perfis. |
| `lib/backup.sh` | A sessão de backup: `.dotfiles-backup/<carimbo>/arquivos/…` mais um `indice.tsv` que o rollback sabe ler. Criação **preguiçosa**: uma execução sem mudanças não deixa rastro. |
| `lib/ligar.sh` | Os três modos (`symlink`, `copia`, `anexar`), cada um dividido em `avaliar` (decide, não escreve) e `aplicar` (escreve). É essa separação que torna `--simular` honesto. |
| `lib/reverter.sh` | Desfaz uma sessão, do último item para o primeiro, reconferindo o hash de cada arquivo restaurado. |
| `dotfiles.conf.exemplo` | O manifesto comentado por inteiro. |
| `arquivos/` | Dotfiles de exemplo prontos para usar: `.bashrc`, `.gitconfig`, `.vimrc`, `.editorconfig`, `.gitignore_global` e dois trechos para o modo `anexar`. |
| `tests/` | 92 casos em `bats`, incluindo idempotência por comparação de estado completo e rollback byte a byte. |

---

## Instalação

Não há o que instalar: é um script Bash e cinco bibliotecas.

```bash
git clone https://github.com/negrolima04-debug/dotfiles-installer.git
cd dotfiles-installer
cp dotfiles.conf.exemplo dotfiles.conf   # e edite ao seu gosto
./install.sh                             # simula (padrão)
./install.sh --aplicar                   # instala
```

Requisitos: **Bash 4+** (desenvolvido e testado em 5.2.21) e coreutils **GNU**.
Veja [Portabilidade](#portabilidade) antes de rodar em macOS ou BSD.

Sem `dotfiles.conf`, o instalador cai no `dotfiles.conf.exemplo` e avisa — então
`./install.sh` funciona já no primeiro minuto depois do clone, em simulação.

### As opções

```
MODOS
  (nenhum)                Simula a instalação. É o padrão, de propósito.
  --aplicar               Executa a instalação de verdade.
  --simular               Força a simulação (útil junto com --reverter).
  --reverter [CARIMBO]    Desfaz uma instalação. Sem CARIMBO, usa o mais recente.
  --listar-backups        Mostra os carimbos de backup disponíveis.
  --listar-perfis         Mostra os perfis declarados no manifesto.

OPÇÕES
  --perfil NOME           Instala só as entradas do perfil NOME. Pode repetir.
  --manifesto ARQUIVO     Usa outro manifesto (padrão: ./dotfiles.conf).
  --destino DIR           Instala em DIR em vez de $HOME.
  --detalhado, -v         Mais mensagens.
  --silencioso, -q        Só erros.
```

Códigos de saída: `0` tudo certo, `1` erro de execução, `2` erro de uso.

Note a assimetria proposital: **instalar simula por padrão**, mas
**`--reverter` age por padrão**. Instalar é a operação que estraga a
configuração de alguém; reverter é a que conserta. Para ver o rollback antes,
`--reverter --simular` (em qualquer ordem).

---

## O manifesto

`dotfiles.conf` é declarativo: uma diretiva por linha, campos separados por
espaços em branco. Linhas vazias e tudo depois de `#` são ignorados.

```
<modo>   <origem>   <destino>   <perfis>
exigir   <comando>  <perfis>
```

- **`modo`** — `symlink`, `copia` ou `anexar`.
- **`origem`** — caminho relativo à raiz do repositório. Precisa existir.
- **`destino`** — caminho relativo ao `HOME`. Nunca absoluto, nunca com `..`,
  nunca com `~`.
- **`perfis`** — lista separada por vírgulas, **sem espaços**. `*` casa com
  qualquer perfil.

Nomes de arquivo com espaço não são suportados: o parser **recusa a linha** com
uma mensagem explicando, em vez de adivinhar onde um campo termina.

### Os três modos

| Modo | Quando usar | O que acontece ao reexecutar |
| --- | --- | --- |
| `symlink` | Configuração versionada que você quer editar no `HOME` e ver o diff no repositório. | Se o link já aponta para o alvo certo, **nada a fazer**. Se aponta para outro lugar, **conflito** (relatado, e resolvido com backup). |
| `copia` | Arquivos que recebem conteúdo específico da máquina — nome, e-mail, tokens — e não devem voltar para o repositório. | Compara o `sha256`. Idêntico, **não reescreve** (o `mtime` fica intacto). |
| `anexar` | Um trecho que precisa conviver com conteúdo que já existe no arquivo do usuário. | Reconhece o bloco pelos **marcadores** e o substitui **no lugar**. Nunca duplica. |

### O arquivo comentado

```conf
# ---------------------------------------------------------------------------
# DEPENDÊNCIAS
# ---------------------------------------------------------------------------
# `exigir` declara comandos que precisam existir antes de instalar. O
# instalador confere TODOS e lista de uma vez os que faltam, em vez de abortar
# no primeiro.

exigir   git         *
exigir   vim         dev,trabalho
exigir   awk         *

# ---------------------------------------------------------------------------
# ARQUIVOS
# ---------------------------------------------------------------------------
# modo      origem                             destino             perfis

# O shell interativo: link, para editar no HOME e versionar direto.
symlink   arquivos/.bashrc-exemplo             .bashrc             *

# O vimrc segue o mesmo raciocínio, mas só em máquinas de desenvolvimento.
symlink   arquivos/.vimrc-exemplo              .vimrc              base,dev,trabalho

# O gitconfig é CÓPIA: guarda nome e e-mail, que mudam de máquina para máquina.
copia     arquivos/.gitconfig-exemplo          .gitconfig          *

# Lista global de ignorados, referenciada por core.excludesfile.
copia     arquivos/.gitignore-global-exemplo   .gitignore_global   *

# Padrões de formatação, só onde se escreve código.
copia     arquivos/.editorconfig-exemplo       .editorconfig       dev,trabalho

# Trechos anexados: os dois vão para o MESMO arquivo, cada um com seu bloco.
# Reexecutar atualiza cada bloco no lugar, sem duplicar nenhum dos dois.
anexar    arquivos/trecho-comum.sh             .bashrc.local       *
anexar    arquivos/trecho-trabalho.sh          .bashrc.local       trabalho
```

O arquivo completo, com todos os comentários e os exemplos do que o instalador
recusa, está em [`dotfiles.conf.exemplo`](dotfiles.conf.exemplo).

### Perfis

`--perfil trabalho` instala só o subconjunto correspondente. Um arquivo pode
pertencer a vários perfis (`base,dev,trabalho`), e `--perfil` pode ser repetido
para somar subconjuntos. Sem `--perfil`, tudo é instalado.

```
$ ./install.sh --listar-perfis
base
dev
trabalho
```

---

## Exemplo de uso

Todas as saídas abaixo foram **executadas de verdade**, num `HOME` falso em
diretório temporário. Os caminhos foram encurtados para `/home/voce` e
`/home/voce/dotfiles` para caber na página; o resto é literal.

O `HOME` de partida tem um `.bashrc.local` com ajustes pessoais e um
`.gitconfig` já preenchido — exatamente o que um instalador descuidado destrói.

### 1. Simulação (o padrão)

```
$ ./install.sh --perfil base
[info] manifesto: dotfiles.conf.exemplo
[info] destino:   /home/voce
[info] perfis:    base
[info] entradas selecionadas: 5 de 7
  [simulado] criar     criar symlink .bashrc -> /home/voce/dotfiles/arquivos/.bashrc-exemplo
  [simulado] criar     criar symlink .vimrc -> /home/voce/dotfiles/arquivos/.vimrc-exemplo
  [simulado] substituir substituir .gitconfig pela cópia de /home/voce/dotfiles/arquivos/.gitconfig-exemplo (conteúdo diferente)
  [simulado] criar     copiar /home/voce/dotfiles/arquivos/.gitignore-global-exemplo -> .gitignore_global
  [simulado] anexar    acrescentar o bloco 'trecho-comum.sh' ao fim de .bashrc.local
[info] simulação: 5 mudança(s) seriam feitas, 0 já em ordem, 0 conflito(s)
[info] para aplicar de verdade: ./install.sh --aplicar
```

Cinco de sete entradas: `.editorconfig` e `trecho-trabalho.sh` só existem nos
perfis `dev`/`trabalho`. Nada foi escrito.

### 2. Instalação

```
$ ./install.sh --perfil base --aplicar
[info] manifesto: dotfiles.conf.exemplo
[info] destino:   /home/voce
[info] perfis:    base
[info] entradas selecionadas: 5 de 7
  criar     criar symlink .bashrc -> /home/voce/dotfiles/arquivos/.bashrc-exemplo
  criar     criar symlink .vimrc -> /home/voce/dotfiles/arquivos/.vimrc-exemplo
  substituir substituir .gitconfig pela cópia de /home/voce/dotfiles/arquivos/.gitconfig-exemplo (conteúdo diferente)
  criar     copiar /home/voce/dotfiles/arquivos/.gitignore-global-exemplo -> .gitignore_global
  anexar    acrescentar o bloco 'trecho-comum.sh' ao fim de .bashrc.local
[info] backup em /home/voce/.dotfiles-backup/20260825-054235
[ok]   backup concluído: 5 item(ns) em 20260825-054235
  feito    criar symlink .bashrc -> /home/voce/dotfiles/arquivos/.bashrc-exemplo
  feito    criar symlink .vimrc -> /home/voce/dotfiles/arquivos/.vimrc-exemplo
  feito    substituir .gitconfig pela cópia de /home/voce/dotfiles/arquivos/.gitconfig-exemplo (conteúdo diferente)
  feito    copiar /home/voce/dotfiles/arquivos/.gitignore-global-exemplo -> .gitignore_global
  feito    acrescentar o bloco 'trecho-comum.sh' ao fim de .bashrc.local
[ok]   instalação concluída: 5 alteração(ões), 0 já em ordem
[info] para desfazer: ./install.sh --reverter 20260825-054235
```

Repare na ordem: **o bloco `backup concluído` vem inteiro antes do primeiro
`feito`**. Não é cosmético — é a garantia de que o backup de cada arquivo foi
tirado do original, e não de uma versão já alterada por uma entrada anterior.

### 3. Segunda execução: nada mudou

```
$ ./install.sh --perfil base --aplicar     # segunda vez, nada mudou
[info] manifesto: dotfiles.conf.exemplo
[info] destino:   /home/voce
[info] perfis:    base
[info] entradas selecionadas: 5 de 7
  nada      symlink .bashrc já aponta para /home/voce/dotfiles/arquivos/.bashrc-exemplo
  nada      symlink .vimrc já aponta para /home/voce/dotfiles/arquivos/.vimrc-exemplo
  nada      cópia .gitconfig já está idêntica à origem
  nada      cópia .gitignore_global já está idêntica à origem
  nada      bloco 'trecho-comum.sh' já está atualizado em .bashrc.local
[ok]   nada a fazer: as 5 entrada(s) já estão no estado desejado
```

Nenhuma escrita, nenhuma sessão de backup nova, nenhum `mtime` alterado. O
instalador diz, entrada por entrada, **por que** não há o que fazer.

### 4. Reversão

```
$ ./install.sh --reverter
[info] usando o backup mais recente: 20260825-054235
[info] revertendo a sessão 20260825-054235 (5 item(ns))
  restaurado .bashrc.local
  removido  .gitignore_global
  restaurado .gitconfig
  removido  .vimrc
  removido  .bashrc
[ok]   reversão concluída: 2 restaurado(s), 3 removido(s)
```

E o `HOME` volta ao que era — inclusive o `.gitconfig` que já existia e o
`.bashrc.local` com o ajuste pessoal, sem o bloco anexado:

```
$ ls -A ~
.bashrc.local
.gitconfig

$ cat ~/.gitconfig
[user]
	name = Fulano de Tal

$ cat ~/.bashrc.local
# meu bashrc.local, anos de ajustes
export MEU_ATALHO=1
```

O `.dotfiles-backup/` também sumiu: uma reversão bem-sucedida descarta a sessão
que consumiu, e remove o diretório raiz se ele ficou vazio.

---

## Idempotência

> Rodar duas vezes tem de dar exatamente no mesmo que rodar uma.

Não é "não deu erro na segunda vez". O critério aqui é a comparação do **estado
completo** do `HOME`: lista de caminhos, tipo de cada um, permissões, alvo de
cada symlink e `sha256` do conteúdo de cada arquivo. É isso que os testes
comparam, e um único byte diferente reprova.

```
$ diff estado-antes.txt estado-depois.txt
(sem diferenças)
```

O instantâneo tem esta cara (saída real, caminhos encurtados):

```
./.bashrc	symlink	777	/home/voce/dotfiles/arquivos/.bashrc-exemplo
./.bashrc.local	arquivo	644	7578b6aa7798ce1d5e6304da9825c706018acbb1fde8eb1399ae10aa7eb69077
./.editorconfig	arquivo	644	929b7d73dfadb52cc1fb2557ff3384938880d995db26274523cd6d081abc9fd3
./.gitconfig	arquivo	644	db556066633675f6b5ee28b8232d289ae25f4cd7ec7686e40afe8cb34ad57f8f
./.gitignore_global	arquivo	644	3e0b4c167c18d8aeb6583302d48a851dc126c8ed815bc0bfad9cb27f3e376c32
./.vimrc	symlink	777	/home/voce/dotfiles/arquivos/.vimrc-exemplo
```

Três decisões sustentam isso:

- **`copia` compara o hash antes de escrever.** Se o conteúdo já bate, o
  arquivo não é tocado — e o `mtime` fica igual. Um instalador que faz `cp`
  incondicional passa num teste de conteúdo e reprova num de `mtime`.
- **A sessão de backup é criada preguiçosamente.** Se não há nada a fazer,
  `.dotfiles-backup/<carimbo>/` **não é criado**. Do contrário cada execução
  inofensiva acrescentaria um diretório vazio ao `HOME` — e a idempotência,
  medida no estado completo, morreria aí.
- **O modo `anexar` reconhece o que já escreveu.** É o assunto abaixo.

### O bloco duplicado — o caso que quase todo instalador erra

O modo ingênuo de acrescentar um trecho a um arquivo do usuário é este:

```bash
cat trecho-comum.sh >> ~/.bashrc.local     # NÃO faça isso
```

Funciona lindamente na primeira vez. Na segunda, o trecho está lá duas vezes.
Pior: se o trecho define `PATH="$HOME/.local/bin:$PATH"`, o `PATH` cresce a
cada execução. E não há como remover o trecho depois, porque nada no arquivo
diz onde ele começa e onde termina.

A solução é delimitar o bloco:

```
# >>> dotfiles-installer:trecho-comum.sh >>>
export DOTFILES_PERFIL="${DOTFILES_PERFIL:-base}"
...
# <<< dotfiles-installer:trecho-comum.sh <<<
```

Com os marcadores, o instalador consegue responder três perguntas que o `>>`
não conseguia:

1. **O bloco já está aí?** Conta as linhas que são exatamente o marcador de
   abertura (`grep -c -x -F`). Zero: acrescenta ao fim. Uma: já existe.
2. **Está atualizado?** Extrai o miolo entre os marcadores e compara com o
   arquivo de origem. Igual, **nada a fazer**.
3. **Onde ele está?** Diferente, o bloco é reescrito **exatamente onde estava**,
   e não movido para o fim do arquivo. O que o usuário escreveu antes e depois
   do bloco continua onde estava, byte a byte.

O nome do bloco vem do nome do arquivo de origem, então **vários trechos
convivem no mesmo destino** sem se atrapalhar — `trecho-comum.sh` e
`trecho-trabalho.sh` vão os dois para `~/.bashrc.local`, cada um no seu bloco.

Marcadores desbalanceados (abertura sem fechamento, ou dois de cada) **param a
instalação** com uma mensagem pedindo correção manual. O instalador não tenta
adivinhar onde o bloco termina num arquivo que alguém editou pela metade.

Um detalhe pequeno mas que morde: se o arquivo do usuário **não termina em nova
linha**, o marcador de abertura grudaria na última linha dele. O instalador
acrescenta a quebra antes.

Há um segundo caso de ordenação que também morde. Duas entradas `anexar` para o
mesmo destino, quando o arquivo **ainda não existe**: as duas seriam avaliadas
como "criar", e a segunda truncaria o arquivo, apagando o bloco que a primeira
acabou de escrever. O planejamento leva em conta os destinos que entradas
anteriores já vão criar, e a segunda entrada vira "acrescentar". Há teste para
isso.

---

## Backup e rollback

### Como o backup é organizado

```
~/.dotfiles-backup/20260825-054235/
├── indice.tsv
└── arquivos/
    ├── .bashrc.local
    ├── .gitconfig
    └── .config/app/conf.ini     ← a estrutura de diretórios é preservada
```

O carimbo é `AAAAMMDD-HHMMSS` **em UTC**, para não depender do fuso da máquina.
Se duas execuções caírem no mesmo segundo, a segunda ganha um sufixo numérico.

`indice.tsv` tem quatro colunas separadas por TAB, e é o que torna o rollback
possível:

```
<tipo_original>  <destino_relativo>  <hash_ou_alvo>  <modo_aplicado>
```

`tipo_original` é `ausente`, `arquivo` ou `symlink`:

- **`ausente`** — não existia antes. Desfazer significa **apagar** o que o
  instalador criou. Sem essa informação, um rollback deixaria para trás todo
  arquivo novo.
- **`arquivo`** — a coluna seguinte guarda o `sha256` do original. Ao restaurar,
  o hash é reconferido; se não bater, a reversão falha em vez de fingir sucesso.
- **`symlink`** — a coluna guarda o alvo original, e o link é recriado
  apontando para lá.

### Backup antes de tocar em qualquer coisa

O instalador trabalha em três fases estritamente separadas:

1. **Avaliar.** Decide a ação de cada entrada sem escrever nada. Se qualquer
   entrada for impossível (destino é diretório, marcadores quebrados, alvo fora
   do `HOME`), a instalação inteira para aqui — nada é modificado.
2. **Salvar.** Copia **todos** os originais para a sessão de backup. Se
   qualquer cópia falhar, a sessão parcial é removida e o programa aborta com
   `ABORTADO: nenhum arquivo foi modificado`. Prefere-se não ter backup a ter
   um backup pela metade que passe a impressão de estar completo.
3. **Aplicar.** Só agora alguma coisa é escrita.

As cópias usam `cp --preserve=mode,timestamps`, então o rollback devolve o
arquivo com as permissões e a data de modificação originais — não só o
conteúdo. Um `.netrc` com modo `600` volta com modo `600`.

Quando duas entradas escrevem no mesmo destino (dois `anexar`, por exemplo), o
original é salvo **uma vez só**. Registrar de novo, depois de aplicar o
primeiro bloco, guardaria como "original" um arquivo já modificado.

### Rollback

```bash
./install.sh --listar-backups          # quais sessões existem
./install.sh --reverter                # a mais recente
./install.sh --reverter 20260825-054235
./install.sh --reverter --simular      # ver antes de fazer
```

A reversão percorre o índice **do último item para o primeiro** e reconfere o
hash de cada arquivo restaurado. Só descarta a sessão de backup se tudo deu
certo: se alguma coisa falhar, a sessão fica em disco para você tentar de novo
à mão. `DOTF_MANTER_BACKUP=1` mantém a sessão mesmo depois de uma reversão bem
sucedida.

---

## Segurança

O instalador se recusa a fazer estas coisas, e cada recusa tem teste:

**Escrever fora do `HOME`.** Destino absoluto e destino com `..` são recusados
já na leitura do manifesto. O caso sutil é outro: `.config/.editorconfig`
parece inofensivo, mas e se `~/.config` já for um symlink para fora do `HOME`?

```
$ ./install.sh --aplicar
[info] destino:   /home/voce
[info] perfis:    *
[info] entradas selecionadas: 1 de 1
[erro] linha 1: destino '.config/.editorconfig' resolve para fora de /home/voce — recusado
[erro] 1 destino(s) fora do HOME; nada foi modificado
```

A checagem canoniza os **diretórios intermediários** do caminho, mas nunca o
**último componente**. As duas metades importam: canonizar os intermediários é
o que pega o `.config` sequestrado; *não* canonizar o último componente é o que
permite substituir um `~/.bashrc` que já é link para `/etc/skel/bashrc` — o
instalador tem todo o direito de trocar esse link, e seguir o último componente
o faria recusar sem motivo.

**Criar um link para o nada.** Symlink cujo alvo não existe é recusado, tanto na
validação do manifesto quanto de novo na avaliação, segundos antes de escrever.

**Substituir um diretório.** Se o destino é um diretório, o instalador para. Ele
não apaga árvores.

**Escrever através de um symlink no modo `anexar`.** Isso alteraria o arquivo do
outro lado do link — que pode estar fora do `HOME`. E trocar o link por um
arquivo comum descartaria em silêncio a configuração do usuário. As duas coisas
são recusadas.

**Instalar com dependência faltando** — e todas as que faltam são listadas de
uma vez, não uma por execução:

```
$ ./install.sh --aplicar
[info] entradas selecionadas: 1 de 1
[erro] faltam 2 comando(s) exigido(s) pelo manifesto:
[erro]   - ferramenta-inexistente (necessário para: perfil *)
[erro]   - outra-que-falta (necessário para: perfil *)
[erro] instale o que falta e rode de novo; nada foi modificado
```

### Symlink já correto vs. conflito

O instalador distingue os dois casos e nunca resolve um conflito em silêncio.
Link já apontando para o lugar certo:

```
  nada      symlink .bashrc já aponta para /home/voce/dotfiles/arquivos/.bashrc-exemplo
```

Link apontando para outro lugar:

```
$ ./install.sh
[info] entradas selecionadas: 1 de 1
  [simulado] conflito  CONFLITO: .vimrc é symlink para /home/voce/.outro (esperado /home/voce/dotfiles/arquivos/.vimrc-exemplo)
[info] simulação: 1 mudança(s) seriam feitas, 0 já em ordem, 1 conflito(s)
[info] para aplicar de verdade: ./install.sh --aplicar
```

O conflito aparece na simulação, é contado à parte no resumo e, quando você
aplicar, o link antigo vai para o backup antes de ser trocado — dá para voltar
atrás com `--reverter`.

Links relativos também são resolvidos antes da comparação: um `.vimrc` que
aponta para `../dotfiles/arquivos/.vimrc-exemplo` é reconhecido como já correto,
e não como conflito.

---

## Portabilidade

O projeto foi escrito e testado em **Linux com coreutils GNU 9.4 e Bash
5.2.21**. Ele **não roda sem ajustes em macOS ou BSD**. As incompatibilidades
concretas, todas verificadas no código:

| Onde | O que é usado | Por que quebra em macOS/BSD | Saída |
| --- | --- | --- | --- |
| `install.sh` | `readlink -f` | O `readlink` do BSD não tem `-f`. O macOS só ganhou `readlink -f` em versões recentes; nas antigas, nem existe. | `greadlink -f` (coreutils do Homebrew) |
| `lib/comum.sh`, `lib/ligar.sh` | `realpath -m` | O `realpath` do BSD não tem `-m` (canonizar sem exigir que o caminho exista). O macOS só passou a ter `realpath` a partir do 12.3, e mesmo assim sem `-m`. | `grealpath -m` |
| `lib/backup.sh`, `lib/ligar.sh`, `lib/reverter.sh` | `cp --preserve=mode,timestamps` | O `cp` do BSD só tem `-p`. Na prática `-p` cobre o caso (preserva modo e tempos), mas a grafia longa não existe. | trocar por `cp -p` |
| `lib/ligar.sh` | `chmod --reference=ARQ` | Não existe no BSD. | `chmod $(stat -f '%OLp' ARQ)` |
| `tests/ajuda.bash` | `stat -c '%a'`, `stat -c '%Y'` | O `stat` do BSD usa `-f` e outra sintaxe de formato. | `stat -f '%OLp'` e `stat -f '%m'` |
| `tests/ajuda.bash` | `sha256sum` | Não existe no macOS. | `shasum -a 256` |
| `tests/ajuda.bash` | `sort -z` | O `sort` do BSD não tem `-z` (registros terminados em NUL). | `gsort -z` |
| `tests/*.bats` | `sed -i` sem argumento | O `sed` do BSD exige um sufixo depois do `-i` (`sed -i ''`). | `gsed -i` |
| `arquivos/.bashrc-exemplo` | `rm -I --preserve-root`, `ls --color=auto`, `dircolors` | Todos são GNU. No BSD é `ls -G` e não há `dircolors`. | ajustar os aliases, ou instalar coreutils |

O caminho mais curto no macOS é `brew install bash coreutils gnu-sed` e pôr o
`gnubin` na frente do `PATH`; aí quase tudo passa a valer. Não testei essa
configuração — não tenho macOS aqui, e este README não descreve saída que eu
não executei.

`find` com `-mindepth`, `-maxdepth`, `-path`, `-type` e `-print0` é usado, mas
essas opções existem também no BSD. `grep -c -x -F`, `date -u`, `mktemp -d`,
`tail -c`, `wc -l` e `awk` são usados dentro do que é portável.

---

## Testes

A suíte tem **92 casos** em [`bats`](https://github.com/bats-core/bats-core),
testado com a versão 1.13.0.

```bash
bats tests/
```

Saída real, na íntegra do rodapé:

```
1..92
ok 1 manifesto: o exemplo distribuído é válido e simula sem erro
ok 2 manifesto: arquivo inexistente é erro claro
...
ok 88 segurança: destino que é diretório é recusado, não apagado
ok 89 segurança: uma entrada com falha impede a instalação inteira
ok 90 proteção: a função proteger_home recusa o HOME real
ok 91 proteção: a função proteger_home recusa um caminho fora de /tmp
ok 92 proteção: a função proteger_home aceita o HOME falso do teste
```

Distribuição por arquivo (saída real de `bats -c`):

| Arquivo | Casos | Cobre |
| --- | --- | --- |
| `tests/01-manifesto.bats` | 14 | Sintaxe, validação, perfis, mensagens com número de linha. |
| `tests/02-instalacao.bats` | 26 | Os três modos, perfis, dependências, CLI, modo simulação. |
| `tests/03-idempotencia.bats` | 10 | Comparação de estado completo, `mtime`, e o bloco duplicado. |
| `tests/04-backup-rollback.bats` | 21 | Ordem do backup, índice, rollback byte a byte, ciclos. |
| `tests/05-seguranca.bats` | 21 | Fuga do `HOME`, links quebrados, conflitos, a própria proteção. |

### Nenhum teste toca no `HOME` real

Isto é uma regra dura, não uma boa intenção. Um instalador de dotfiles mal
testado apaga a configuração da máquina de quem está desenvolvendo.

Todo teste roda num `HOME` falso criado com `mktemp -d`. Antes de qualquer
operação — e de novo antes de qualquer `rm -rf` — a função `proteger_home`
confere três coisas:

1. O caminho não é o `HOME` real.
2. O caminho não está **dentro** do `HOME` real.
3. O caminho está debaixo de um diretório temporário.

Falhando qualquer uma, o teste aborta antes de tocar em nada:

```
$ bats /tmp/prot.bats
1..1
saida: PROTEÇÃO: o teste tentou usar o HOME REAL (/root). Abortado.
ok 1 tentativa deliberada de usar o HOME real deve ser barrada
```

Há três casos na suíte (`90`, `91`, `92`) que testam a própria proteção.

### A suíte pega mesmo os erros?

Um teste que nunca falha não vale nada. Duas mutações deliberadas foram
introduzidas no código e a suíte foi rodada de novo:

| Mutação | Casos reprovados |
| --- | --- |
| Modo `anexar` nunca reconhece o bloco existente (sempre acrescenta) | **10** |
| Backup passa a acontecer **depois** de aplicar, em vez de antes | **18** |

Nos dois casos o código foi restaurado e a suíte voltou a 92/92.

---

## Status de verificação

O que foi executado nesta máquina, e o que não foi:

| Item | Situação |
| --- | --- |
| `bats tests/` | **Executado.** 92/92 aprovados, código de saída 0. |
| Instalação ponta a ponta num `HOME` falso | **Executado.** Simulação, instalação, segunda execução e reversão — todas as saídas deste README vêm dessas rodadas. |
| Idempotência por estado completo | **Executado.** `diff` dos instantâneos antes e depois da segunda execução: vazio. |
| Rollback byte a byte | **Executado.** Comparação incluindo modo e `mtime`; `cmp` sobre o conteúdo. |
| `HOME` real intacto | **Verificado.** `/root` não ganhou `.dotfiles-backup` nem qualquer arquivo depois da suíte inteira. |
| Mutação: `anexar` sem marcadores | **Executado.** 10 casos reprovam. |
| Mutação: backup depois da aplicação | **Executado.** 18 casos reprovam. |
| Flags GNU conferidas em `--help` | **Executado** para `readlink`, `realpath`, `stat`, `cp`, `chmod`, `ln`, `mktemp`, `sort`, `find`. |
| `shellcheck` | **Não executado.** `command -v shellcheck` não encontra nada nesta máquina; o binário não está instalado e não há rede para instalá-lo. O código traz diretivas `# shellcheck source=` e `# shellcheck disable=` onde elas fariam sentido, mas **nenhuma advertência do shellcheck foi de fato conferida**. |
| macOS / BSD | **Não executado.** A seção [Portabilidade](#portabilidade) lista incompatibilidades identificadas por leitura do código e pela documentação das ferramentas, não por execução. |
| Bash 3.2 (o que o macOS traz) | **Não executado.** Desenvolvido em 5.2.21. |

---

## Licença

[MIT](LICENSE)
