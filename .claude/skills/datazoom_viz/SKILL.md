---
name: datazoom_viz
description: >
  Conhecimento completo do repositório datazoom_viz (Data Zoom Amazônia).
  Use esta skill SEMPRE que o usuário mencionar a pasta datazoom_viz, qualquer
  arquivo de app Shiny do repositório, scripts em apps/ ou scripts/, os apps
  em JavaScript de web/, arquivos em data/ ou data-raw/, workflows de GitHub
  Actions do repositório, ou qualquer tarefa relacionada aos apps do site
  datazoom.com.br/amazonia. Também use quando o usuário pedir para criar,
  editar, refatorar ou entender qualquer componente desse repositório — mesmo
  que não cite o nome explicitamente.
---

# datazoom_viz — Conhecimento do Repositório

> ⚠️ **Ajuste o caminho do repositório:** substitua `<CAMINHO_LOCAL_DO_REPOSITORIO>` pelo local onde o `datazoom_viz` está clonado na sua máquina (ex.: `C:\Users\seu_usuario\...\datazoom_viz` ou `~/datazoom_viz`).

Repositório: `<CAMINHO_LOCAL_DO_REPOSITORIO>`  
Site: https://datazoom.com.br/amazonia

---

## Dois mundos no mesmo repositório

Leia isto antes de qualquer outra coisa, porque os dois têm fluxo, deploy e
documentação diferentes, e quase tudo neste arquivo fala só do primeiro.

| | **Shiny** (`apps/`, `scripts/`) | **JavaScript** (`web/`) |
|---|---|---|
| o que é | 52 apps em R, um processo por app | páginas estáticas, sem build e sem servidor |
| onde roda | shinyapps.io, via `deploy_shiny_script()` | GitHub Pages, via `deploy-pages.yml` |
| de onde vêm os dados | o app lê o `.rds` de `data/` em tempo de execução | um script de `web/_export/` **pré-exporta** JSON/GeoJSON a partir da base de `data/` |
| documentação | esta skill, `tutorial_novo_ui.md`, `troubleshooting.md` | `web/_export/*.md` (ver abaixo) |
| situação | é o que existe para a maioria dos datasets | é para onde a migração está indo |

**A migração para JS está em andamento, um app por vez.** Hoje existem dois:
`web/comex_exp_municipio/` e `web/map_dz_munic_cempre/`. Os oito apps Shiny de
COMEX foram apagados em nov/2026, assim como o Shiny do CEMPRE. A base de COMEX em
`data/` continua, porque é dela que o export sai.

**Se a tarefa é num app de `web/`, esta skill não basta.** Leia, em ordem:

| arquivo | para quê |
|---|---|
| `web/_export/README.md` | o mapa dos outros, e o que cada script faz |
| `web/_export/ARQUITETURA.md` | os princípios e as decisões, com os números que as justificam |
| `web/_export/GUIA_base_long.md` | como a base de `data/` precisa estar para virar JSON |
| `web/_export/RUNBOOK_comex.md`, `RUNBOOK_cempre.md` | o passo a passo de atualizar cada app |
| `web/_export/SHARED.md` | o que os apps compartilham em `web/shared/` |
| `web/_export/smoke_web.py` | o teste de fumaça; o cabeçalho explica a matriz de casos |

Para **preparar uma base** de `data/` para um app novo de `web/`, use a skill
`limpeza_bases`, que é sobre isso.

---

## Estrutura de Diretórios

