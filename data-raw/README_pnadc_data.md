# PNAD Contínua — bases de mercado de trabalho

## 1. Fonte

Microdados trimestrais da PNAD Contínua (IBGE), lidos com `datazoom.social::load_pnadc()`.
Cobertura: 2012-T1 até o último trimestre publicado, Brasil, regiões, Amazônia Legal e UFs.
Os valores monetários são **reais** (deflator do IBGE); contagens são pessoas expandidas pelo peso (`V1028`).

Um único script, `data-raw/ibge_pnadc.R`, gera as 3 bases (taxas, atividades e ocupações). Não há base combinada.

## 2. Como atualizar

**Pelo GitHub (recomendado):** aba *Actions* → *Atualiza PNADC* → *Run workflow*. O workflow lista os trimestres que
já existem no FTP do IBGE, processa **um ano por job** (em paralelo) e um job final junta tudo e confere. Com
`abrir_pr` marcado (e `anos` em branco), ele abre um PR com as bases novas. O campo `anos` serve só para teste.

**À mão:**

```r
setwd("caminho/para/datazoom_viz")
Sys.setenv(PNADC_SOURCE = "pasta/para/os/rds/brutos")   # onde os trimestres baixados ficam
source("data-raw/ibge_pnadc.R")
```

- **Baixe sempre todos os trimestres.** O IBGE revisa o deflator retroativamente a cada divulgação; reaproveitar
  arquivos de uma rodada anterior deixa a série inconsistente.
- O link do IBGE não traz versão no endereço; por isso a atualização é por *rodar de novo* (semanal, ver
  `scripts/check_pnadc_updates.R`), e não por checagem de conteúdo no script.
- Anos: de 2012 até o ano atual; só entram os trimestres que existem no FTP.
- O script **para sem gravar** (`stop()`) se houver chave duplicada, território sem nome, rótulo PT vazio, número
  de UFs diferente de 27, ou se a base nova perderia trimestres que a salva já tinha.
- Tempo: horas, por causa do download (vários GB). No Actions, cada ano roda em um job separado.
- Pacote exigido: `datazoom.social` do GitHub (`remotes::install_github("datazoompuc/datazoom.social")`).

## 3. Arquivos gerados

| Arquivo | O que é |
|---|---|
| `data/ibge_pnadc_taxas_base.rds` | taxas e proporções por território × recorte demográfico × trimestre |
| `data/ibge_pnadc_atividades_base.rds` | mesmos indicadores por atividade (CNAE) × setor |
| `data/ibge_pnadc_ocupacoes_base.rds` | mesmos indicadores por ocupação (COD) × setor |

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
- Ligar a checagem semanal (`check_pnadc_updates.R`) ao workflow `Atualiza PNADC`.
- Pedir que o repositório permita ao Actions criar PRs ("Allow GitHub Actions to create and approve pull requests").
- Remover o gatilho temporário de `push` do workflow antes do merge.
