# Dados de mortalidade (`data/`)

O script `data-raw/saude_mortalidade.R` gera a base central de óbitos do Sistema de Informações sobre Mortalidade (SIM/DATASUS), num único arquivo longo, para o Brasil inteiro.
Fonte: declarações de óbito não fetais (arquivos DO) e fetais (DOFET), de 1996 até o último ano no manifest do pacote, via `datazoom.saude::load_mortality(raw_data = TRUE)`. A unidade é o número de óbitos. Não há taxas na base.

## Como atualizar

Na raiz do repositório:

```r
setwd("~/datazoom_viz")
source("data-raw/saude_mortalidade.R")
```

- **Anos.** Vêm do `available_time` do manifest do `datazoom.saude` (`datasus_sim_do`), a partir de `ano_inicial` (1996). Para forçar outro ano final, use `ano_final_manual`.
- **Sem checagem de atualização nem workflow.** Cada ano novo do SIM é um arquivo novo no FTP do DATASUS, e o resolver `datasus` do pacote atualiza o manifest. Rode o script quando o manifest ganhar um ano.
- **Quando para sem gravar.** O script para nestes casos:
  - um óbito some na agregação ou nas junções;
  - os códigos de município sem correspondência no IBGE somam mais de 0,01% dos óbitos (ver "Sobre os dados");
  - um código CID fica sem rótulo, bloco ou capítulo;
  - a chave tem duplicata, ou sobra NA em alguma coluna;
  - falta um ano do manifest, ou algum ano não tem as 27 UFs;
  - a base nova perde anos que a salva tinha (desligue com `forcar_atualizacao <- TRUE`).
- **Tempo e memória.** Cada ano baixa o arquivo nacional do SIM (cerca de 125 MB em 2022). A carga de nov/2026 levou 17 minutos de processamento, fora o download, com pico de 4,4 GB de memória. Cada ano agregado fica num cache em `tempdir()`: se o FTP cair, rodar de novo na mesma sessão retoma de onde parou. O FTP do DATASUS derruba conexões com frequência; o script tenta cada arquivo 4 vezes.
- **Requisitos.** O `datazoom.saude` (`remotes::install_github("datazoompuc/datazoom.saude")`), o `datazoom.amazonia` (para a marca de Amazônia Legal) e internet (FTP do DATASUS e API de localidades do IBGE). A tabela CID-10 do DATASUS fica em `global/CID10CSV.zip`, porque o servidor dela cai com frequência.

## Arquivos gerados

`saude_mortalidade_base.rds` é a **base central**, gravada com compressão xz. Chave: `ano × cod_municipio × cid × sexo × faixa_etaria × fetal`. As colunas de texto são `factor`.

| Coluna | O que é |
|---|---|
| `ano` | Ano do óbito (ano do arquivo do SIM). |
| `cod_municipio` | Código IBGE de 7 dígitos do município de **residência** do falecido (da mãe, no óbito fetal). Residência ignorada: `UF00000` com UF conhecida, `0000000` sem UF. |
| `municipio` | Nome com acento (API do IBGE); `Ignorado` para residência ignorada. |
| `uf` | Nome do estado; `Ignorada` quando o código é `0000000`. |
| `amazonia_legal` | `TRUE` para os municípios da Amazônia Legal. Residência ignorada conta como Amazônia Legal só nos estados que estão inteiros nela (não no Maranhão). |
| `cid`, `cid_pt` | Causa básica como publicada: subcategoria de 4 caracteres (`I219`) ou categoria sem subdivisão de 3 (`R99`). |
| `cid3`, `cid3_pt` | Categoria CID-10 (3 caracteres). |
| `bloco`, `bloco_pt` | Bloco CID-10 (ex.: `I20-I25`, doenças isquêmicas do coração). |
| `capitulo`, `capitulo_pt`, `capitulo_en` | Capítulo CID-10 em algarismo romano (`I` a `XXII`). |
| `sexo` | `masculino`, `feminino` ou `ignorado`. |
| `faixa_etaria` | `<1`, `1-4`, `5-9`, …, `75-79`, `80+`, `ignorada`; `nao_se_aplica` no óbito fetal. |
| `fetal` | `TRUE` para óbito fetal (arquivo DOFET). |
| `obitos` | Número de óbitos. |

`saude_mortalidade_grupos.csv` liga cada grupo usado pelos apps aos códigos `cid` que ele contém: comunicáveis, transporte, agressões, malária, COVID-19 etc. Colunas: `grupo`, `grupo_pt`, `grupo_en`, `cid`. Os grupos se sobrepõem (transporte está dentro de acidentes), por isso não são coluna da base. O export junta pela coluna `cid`. As faixas de cada grupo estão na seção 6 do script.

## Sobre os dados

