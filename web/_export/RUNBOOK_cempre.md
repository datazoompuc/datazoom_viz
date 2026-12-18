# CEMPRE: atualizar a base e os dados do mapa

Este procedimento atualiza a série histórica do CEMPRE até 2021 e exporta os
arquivos estáticos consumidos por `web/map_dz_munic_cempre/`. A série publicada
pelo IBGE a partir de 2022 tem quebra metodológica; ela não entra neste fluxo.

## 1. Dependências e fonte

A base central é obtida diretamente da API pública do SIDRA/IBGE, tabela 6449,
classificação CNAE 2.0 = Total (código 117897), para os quatro indicadores
municipais. O script usa o manifest de `datazoom.amazonia` para os anos que ele
conhece e inclui 2021 como exceção explícita, pois a tabela do SIDRA chega a
2021 e o manifest instalado pode ainda terminar em 2020.

Para construir ou atualizar a base, são necessários R, `jsonlite`,
`datazoom.amazonia` e conexão com `apisidra.ibge.gov.br`. Para exportar, instale
`dplyr`, `tidyr`, `sf`, `jsonlite`, `data.table` e `datazoom.amazonia`.
O `sf` depende de GDAL, GEOS e PROJ.

## 2. Atualizar a base central

Execute da raiz do repositório:

```sh
Rscript data-raw/cempre_municipality.R
```

O script:

- confere esquema, códigos, anos e chave `cod_ibge × ano` da base existente;
- consulta totais estaduais na tabela 6449 e confere os anos já guardados contra
  a soma municipal (tolerância de 1% para diferenças pequenas de agregação);
- baixa apenas os anos faltantes por padrão — atualmente, 2021 — com até três
  tentativas e pausa crescente em falhas de conexão;
- guarda respostas verificadas em `tempdir()` para reaproveitamento na sessão;
- preserva `NA` e zeros como publicados; rejeita payloads incompletos ou inválidos;
- grava um RDS temporário, valida a chave e a contagem e só então substitui a
  base, mantendo o arquivo anterior para rollback.

Para reprocessar todos os anos 2006–2021 a partir do SIDRA, altere
`forcar_atualizacao <- FALSE` para `TRUE` no topo do script. Isso pode baixar
um volume maior de dados. Se a comparação estadual exceder 1%, o processo para
sem gravar; investigue revisão da fonte ou falha de cobertura antes de forçar.

O script não adiciona 2022–2024. A tabela antiga 6449 termina em 2021; os anos
seguintes pertencem à série após a quebra metodológica.

## 3. Exportar os arquivos do mapa

Depois de atualizar e conferir a base central:

```sh
Rscript web/_export/export_cempre_mapa.R
```

O exportador deriva o período do RDS central e confirma que os anos são anuais
sem lacunas, como requer o slider atual. Seleciona os 772 municípios da
Amazônia Legal definidos pela geometria, valida a correspondência de códigos,
nomes e chaves, preserva ausências e verifica os atributos serializados.

Os cinco arquivos são gerados numa pasta temporária. O script valida JSON,
GeoJSON, cobertura, chaves, dicionários e valores antes de trocar a pasta de
produção; se a troca falhar, tenta restaurar o conjunto anterior.

Entradas do exportador:

| Entrada | Uso |
|---|---|
| `data/cempre_municipality_dza.rds` | Indicadores município-ano |
| `data/population.rds` | Denominador de população |
| `data/pibmunic.rds` | Denominador de PIB |
| `data/dz_munic_dic.csv`, `data/dz_munic_dic_en.csv` | Rótulos e unidades PT/EN |
| `datazoom.amazonia::municipalities` | Nome, UF e recorte da Amazônia Legal |
| `global/munic_shapefile.rds` | Geometrias municipais |
| `global/states_boundary.rds` | Limites estaduais |
| `global/legal_amazon_boundary.rds` | Contorno da Amazônia Legal |

Arquivos gerados em `web/map_dz_munic_cempre/data/`:

- `attributes.json`
- `dictionary.json`
- `municipalities.geojson`
- `states_boundary.geojson`
- `legal_amazon_boundary.geojson`

## 4. Conferência local

O app pode ser aberto localmente por um servidor HTTP:

```sh
cd web/map_dz_munic_cempre
python3 -m http.server 8000
```

Abra `http://localhost:8000`. Confira o mapa, a legenda, o slider até 2021,
o padrão visual dos dados ausentes, a comparação de anos e o botão de salvar
imagem. A sonda de interface pode ser executada com:

```sh
python3 web/_export/smoke_web.py web/
```

Os casos do CEMPRE incluem os anos inicial, intermediário e final da série.

## 5. Unidades e quebra metodológica

A variável de salários e remunerações (SIDRA 662) é publicada em mil reais; o
exportador multiplica por 1.000 para que o app receba R$. O PIB municipal também
é publicado em mil reais e convertido para reais. São valores nominais, sem
deflator. Ausências permanecem `null` no JSON e não viram zero.

O IBGE informa que 2022 inicia uma série com quebra metodológica e não é
comparável diretamente com 2007–2021. Uma futura integração de 2022–2024 deve
definir e exibir essa separação antes de ampliar o período do mapa.

## 6. Publicação

Revise os arquivos alterados e a saída de `git status`. Após revisão, inclua no
commit apenas o RDS e os cinco arquivos de produção do mapa, além dos scripts e
documentação relacionados. O mapa estático usa esses arquivos diretamente; não
há etapa automática de geração em produção.
