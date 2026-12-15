# PNAD Contínua — bases de mercado de trabalho

## 1. Fonte

Microdados trimestrais da PNAD Contínua (IBGE), lidos com `datazoom.social::load_pnadc()`.
Cobertura: 2012-T1 até o último trimestre publicado, Brasil, regiões, Amazônia Legal e UFs.
Os valores monetários são **reais** (deflator do IBGE); contagens são pessoas expandidas pelo peso (`V1028`).

Um único script, `data-raw/ibge_pnadc.R`, gera as 3 bases (taxas, atividades e ocupações). Não há base combinada.

## 2. Como atualizar

**Pelo GitHub (recomendado):** o workflow *Atualiza PNADC* (aba *Actions*) roda todos os dias entre os dias 10 e 28 dos
meses de divulgação (fev, abr, mai, ago e nov), às 12:00 UTC, e também pode ser disparado à mão (*Run workflow*). O
arquivo de microdados nem sempre aparece no FTP no dia da divulgação: em 2026, o do 1º trimestre foi postado em 24/04 e
o do 2º em 14/08. Ele tem 4 etapas:

1. **Checa** se o IBGE mudou algo (`scripts/pnadc_checa.R`): lê só a lista de arquivos do FTP (nome, data e tamanho) e
   compara com a assinatura salva em `data/ibge_pnadc_fonte.csv`. **Se for igual, o workflow para aqui**, sem baixar nada.
   O download pesado só roda se houver trimestre novo ou arquivo republicado. A opção `forcar` ignora a comparação.
   Na rodada agendada, se o PR automático anterior (`pnadc/atualizacao-automatica`) ainda estiver aberto, o workflow
   para antes da checagem: a assinatura só muda quando esse PR entra na `main`.
2. **Lista** os trimestres que existem no FTP (`scripts/pnadc_matriz.R`).
3. **Processa um ano por job** (em paralelo): baixa e calcula as 3 bases daquele ano (`data-raw/ibge_pnadc.R`).
4. **Junta** os anos (`scripts/pnadc_combina.R`), confere e grava as bases, e abre um PR (se *abrir_pr* estiver marcado, ou
   na execução agendada). O campo `anos` serve só para teste: com ele, a serie fica parcial e o PR nao e aberto.

**À mão:**

```r
setwd("caminho/para/datazoom_viz")
Sys.setenv(PNADC_SOURCE = "pasta/para/os/rds/brutos")   # onde os trimestres baixados ficam
source("data-raw/ibge_pnadc.R")
```

- **Baixe sempre todos os trimestres.** O IBGE revisa o deflator retroativamente a cada divulgação; reaproveitar
  arquivos de uma rodada anterior deixa a série inconsistente.
- A checagem de atualização compara a lista de arquivos do FTP, e não os microdados: o endereço dos arquivos nao
  muda, mas a data/tamanho mostrados no índice mudam quando o IBGE republica um trimestre.
- Anos: de 2012 até o ano atual; só entram os trimestres que existem no FTP.
- **Robustez do download:** o script confere que roda da raiz do repositório e que o `datazoom.social` tem `load_pnadc()`;
  repete cada download até 4 vezes, com pausa crescente; e confere cada trimestre baixado (apaga o arquivo se vier
  vazio ou do trimestre errado). A leitura do FTP usa `httr2`, também com repetição.
- O script **para sem gravar** (`stop()`) se houver chave duplicada, território sem nome, rótulo PT vazio, número
  de UFs diferente de 27, série que não comece em 2012-T1 ou tenha trimestre faltando, ou se a base nova perderia
  trimestres que a salva já tinha.
- Tempo: horas, por causa do download (vários GB). No Actions, cada ano roda em um job separado.
- Pacotes: `datazoom.social` do GitHub (`remotes::install_github("datazoompuc/datazoom.social")`) e `httr2`.

## 3. Arquivos gerados

| Arquivo | O que é |
|---|---|
| `data/ibge_pnadc_taxas_base.rds` | taxas e proporções por território × recorte demográfico × trimestre |
| `data/ibge_pnadc_atividades_base.rds` | mesmos indicadores por atividade (CNAE) × setor |
| `data/ibge_pnadc_ocupacoes_base.rds` | mesmos indicadores por ocupação (COD) × setor |
| `data/ibge_pnadc_fonte.csv` | assinatura do FTP do IBGE na última atualização (usada só pela checagem) |