- **Contagens, não taxas.** Taxa por 100 mil habitantes usa `data/population.rds`, que cobre 2001-2026 e não tem 2023. Mortalidade infantil e materna vão por nascido vivo, da base de nascimentos. Calcule no export, só onde houver denominador.
- **Residência, não ocorrência.** Por ocorrência, municípios com hospital concentram óbitos da região inteira. Por isso a base não reproduz os números do `dz_munic_saude.rds`, que era por ocorrência.
- **Níveis da CID não se somam entre si.** `cid`, `cid3`, `bloco` e `capitulo` são cortes da mesma contagem. Some dentro de um nível só.
- **Óbito fetal à parte.** Não entra em mortalidade geral nem infantil. Filtre `!fetal` para a mortalidade usual.
- **COVID-19 é B34.2.** O SIM brasileiro codifica a causa básica da COVID-19 como B34.2, não como U07.1. O grupo `covid` inclui os dois.
- **Infantil, materna e externa saem da própria base:** infantil por `faixa_etaria == "<1"`, materna pelo grupo `materna` e externa pelo capítulo XX. O script compara esses totais do último ano com os arquivos DOINF, DOMAT e DOEXT do DATASUS e avisa se a diferença passar de 5%. Em 2024 os três batem exatamente: 30.020, 1.326 e 159.534.
- **Morte materna.** O grupo `materna` exclui O96-O97 (morte materna tardia, depois de 42 dias), como o DOMAT. O capítulo XV inteiro inclui esses códigos: em 2024 são 1.584 óbitos no capítulo, contra 1.326 no grupo.
- **Idade em minutos.** No campo IDADE do SIM, a unidade 0 quer dizer minutos (valores como 001, 010, 030). O dicionário do `datazoom.saude` diz "idade ignorada", o que tirava cerca de 2.500 óbitos por ano dos menores de 1 ano. Idade ignorada é a unidade 9 ou o campo vazio: 1,1% dos óbitos em 1996 e 0,1% em 2024.
- **Códigos de município antigos ou inválidos.** De 1996 a 1998, o SIM codificava o município do Rio de Janeiro por região administrativa (334501-334530); o script converte para o Rio (330455). Em 1997, Rio + 3345xx somam 50.699 óbitos; em 1999, já sem esses códigos, o Rio sozinho tem 49.979. No DF, que tem um único município, qualquer código diferente de `530000` (ignorado) vira Brasília (530010); na mortalidade isso move 3 óbitos (2003 e 2007). Outros 17 códigos que não existem no IBGE (86 óbitos em 29 anos, ex.: 358007, 990014) viram residência ignorada da UF. O script lista todos a cada carga e para se passarem de 0,01% dos óbitos.
- **Sem linhas de zero.** Ausência vale zero: quem monta tabela larga preenche com zero.
- **Rótulos da CID-10.** A tabela é do DATASUS, versão 2008. Códigos criados depois (C86, U07-U10) estão em `cid_extras` no script. As 30 subcategorias que não estão na tabela (ex.: I489, N184, R572) recebem o rótulo da categoria, seguido do código.
- **Tamanho (carga de nov/2026).**
  - 21.312.372 linhas, 35.242.699 óbitos, 1996-2024.
  - 8.793 códigos CID e 5.598 códigos de município (incluindo os de residência ignorada). 147.779 óbitos têm residência ignorada.
  - O `.rds` tem 75 MB e carrega em 4 segundos; em memória, a base ocupa 1,5 GB.
  - Só a Amazônia Legal: 2.229.262 linhas.
- **Último ano.** Os anos no FTP são finais, mas o DATASUS pode revisar o mais recente.

## Pendências

- **Rótulos em inglês de `cid`, `cid3` e `bloco`.** Não há tabela oficial da CID-10 em inglês com download aberto (a da OMS exige cadastro). Só o capítulo tem rótulo EN.
- **Arquivos antigos.** `dz_munic_saude.rds` e seus dicionários (lidos por `app_bubble_dz_munic_saude` e pela versão `_en`) e `saude_mortalidade.rds` e seus dicionários (lidos por `app_map_saude_mortalidade`) continuam em `data/`. Remover quando esses apps migrarem para a base nova. O `saude_municipality.rds` (`app_ts_saude_municipality`) vem de outra fonte e não é substituído por esta base.
- **Dois bugs no `datazoom.saude`**, corrigidos em [datazoom.saude#98](https://github.com/datazoompuc/datazoom.saude/pull/98). O script evita os dois lendo os microdados (`raw_data = TRUE`); depois do merge, pode passar a usar a limpeza do pacote:
  - com `raw_data = FALSE`, o `load_mortality()` transforma causas de 3 caracteres em códigos que não existem (`R99` → `R099`, `C61` → `C061`);
  - o dicionário trata a unidade 0 da IDADE como "ignorada", quando ela significa minutos.
- **Limite do GitHub.** O `.rds` tem 75 MB, e o limite por arquivo é 100 MB. Com mais 4 a 5 anos de série ele chega lá; aí será preciso faixas etárias mais largas (`limites_faixa`) ou dividir o arquivo.
