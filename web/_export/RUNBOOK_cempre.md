# Como regerar e publicar os dados do mapa CEMPRE (map_dz_munic_cempre)

O app em `web/map_dz_munic_cempre/` é estático: HTML, CSS e JavaScript lendo
arquivos JSON e GeoJSON. Não tem servidor, não tem R rodando em produção.

**Quando usar este documento:** sempre que o `.rds` do CEMPRE for atualizado.
Enquanto ninguém rodar os passos abaixo, o site continua mostrando os dados
antigos, mesmo que o `.rds` no repositório já esteja novo. Não existe nada
automático hoje.

O CEMPRE é anual, então isso acontece uma vez por ano — o que é justamente o
motivo de estar escrito: ninguém lembra de um procedimento que roda uma vez
ao ano.

Quem faz isso não precisa saber JavaScript. É um comando de R e um `git push`.

---

## 1. Pré-requisitos

```r
install.packages(c("dplyr", "sf", "jsonlite", "readr"))
```

O `sf` é o mais chato de instalar, porque depende de bibliotecas de sistema
(GDAL, GEOS, PROJ). Aqui ele não é opcional: este app é um mapa e o script
sempre reexporta a geometria.

Todos os comandos rodam a partir da raiz do repositório.

---

## 2. Regerar os dados

```sh
Rscript web/_export/export_cempre_mapa.R
```

Lê:
- `data/cempre_municipality_dza.rds` — os atributos (as 4 variáveis por município e
  ano; script `data-raw/cempre_municipality.R`)
- `global/munic_shapefile.rds` — polígonos dos municípios
- `global/states_boundary.rds` — fronteiras estaduais
- `global/legal_amazon_boundary.rds` — contorno da Amazônia Legal
- `data/population.rds` e `data/pibmunic.rds` — os denominadores da medida
  pela população (por 100 mil habitantes nas contagens, por habitante nos
  salários) e de "% do PIB" (scripts `data-raw/population.R` e
  `data-raw/pibmunic.R`)
- `data/inpc.rds` — o INPC mensal, para os salários em valores reais (script
  `data-raw/inpc.R`)

Escreve em `web/map_dz_munic_cempre/data/`:
`attributes.json`, `dictionary.json`, `municipalities.geojson`,
`states_boundary.geojson` e `legal_amazon_boundary.geojson` (~8,6 MB no total,
quase tudo geometria).

Se terminar com erro de arquivo não encontrado, é porque o `.rds` do CEMPRE não
foi gerado ainda — veja `config/dataset_registry.csv` para o script que o
constrói.

### Antes do export: as bases

A cada atualização, nesta ordem, na raiz do repositório:

```r
source("data-raw/cempre_municipality.R")  # CEMPRE: para sem baixar nada se não houver ano novo
source("data-raw/inpc.R")                 # INPC, para os salários reais
```

A população e o PIB municipal têm scripts próprios (`data-raw/population.R` e
`data-raw/pibmunic.R`): rode-os também se o IBGE tiver publicado dado novo.

**Os anos do app saem da base do CEMPRE** (hoje, 2006-2024). O slider, o ano
de abertura e os fatores de preço acompanham; não há ano fixo no export.

**Quebra de série em 2022.** O IBGE encerrou a tabela 6449 em 2021 e publica
2022 em diante na 9418, com outra metodologia, e as duas não são comparáveis
(ver `data-raw/README_cempre_data.md`). O export lê a coluna `tabela_sidra` da
base e grava o primeiro ano da série nova em `dictionary.json`
(`quebra_serie`). Com isso o app interrompe a sparkline nesse ponto, escreve
uma nota embaixo do slider, abre o "Comparar anos" dentro da série antiga e
avisa quando os dois anos ficam de lados diferentes da quebra.

**Salários reais.** Saem em R$ do último ano com os 12 meses do INPC (hoje,
"R$ de 2025"). Esse ano avança sozinho: rodar o INPC e o export de novo em
2027 passa o app para R$ de 2026, e o rótulo do app acompanha, porque vem do
`dictionary.json`. Para travar um ano, ver `ano_base_precos` no export. O
export para com erro se faltar o INPC de algum ano do CEMPRE. O porquê do
INPC, e não do IPCA, está em `data-raw/README_inpc_data.md`.

**Denominadores que faltam.** A população de 2023 não existe no IBGE: o export
a preenche com a média geométrica de 2022 e 2024, município a município. O PIB
municipal sai uns dois anos depois do CEMPRE (o de 2024 foi adiado para 2027):
nesses anos, "% do PIB" fica sem dado e o app diz por quê embaixo dos botões.