```
datazoom_viz/
├── apps/
│   └── app_<app_id>.R         # entry-point: carrega libs, define paths, roda shinyApp()
├── scripts/
│   └── <app_id>/
│       ├── ui.R               # interface do usuário
│       ├── server.R           # lógica do servidor
│       └── db_params.R        # carregamento de dados e parâmetros
├── data/
│   ├── <dataset_id>.rds       # datasets processados
│   └── <dataset_id>_dic.csv   # dicionários de variáveis
├── data-raw/
│   └── <script>.R             # scripts que constroem os datasets em data/
├── config/
│   ├── app_manifest.csv       # dependências por app (auto-gerado — não editar)
│   └── dataset_registry.csv   # mapeamento dataset → script (auto-gerado — não editar)
├── global/
│   ├── dza_lumen.css          # stylesheet compartilhado dos apps Shiny
│   └── *.rds                  # shapefiles (fronteiras, municípios)
├── web/                       # os apps em JavaScript (sem build, sem servidor)
│   ├── _export/               # scripts R que geram os JSON/GeoJSON, e os guias
│   ├── shared/                # CSS, imagens e JS comuns aos apps web
│   └── <app>/
│       ├── index.html
│       ├── app.js
│       ├── style.css
│       └── data/              # JSON/GeoJSON gerados pelo export (não editar à mão)
└── .github/
    └── workflows/             # GitHub Actions
```

### Convenção de nomes de app

Prefixo indica o tipo de gráfico:

| Prefixo | Tipo |
|---|---|
| `app_ts_` | gráfico de linha (time series) |
| `app_bar_` | gráfico de barras |
| `app_bubble_` | scatter plot |
| `app_hist_` | histograma |
| `app_map_` / `app_mapstatic_` | mapa |
| `app_rk_` / `app_rkstatic_` | ranking |
| `app_sankey_` | sankey |
| `app_tab_` | tabela |

---

## Fluxo de um App Shiny

Cada app segue este fluxo de três camadas:

1. **`apps/app_<id>.R`** — entry-point
   - Carrega bibliotecas
   - Define `files$param_file_pt/en`, `files$db_file`, etc.
   - Monta `param` com `get_db_param()`, `param$i18n`, `param$tables`
   - Chama `source()` nos scripts de `scripts/<id>/`
   - Executa `shinyApp(ui, server)`

2. **`scripts/<id>/ui.R`** — interface
   - Define layout, sidebar, inputs, outputs
   - Usa `materialSwitch` para inputs binários
   - Usa `withSpinner` para envolver o plot
   - Inclui botão `toggle_lang` e botão de fullscreen

3. **`scripts/<id>/server.R`** — lógica
   - Contém `get_server(files, param)` que retorna `function(input, output, session)`
   - Inclui lógica de lang toggle (ver seção abaixo)
   - Renderiza plots, tabelas e outputs reativos

---

## Padrão Atual de UI (obrigatório em novos apps e migrações)

Os três componentes abaixo são o padrão atual. Apps de referência, conferidos
em 08/12/2026 por terem os três de fato: **`ts_rais`**,
**`ts_mapbiomas_cobertura`** e **`rk_mapbiomas_cobertura`**.

> Esta linha citava `ts_comex_exp_tot_pais` e `ts_energia_sistemas_isolados`. O
> primeiro foi apagado em nov/2026 com os outros sete apps de COMEX; o segundo
> virou `apps/app_ts_sistemas_isolados.R`, mas os scripts dele continuam em
> `scripts/ts_energia_sistemas_isolados/` — **o id do app e o nome da pasta de
> scripts não são necessariamente iguais**, e quem decide é o `ui_script` do
> manifest, não o palpite.

Para saber quais apps estão completos sem depender desta lista: dos 19 com
`language_mode = both` no manifest, 12 têm `materialSwitch`, `withSpinner` e
`toggle_lang`. O jeito de conferir um app é procurar os três nos arquivos que o
`ui_script` do manifest aponta.

Para detalhes completos de implementação, leia: `tutorial_novo_ui.md`

Para problemas conhecidos e soluções, leia: `troubleshooting.md`

### 1. `materialSwitch` (pacote `shinyWidgets`)
- Substitui `checkboxInput` em qualquer input com **dois estados**
- Label deve ser `tags$span(..., class = "switch-label")` com CSS `.switch-label { color: white; }`
- `status = "info"`, envolvido em `div(style = "margin-top: 10px;")`
- **No server, nada muda** — retorna `TRUE/FALSE` igual ao checkbox