**Chave** — taxas: `nivel × cod_territorio × recorte × categoria_pt × ano × trimestre`.
Atividades e ocupações: a mesma chave + `setor`.

| Coluna | O que é |
|---|---|
| `nivel` | `brasil`, `regiao`, `amazonia_legal` (Amazônia Legal / Fora dela) ou `uf` |
| `cod_territorio` | `BR`, nome da região em minúsculas (`norte`, `centro_oeste`...), `amazonia_legal`, `fora_amazonia_legal` ou a sigla da UF |
| `territorio_pt`, `territorio_en` | nome do território |
| `cod_uf` | código IBGE da UF (2 dígitos, texto); vazio nos demais níveis |
| `amazonia_legal` | `TRUE`/`FALSE` para UFs; vazio nos demais níveis |
| `recorte` | tipo da categoria: `todos`, `sexo`, `faixa_idade`, `faixa_educ` (taxas); `atividade_cnae` (atividades); `ocupacao_cod` (ocupações) |
| `categoria_pt`, `categoria_en` | a categoria (ex.: "Mulher"/"Female", "Comércio"/"Trade") |
| `setor`, `setor_pt`, `setor_en` | só em atividades e ocupações: `todos`, `formal`, `informal`, `publico`, `privado` |
| `ano`, `trimestre` | período |
| 37 indicadores | contagens (`pia`, `ocupado`, `desocupado`, `formal`, `informal`...), `taxa_*`, `prop_*`, `rendimento_habitual_real`, `rendimento_medio`, `massa_salarial` |

Os indicadores ficam em **colunas** (como no PIB), e não em linhas: em linhas, só as atividades teriam ~10 milhões de linhas.

### Bases antigas (convivem por enquanto)

`ibge_pnadc_taxas.rds`, `ibge_pnadc_atividades.rds`, `ibge_pnadc_ocupacoes.rds` (largas, com `group` e
`composicao_demografica`) e `ibge_pnadc_taxas_dic.csv` continuam sendo gravadas porque os apps Shiny atuais
(`ts_ibge_pnadc_trabalho` e os de atividades/ocupações) ainda as leem. Quando esses apps migrarem para o JavaScript,
as bases antigas e o dicionário podem ser removidos. A base combinada `ibge_pnadc_atividades_ocupacoes.rds` não é mais
gerada (os 4 apps antigos que a leem continuam com a cópia que está em `data/`).

## 4. Sobre os dados

- Cada recorte (`sexo`, `faixa_idade`, `faixa_educ`) é uma tabela própria: **não some categorias de recortes diferentes**.
  A linha `todos` é o total do território.
- Em atividades e ocupações, a linha `todos` (total) aparece nas duas bases, e cada setor (`formal`, `informal`,
  `publico`, `privado`) é um filtro da população: `todos` ≠ soma dos demais quando há sobreposição de definições.
- Faixas de escolaridade têm intervalos que se sobrepõem (`8 a 11` e `9 a 14 anos de estudo`), como vêm do código
  de classificação; confira antes de usar.
- `pea` é igual a `forca_trab` e `desempregado` é igual a `desocupado` (colunas repetidas, mantidas por compatibilidade).
- `home_office` é zero antes de a pergunta existir na PNADC.
- O último trimestre publicado pode ser parcial em termos de revisão: a cada divulgação, todo o histórico é recalculado.

## 5. Pendências

- Confirmar com o Antonio a convivência das bases antigas e novas até a migração dos apps.
- Migrar o app `ts_ibge_pnadc_trabalho` para o JavaScript lendo `ibge_pnadc_taxas_base.rds` (export em `web/_export/`).
- A checagem semanal antiga (`check_pnadc_updates.R`, com aviso no Slack) continua separada; decidir se o workflow novo a substitui.
- Pedir que o repositório permita ao Actions criar PRs ("Allow GitHub Actions to create and approve pull requests").
- Remover o gatilho temporário de `push` do workflow antes do merge.