**Rótulos.** O rótulo, a unidade e a nota de cada variável ficam no próprio
export (`dic_pt` e `dic_en`), e não mais em `data/dz_munic_dic.csv`, que é dos
apps Shiny. É ali que se muda o texto que aparece no app.

### A paleta não é regerada aqui

`web/_export/build_sequential_ramp.mjs` gera a escala de 9 cores usada pelo mapa
e está **fixa** no `app.js` (`PALETTE_CONTINUOUS`). Não precisa rodar na
atualização de dados; só se alguém quiser mudar a paleta. Nesse caso:

```sh
node web/_export/build_sequential_ramp.mjs
```

e cole o resultado no `app.js`. O cabeçalho do script explica como validar o
resultado.

---

## 3. Conferir antes de publicar

### 3a. Abrir localmente

```sh
cd web/map_dz_munic_cempre
python3 -m http.server 8000
```

E abrir <http://localhost:8000>. Não adianta abrir o `index.html` com dois
cliques: o navegador bloqueia a leitura dos JSON em `file://`.

Vale conferir: o mapa colore, o slider de ano anda, o "Comparar anos" abre o
gráfico de dumbbell, e "Salvar imagem" baixa um PNG. Em "Salários", o
alternador "Nominais / Reais" deve mudar a legenda de "R$" para "R$ de <ano>".

### 3b. O ano novo apareceu?

O slider deve ir até o ano novo. O intervalo sai do próprio dado, não há nada
fixo no script para editar.

### 3c. Commitar

```sh
git add web/map_dz_munic_cempre/data
git commit -m "atualiza dados do mapa CEMPRE"
git push
```

---

## 4. Publicar

**É só fazer merge na `main`.**

O GitHub Pages serve este repositório direto, e o workflow
`.github/workflows/deploy-pages.yml` republica a cada push na `main` que toque
`web/`. Não há repositório de staging, nem `rsync`, nem passo manual.

```sh
git add web/map_dz_munic_cempre/data
git commit -m "atualiza dados do mapa CEMPRE"
git push
```

Abra um PR como de costume. O `web-check.yml` valida os JSON e o JS antes do
merge; o `deploy-pages.yml` publica depois.

### O que vai ao ar, e o que não vai

O workflow monta o site copiando `web/` **sem a pasta `_export/`**:

```
web/
  map_dz_munic_cempre/   → vai ao ar
  shared/                → vai ao ar
  _export/               → NÃO vai: scripts e guias, inclusive este arquivo
```

Se você acrescentar um script ou um `.md` fora do `_export/`, o `web-check.yml`
**falha** e diz onde.

### Acompanhar a publicação

Na aba **Actions** do repositório, o workflow *Deploy web apps to GitHub Pages*.
Costuma levar de um a três minutos.

## 5. Armadilhas conhecidas

**O site não mudou depois do deploy.** O CDN guarda `index.html`, `app.js` e
`style.css` por cerca de 10 minutos, e o navegador guarda o CSS e o JS por
conta própria. Antes de concluir que quebrou alguma coisa, dê um reload forçado
(Ctrl+Shift+R ou Cmd+Shift+R) e espere alguns minutos.

**O mapa aparece mas sem cor.** O `attributes.json` não foi gerado ou não foi
commitado. Confira o `git status`.

**"Não foi possível carregar os dados."** Algum arquivo de `data/` não chegou
ao servidor. O botão "Tentar novamente" recarrega a página; se persistir, veja
o console do navegador para saber qual arquivo deu 404.

**Leaflet vem de CDN.** O app carrega Leaflet de `unpkg.com`. Se a unpkg estiver
fora do ar, o mapa não abre. Não há fallback local hoje.

---

## 6. O que alimenta o quê

| `.rds` de origem | JSON gerado |
|---|---|
| `data/cempre_municipality_dza.rds` | `attributes.json`, `dictionary.json` |
| `data/population.rds`, `data/pibmunic.rds` | `attributes.json` (colunas `populacao` e `pib`) |
| `data/inpc.rds` | `dictionary.json` (`precos`: índice, ano-base e fator de cada ano) |
| `global/munic_shapefile.rds` | `municipalities.geojson` |
| `global/states_boundary.rds` | `states_boundary.geojson` |
| `global/legal_amazon_boundary.rds` | `legal_amazon_boundary.geojson` |

A geometria praticamente não muda entre atualizações — ela é reexportada junto
só porque o script é um só. Se um dia isso incomodar (são ~8 MB), vale separar
em dois scripts: um para a geometria, que quase nunca muda, e outro para os
atributos. O raciocínio está escrito em `ARQUITETURA_dados_web.md`, que chega
junto com o PR do COMEX (#257) — se ele ainda não tiver sido mergeado, o
arquivo não existe aqui.