### 2. `withSpinner` (pacote `shinycssloaders`)
- Envolve o `plotlyOutput` no ui.R
- `type = 4`, `color = "#41878C"`
- O `div` do plot deve ter `display: flex; flex-direction: column;`
- Height do plot: `"calc(100vh - 150px)"` (não `"100%"`)

### 3. Lang Toggle (botão PT/EN sem reload)

**Arquitetura:**
- Um único arquivo de app (sem versão `_en`)
- `param$i18n` contém todos os textos em PT e EN
- `param$tables` contém `list(pt = ..., en = ...)` com as choices traduzidas
- `reactiveVal("pt")` controla o idioma ativo no server

**No `apps/app_<id>.R`:**
```r
param_pt <- get_db_param(files$param_file_pt, files$db_file)
param_en <- get_db_param(files$param_file_en, files$db_file)
param        <- param_pt
param$tables <- list(pt = param_pt$table, en = param_en$table)
param$i18n   <- list(pt = list(...), en = list(...))
```

**No `server.R`:**
```r
lang  <- reactiveVal("pt")
observeEvent(input$toggle_lang, { lang(ifelse(lang() == "pt", "en", "pt")) })
i18n  <- reactive({ param$i18n[[lang()]] })
observeEvent(lang(), {
  updateSelectInput(session, "y", label = i18n()$label_y_name, ...)
  updateActionButton(session, "toggle_lang", label = i18n()$btn_lang)
}, ignoreInit = FALSE)
```

- `btn_lang` sempre mostra o **idioma de destino** ("English" quando em PT, "Português" quando em EN)
- `ignoreInit = FALSE` é obrigatório para popular os choices no carregamento inicial

---

## Config Files (auto-gerados — nunca editar manualmente)

### `config/app_manifest.csv`
Gerado por `scripts/generate_app_manifest.R` via GitHub Actions.  
Colunas: `app_id`, `language_mode`, `app_script`, `ui_script`, `server_script`, `param_script`, `css_file`, `dictionary_files`, `db_file`, `extra_files`.  
Usado por `deploy_shiny_script()` para resolver dependências no deploy.

**Uma célula pode ter vários caminhos, separados por `;`** (`db_file` e
`dictionary_files` costumam ter). Quem for conferir se os arquivos existem
precisa separar antes, senão conclui que falta arquivo que está lá.

É também a resposta para "onde ficam os scripts deste app": o `ui_script`, não
o nome da pasta deduzido do `app_id`.

### `config/dataset_registry.csv`
Gerado por `scripts/build_dataset_registry.R` via GitHub Actions.  
Colunas: `dataset_id`, `db_file`, `build_script`, `build_function`, `source_package`, `notes`.  
Mapeia cada dataset ao script que o constrói.

Ambos são atualizados automaticamente pelo workflow `.github/workflows/update-manifest-registry.yml`.

---

## Deploy

**Só para os apps Shiny.** Os apps de `web/` vão para o GitHub Pages pelo
`deploy-pages.yml`, a cada push na `main` que toque `web/`: não há
`deploy_shiny_script()`, nem shinyapps.io, nem passo manual. Ver
`web/_export/RUNBOOK_comex.md`.

```r
source("scripts/deploy_shiny_script.R")
deploy_shiny_script("app_id")  # ex: deploy_shiny_script("ts_ibge_pnadc_atividades_ocupacoes")
```

Para ver logs de erro:
```r
rsconnect::showLogs(appName = "app_app_id", account = "datazoom")
```

---

## GitHub Actions

### Workflow existente: check-pnadc-updates

`.github/workflows/check-pnadc-updates.yml` — roda toda segunda às 09:00 (horário de Brasília).

**Script:** `scripts/check_pnadc_updates.R`  
**Lógica:**
1. Lê `config/dataset_registry.csv` para identificar datasets PNADC (função `load_pnadc`)
2. Inspeciona cada `.rds` local para ver o último ano-trimestre disponível
3. Consulta o FTP do IBGE para ver o trimestre mais recente publicado
4. Compara e atribui status: `UP_TO_DATE`, `OUTDATED`, `RDS_MISSING`, `READ_ERROR`
5. Salva resultado em `reports/pnadc_update_status.csv` (também como artifact do Actions)
6. Se qualquer dataset estiver `OUTDATED`, envia notificação no Slack via webhook

### Os outros workflows

| arquivo | o que faz |
|---|---|
| `check-comex-updates.yml` | dia 8 de cada mês: roda `Rscript data-raw/comex.R`, que confere a fonte e só reprocessa se houver mês novo, commita o `.rds` se ele mudou e avisa no Slack |
| `update-manifest-registry.yml` | regenera `app_manifest.csv` e `dataset_registry.csv` |
| `deploy-pages.yml` | republica o site dos apps de `web/` a cada push na `main` que toque `web/` |
| `web-check.yml` | a cada PR que toque `web/`: monta o site com o mesmo recorte do deploy, valida os JSON e a sintaxe do JS, roda `web/_export/smoke_web.py` num navegador de verdade, e **reprova se algum script ou documento for junto para o site** (tudo em `_site` vira URL, e já aconteceu de um README ir ao ar) |

Os dois últimos são do mundo JavaScript. Se um PR que mexe em `web/` falhar no
CI, é no `web-check.yml` que está o motivo.

### Workflows planejados: check de outros datasets

O padrão do PNADC deve ser replicado para os datasets que ainda não têm (RAIS,
MapBiomas, etc.).  
Ao criar um novo workflow de checagem, seguir o mesmo padrão:
- Ler `dataset_registry.csv` filtrando pela `build_function` do dataset
- Comparar versão local vs. fonte remota
- Salvar relatório em `reports/<dataset>_update_status.csv`
- Notificar Slack se `OUTDATED`

---

## Migração em andamento: remoção dos apps `_en`

**Regra ativa:** Apps com sufixo `_en` são a abordagem **antiga** e devem ser eliminados.

**Estado atual**, do `config/app_manifest.csv` em 08/12/2026, e **é dele que a
contagem sai, nunca de uma lista escrita à mão aqui**: de 52 apps, 18 estão em
`both` (lang toggle pronto), 18 em `pt` e 16 em `en`, ou seja, ainda existem 16
arquivos `app_*_en.R` no disco, um par para cada app em `pt`.

Esta seção já disse, por meses, que os migrados eram três. A lista escrita à
mão envelhece em silêncio; a coluna `language_mode` não.

**Ao trabalhar em qualquer app:**
- Se o app já tem lang toggle → não há arquivo `_en`, está correto
- Se o app ainda tem `_en` separado → **não criar novos `_en`**; ao migrar, deletar o `_en` correspondente
- Nunca criar arquivo `app_<id>_en.R` novo sob nenhuma circunstância

**Para verificar o status de migração de um app**, consulte `language_mode` em `config/app_manifest.csv`:
- `"both"` → lang toggle implementado; arquivo `_en` separado pode ser deletado
- `"pt"` → ainda usa sistema antigo; arquivo `_en` correspondente ainda é necessário

**Ao concluir o lang toggle de um app, atualizar também o site datazoom.com.br/amazonia:**

O site é mantido em um repositório separado (Amazônia). O link EN de cada visualização fica em:
```
en/viz/<app_id>.md
```

Nesse arquivo, trocar o link do Shiny de:
```
https://datazoom.shinyapps.io/app_<app_id>_en/
```
para:
```
https://datazoom.shinyapps.io/app_<app_id>/?lang=en
```

Nunca atualizar o site sem antes confirmar que o lang toggle está deployado e funcionando.

---

## Datasets do repositório

### Dados Ambientais
- **PRODES** — desmatamento anual (INPE/TerraBrasilis), nível municipal
- **MapBiomas** — cobertura e uso do solo, 1989–presente
- **SEEG** — estimativas de emissão de GEE, 1970–2020

### Dados Sociais
- **IPS** — Índice de Progresso Social da Amazônia (IMAZON), 2014 e 2018
- **DATASUS** — mortalidade e leitos hospitalares
- **PNADC** — mercado de trabalho e características socioeconômicas (IBGE, trimestral)

### Dados Econômicos
- **COMEX** — comércio exterior brasileiro (Siscomex), mensal, desde 1989.
  Os oito apps Shiny foram apagados em nov/2026; quem mostra estes dados hoje é
  `web/comex_exp_municipio/`. A base `data/comex_exp_munic_base.rds` continua,
  porque é dela que o export sai
- **RAIS** — mercado formal de trabalho, anual (Ministério do Trabalho)
- **CEMPRE** — empresas formais (IBGE), 2006–2024, com quebra de série em 2022; mapa em `web/map_dz_munic_cempre/`
- **PPM** — pecuária municipal, anual, desde 1974
- **SIGMINE** — mineração legal (ANM), municipal e estadual
- **ANEEL** — energia elétrica (geração distribuída), estadual
- **EPE** — consumo e produção de energia, estadual

---

## Planilha de Monitoramento (Google Sheets)

A planilha de monitoramento rastreia o status de UI e atualização de todos os apps. Está no Google Drive e deve ser consultada e atualizada via conector do Google Drive no Claude.

**Link:** https://docs.google.com/spreadsheets/d/1RqOPwqaO94Vxb1_Sfo8moB4tnXTqcIKHYk2YtjVpW2c/edit

**Regra obrigatória:** qualquer escrita na planilha requer aprovação explícita antes de executar. Sempre mostrar o que será alterado (app, coluna, valor antigo → novo) e aguardar confirmação.

### Estrutura da aba "Monitor de Apps"

Colunas por app:

| Coluna | Descrição |
|---|---|
| `Grupo` | Dataset ao qual o app pertence (PNADC, RAIS, ENERGIA, COMEX, etc.) |
| `App ID` | Identificador do app (sem prefixo `app_`) |
| `Idioma` | `PT`, `EN`, ou `BOTH` (BOTH = lang toggle implementado) |
| `materialSwitch` | ✅ / ❌ / ⚠️ Parcial / N/A |
| `withSpinner` | ✅ / ❌ / ⚠️ Parcial / N/A |
| `Labels (pt)` | ✅ / ❌ / ⚠️ Parcial / N/A — labels dinâmicos em PT implementados |
| `UI Completo` | ✅ Completo / ⚠️ Parcial / ❌ Pendente |
| `Lang Toggle` | ✅ / ❌ |
| `Dataset (.rds)` | Nome do arquivo `.rds` em `data/` |
| `Último deploy` | Data do último deploy (número serial Excel ou data) |
| `Periodicidade` | Frequência de atualização da fonte de dados |
| `Próxima Atualiz.` | Previsão da próxima atualização de dados |
| `Pode Excluir?` | 🗑 DEPRECADO / ⚠️ Pode excluir / vazio |
| `Observações` | Notas livres |

### Legenda de cores (referência visual)

- Verde claro — app totalmente atualizado (UI ✅ + Lang Toggle ✅)
- Vermelho claro — app DEPRECADO, a excluir
- Amarelo claro — app `_en` cujo par PT já tem lang toggle (pode excluir)
- Azul claro — app em inglês (`_en`) ainda ativo

### Quando consultar a planilha

- Ao perguntar sobre status de qualquer app
- Ao verificar quais apps ainda precisam de migração de UI
- Ao identificar apps `_en` que podem ser deletados
- Ao planejar próximas atualizações de dados

### Quando atualizar a planilha

Sempre que uma das seguintes mudanças for concluída:
- `materialSwitch` implementado em um app
- `withSpinner` adicionado
- Lang toggle implementado (atualizar também `Idioma` para `BOTH`)
- App `_en` deletado
- Deploy realizado (atualizar `Último deploy`)
- Dataset atualizado (atualizar `Próxima Atualiz.`)
