############################################################
# Export static JSON and GeoJSON for the JS rebuild of app_ts_comex_exp_municipio
#
# Reads ONE source for trade data: data/comex_exp_munic_base.rds, the long-format COMEX
# base built by data-raw/comex.R (see data-raw/README_comex_data.md). One row per
# ano x SH4 x municipio x pais de destino, carrying valor_fob (US$ FOB
# nominal) and kg_liquido, with the PT/EN labels for product, chapter,
# section and country already joined in.
#
# Geometry for the map view comes from global/*.rds shapefiles (munic_shapefile.rds,
# states_boundary.rds, legal_amazon_boundary.rds) and municipality metadata from
# datazoom.amazonia::municipalities.
#
# All views (Ranking, Composição, Tendências, Explorar, Variação e Mapa) are derived
# here in one pass directly from the single long base.
#
# Run from repo root: Rscript web/_export/export_comex_exp_municipio.R
############################################################

library(dplyr)
library(tidyr)
library(jsonlite)
library(sf)
library(stringi)

out_dir <- "web/comex_exp_municipio/data"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

# ---- Ordenacao de texto: nunca pelo sort() do R ----
# Os indices dos JSON sao POSICIONAIS: a celula guarda a posicao do nome na
# lista de nomes. Entao a ordem da lista renumera todas as celulas sem mudar
# um dado sequer. E o `sort()` do R ordena texto pelo LC_COLLATE da maquina:
# aqui "Igarapé do Meio" vem antes de "Igarapé-Açu", e na maquina que gerou os
# arquivos em novembro vinha depois. O resultado e um diff de milhares de
# linhas a cada troca de maquina, que esconde a mudanca de verdade no meio.
#
# `stri_sort(locale = "pt_BR")` da a mesma ordem em qualquer maquina. Esta
# mudanca reordena os arquivos UMA vez, para a ordem que esta maquina ja
# produzia, e depois disso nenhuma maquina os reordena mais.
#
# `arrange()` do dplyr nao precisa: desde a 1.1 ele usa o locale C para texto.
# `sort()` de CODIGO (SH4, SH2, pais) tambem nao: codigo e ASCII e a ordem nao
# depende de locale, o que o comentario do bloco `mundo` ja registra.
ordena_texto <- function(x) stri_sort(x, locale = "pt_BR")

base <- readRDS("data/comex_exp_munic_base.rds")

# A base traz o nome do município desde o merge de nov/2026, então não há
# mais join com auxiliar nenhum. Falha alto se a coluna sumir, em vez de
# exportar JSON com null.
if (!"municipio" %in% names(base)) {
  stop("a base nao tem a coluna `municipio` — o export depende dela para as chaves do app")
}
faltando <- sum(is.na(base$municipio))
if (faltando > 0) {
  stop(sprintf("%d linhas sem nome de municipio na base", faltando))
}

# As duas medidas, com os nomes curtos que os JSON usam.
base <- base %>% mutate(valor = valor_fob, kg = kg_liquido)

# ---- Year range and partial years ----
# The base can end on an incomplete year (2026 has 9 months). Shipping that
# without saying so makes every chart show a drop that is an artefact of the
# calendar, not of trade: 2026 at 9 months is 14% BELOW 2025, while the same
# 9 months annualised are 14% ABOVE it. The app needs enough metadata to
# label the partial year and to open on the last complete one. Nothing is
# annualised or extrapolated here — that would be inventing data.
anos_meta <- base %>%
  distinct(ano, n_meses, ano_parcial) %>%
  arrange(ano)

year_inicio <- min(anos_meta$ano)
year_final <- max(anos_meta$ano)
completos <- anos_meta$ano[!anos_meta$ano_parcial]
year_final_completo <- if (length(completos)) max(completos) else year_final

parciais <- anos_meta %>% filter(ano_parcial)
anos_parciais <- if (nrow(parciais)) {
  setNames(as.list(as.integer(parciais$n_meses)), as.character(parciais$ano))
} else {
  setNames(list(), character(0))
}

# ---- Per-aggregation outputs (SEC and SH2) ----
#
# Both levels are the same three outputs over the same base, differing only
# in which column carries the category — hence one function called twice
# rather than duplicated blocks. The category KEY stays the Portuguese name
# (not the code), because that is what the app already keys on and what
# products_*.json maps to a translated label; switching to codes would be a
# gratuitous breaking change.
export_aggregation <- function(level, col_pt, col_en) {
  # Summing over cod_pais AND cod_sh4: the base is finer than this view
  # needs, so collapse to municipio x categoria x ano first.
  por_municipio <- base %>%
    group_by(municipio, produto = .data[[col_pt]], ano) %>%
    summarise(valor = sum(valor), kg = sum(kg), .groups = "drop") %>%
    filter(valor > 0 | kg > 0)

  # Region-wide composition: one more collapse, over municipality.
  composition <- por_municipio %>%
    group_by(produto, ano) %>%
    summarise(valor = round(sum(valor)), kg = round(sum(kg)), .groups = "drop") %>%
    arrange(produto, ano)

  write_json(composition, file.path(out_dir, sprintf("composition_%s.json", level)),
             dataframe = "rows", auto_unbox = TRUE)

  # Sparse index-referencing format: the municipio x categoria x ano grid is
  # 6.3% dense at SEC and 2.3% at SH2, so the full grid is mostly zeros and
  # repeating names per cell dominates the file. Lookup arrays plus
  # [municipio_idx, produto_idx, ano, valor] with zeros dropped is ~28x
  # smaller at SH2 than the same data as a nested object.
  municipios_idx <- ordena_texto(unique(por_municipio$municipio))
  produtos_idx <- ordena_texto(unique(por_municipio$produto))

  muni_composition <- list(
    municipios = municipios_idx,
    produtos = produtos_idx,
    cells = por_municipio %>%
      transmute(
        municipio_idx = match(municipio, municipios_idx) - 1L,
        produto_idx = match(produto, produtos_idx) - 1L,
        ano = as.integer(ano),
        valor = round(valor),
        kg = round(kg)
      ) %>%
      as.matrix() %>%
      unname()
  )
  write_json(muni_composition, file.path(out_dir, sprintf("municipality_composition_%s.json", level)),
             auto_unbox = TRUE)

  # PT/EN labels for every category actually present. Both come from the
  # base now; the four dictionary CSVs this used to read are gone.
  dic <- base %>%
    distinct(var = .data[[col_pt]], label_en = .data[[col_en]]) %>%
    filter(var %in% produtos_idx) %>%
    arrange(var)

  products <- list(
    pt = dic %>% transmute(var, label = var),
    en = dic %>% transmute(var, label = coalesce(label_en, var))
  )
  write_json(products, file.path(out_dir, sprintf("products_%s.json", level)),
             dataframe = "rows", auto_unbox = TRUE, pretty = TRUE)

  cat(sprintf(" - %d categorias, %d celulas nao-zero (%s)\n",
              length(produtos_idx), nrow(por_municipio), level))
}

export_aggregation("sec", "sec_pt", "sec_en")
export_aggregation("sh2", "sh2_pt", "sh2_en")

# ---- Destination country ----
#
# Same three outputs as a SEC/SH2 aggregation, with the destination country
# in the categorical slot instead of a product category. Kept as its own
# block (rather than a third export_aggregation call) only because the
# column names and output filenames differ; the shape is identical, which
# is what lets the app treat "pais" as just another level.
#
# Lazily fetched by the app: the municipio x pais x ano grid is 2.7% dense,
# so the sparse format matters even more here than for SH2.

por_pais_municipio <- base %>%
  group_by(municipio, pais = pais_pt, ano) %>%
  summarise(valor = sum(valor), kg = sum(kg), .groups = "drop") %>%
  filter(valor > 0 | kg > 0)

composition_pais <- por_pais_municipio %>%
  group_by(pais, ano) %>%
  summarise(valor = round(sum(valor)), kg = round(sum(kg)), .groups = "drop") %>%
  arrange(pais, ano)

write_json(composition_pais, file.path(out_dir, "composition_pais.json"),
           dataframe = "rows", auto_unbox = TRUE)

paises_idx <- ordena_texto(unique(por_pais_municipio$pais))
municipios_pais_idx <- ordena_texto(unique(por_pais_municipio$municipio))

muni_pais <- list(
  municipios = municipios_pais_idx,
  paises = paises_idx,
  cells = por_pais_municipio %>%
    transmute(
      municipio_idx = match(municipio, municipios_pais_idx) - 1L,
      pais_idx = match(pais, paises_idx) - 1L,
      ano = as.integer(ano),
      valor = round(valor),
      kg = round(kg)
    ) %>%
    as.matrix() %>%
    unname()
)
write_json(muni_pais, file.path(out_dir, "municipality_composition_pais.json"),
           auto_unbox = TRUE)

dic_pais <- base %>%
  distinct(var = pais_pt, label_en = pais_en) %>%
  filter(var %in% paises_idx) %>%
  arrange(var)

write_json(list(pt = dic_pais %>% transmute(var, label = var),
                en = dic_pais %>% transmute(var, label = coalesce(label_en, var))),
           file.path(out_dir, "paises.json"),
           dataframe = "rows", auto_unbox = TRUE, pretty = TRUE)

cat(sprintf(" - %d paises, %d celulas nao-zero (pais)\n",
            length(paises_idx), nrow(por_pais_municipio)))

# ---- Cruzamento municipio x SH2 x pais (issue #270) ----

# As telas de Ranking filtravam por UMA dimensao de cada vez: ou categoria de
# produto, ou pais de destino. Os dois apps Shiny que nao eram redundantes com
# este (o sankey por pais e o ranking de proporcao) cruzavam as duas, e sem isso
# nao dava para aposenta-los de verdade.
#
# Por que SH2 e nao SH4 nem SEC:
#
#     municipio x SEC  x pais x ano    133 mil celulas   1,3 MB comprimido
#     municipio x SH2  x pais x ano    173 mil           1,6 MB   <- este
#     municipio x SH4  x pais x ano    302 mil           2,9 MB
#
# SH4 ficou fora pelo peso. SEC nao precisa de arquivo proprio: cada SH2 cai em
# exatamente uma SEC (conferido abaixo), entao o app soma SH2 para chegar em SEC
# e o mapeamento viaja junto, em sec_de_produto. Um arquivo, uma fonte da
# verdade, 1,3 MB a menos.
#
# Carregado sob demanda pelo app, como o product_ranking.json: so quem filtra
# por pais paga por ele.

# O filtro vem DEPOIS da agregacao, e aceita kg > 0 com valor 0, como em
# export_aggregation(). Filtrar valor > 0 nas linhas cruas descartaria peso que
# os arquivos de uma dimensao so mantem, e o app nao fecharia no modo quilo:
# sao 15 celulas e 19 toneladas em 4,8 bilhoes, mas um numero que nao fecha
# custa mais tempo de quem confere do que esta linha.
#
# Uma diferenca que fica: aqui o kg soma com na.rm = TRUE e la sem. Hoje da no
# mesmo, porque a base nao tem kg ausente, e a conferencia de kg mais abaixo
# avisaria se passasse a ter (um NA se propagaria e o all.equal estouraria).
# Se um dia tiver, e la que esta errado: um grupo inteiro viraria NA.
cruz <- base %>%
  filter(!is.na(sh2_pt), !is.na(pais_pt)) %>%
  group_by(ano, municipio, sh2_pt, pais_pt) %>%
  summarise(valor = sum(valor), kg = sum(kg, na.rm = TRUE), .groups = "drop") %>%
  filter(valor > 0 | kg > 0)

# O app soma SH2 para formar SEC. Isso so vale se a relacao for muitos-para-um;
# se um SH2 aparecesse em duas secoes a soma contaria duas vezes, calada.
mapa_sec <- base %>%
  filter(!is.na(sh2_pt), !is.na(sec_pt)) %>%
  distinct(sh2_pt, sec_pt)
if (anyDuplicated(mapa_sec$sh2_pt) > 0) {
  repetidos <- mapa_sec$sh2_pt[duplicated(mapa_sec$sh2_pt)]
  stop("SH2 em mais de uma secao, a soma para SEC no app contaria em dobro: ",
       paste(head(unique(repetidos), 5), collapse = ", "))
}

cruz_municipios_idx <- ordena_texto(unique(cruz$municipio))
cruz_produtos_idx <- ordena_texto(unique(cruz$sh2_pt))
cruz_paises_idx <- ordena_texto(unique(cruz$pais_pt))
cruz_secoes_idx <- ordena_texto(unique(mapa_sec$sec_pt))

# Para cada SH2 do indice, em que SEC ele cai. Mesma ordem de cruz_produtos_idx.
sec_de_produto <- mapa_sec$sec_pt[match(cruz_produtos_idx, mapa_sec$sh2_pt)]
if (anyNA(sec_de_produto)) {
  stop("SH2 sem secao: ", paste(head(cruz_produtos_idx[is.na(sec_de_produto)], 5), collapse = ", "))
}

cruzamento <- list(
  municipios = cruz_municipios_idx,
  produtos = cruz_produtos_idx,
  paises = cruz_paises_idx,
  secoes = cruz_secoes_idx,
  sec_de_produto = match(sec_de_produto, cruz_secoes_idx) - 1L,
  cells = cruz %>%
    transmute(
      municipio_idx = match(municipio, cruz_municipios_idx) - 1L,
      produto_idx = match(sh2_pt, cruz_produtos_idx) - 1L,
      pais_idx = match(pais_pt, cruz_paises_idx) - 1L,
      ano = as.integer(ano),
      valor = round(valor),
      kg = round(kg)
    ) %>%
    as.matrix() %>%
    unname()
)

# O total do cruzamento tem que bater com o total da base nos mesmos filtros.
# Se uma juncao duplicasse linha, aqui estoura em vez de ir para o ar errado.
filtrada <- base %>% filter(!is.na(sh2_pt), !is.na(pais_pt))
total_base <- sum(filtrada$valor)
total_cruz <- sum(cruz$valor)
if (!isTRUE(all.equal(total_base, total_cruz))) {
  stop(sprintf("Cruzamento nao fecha com a base em valor: %.0f vs %.0f", total_base, total_cruz))
}
# O peso tambem, e nao por simetria: e justamente o filtro `valor > 0 | kg > 0`
# acima que o mantem fechado. Sem esta conferencia, trocar aquele filtro de volta
# passaria batido, porque o total em dolar continuaria certo.
total_base_kg <- sum(filtrada$kg, na.rm = TRUE)
total_cruz_kg <- sum(cruz$kg)
if (!isTRUE(all.equal(total_base_kg, total_cruz_kg))) {
  stop(sprintf("Cruzamento nao fecha com a base em kg: %.0f vs %.0f", total_base_kg, total_cruz_kg))
}

write_json(cruzamento, file.path(out_dir, "municipality_sh2_pais.json"), auto_unbox = TRUE)

cat(sprintf(" - cruzamento: %d municipios x %d SH2 x %d paises, %d celulas nao-zero (%.1f MB)\n",
            length(cruz_municipios_idx), length(cruz_produtos_idx), length(cruz_paises_idx),
            nrow(cruz), file.size(file.path(out_dir, "municipality_sh2_pais.json")) / 1024^2))

# ---- Municipality and region totals (all products, all destinations) ----

munic_totals <- base %>%
  group_by(municipio, ano) %>%
  summarise(valor = round(sum(valor)), kg = round(sum(kg)), .groups = "drop") %>%
  arrange(municipio, ano)

write_json(munic_totals, file.path(out_dir, "municipality_totals.json"),
           dataframe = "rows", auto_unbox = TRUE)

region_totals <- base %>%
  group_by(ano) %>%
  summarise(valor = round(sum(valor)), kg = round(sum(kg)), .groups = "drop") %>%
  arrange(ano)

write_json(region_totals, file.path(out_dir, "region_totals.json"),
           dataframe = "rows", auto_unbox = TRUE)

# ---- SH4 product ranking ----
# Lazily fetched by the app (~1.7MB), so it stays its own file even though
# it is generated here: file splitting follows what the browser needs, which
# is a separate decision from how many scripts there are.

sh4_long <- base %>%
  group_by(municipio, produto_code = cod_sh4, ano) %>%
  summarise(valor = sum(valor), kg = sum(kg), .groups = "drop") %>%
  filter(valor > 0 | kg > 0)

sh4_municipios <- ordena_texto(unique(sh4_long$municipio))
sh4_codes <- sort(unique(sh4_long$produto_code))

sh4_labels <- base %>%
  distinct(code = cod_sh4, label_pt = sh4_pt, label_en = sh4_en) %>%
  filter(code %in% sh4_codes) %>%
  arrange(code)

produtos <- lapply(seq_len(nrow(sh4_labels)), function(i) {
  list(code = sh4_labels$code[i],
       label_pt = sh4_labels$label_pt[i],
       label_en = sh4_labels$label_en[i])
})

product_ranking <- list(
  municipios = sh4_municipios,
  produtos = produtos,
  cells = sh4_long %>%
    transmute(
      produto_idx = match(produto_code, sh4_codes) - 1L,
      municipio_idx = match(municipio, sh4_municipios) - 1L,
      ano = as.integer(ano),
      valor = round(valor),
      kg = round(kg)
    ) %>%
    as.matrix() %>%
    unname()
)

write_json(product_ranking, file.path(out_dir, "product_ranking.json"), auto_unbox = TRUE)

# ---- App metadata ----

# ---- Denominadores para as medidas relativas ----
#
# Populacao e PIB por municipio e ano, para exportacao per capita e como % do
# PIB. Um arquivo so, carregado sob demanda: quem fica em valor ou quilo nao
# paga por ele.
#
# A CHAVE E O CODIGO DO IBGE, NUNCA O NOME. As tres bases escrevem o nome de
# jeitos diferentes: o COMEX traz "Acailandia - MA" acentuado, population.rds
# traz "Abadia de Goias - GO" sem acento nenhum. Casar por nome perde 210 dos
# 450 municipios do app, exatamente os que tem acento, e perde calado: o join
# devolve NA e o indicador some para quase metade da lista. Pelo codigo, os 450
# casam em todo ano que existe.
#
# COBERTURA, QUE NAO E A MESMA DA BASE DE COMEX (1997-2026):
#
#   populacao   2001-2026, SEM 2023   o IBGE nao estimou no ano do Censo
#   PIB         2002-2023             o IBGE publica com uns dois anos de atraso
#
# Nenhum dos dois e preenchido nem extrapolado. Onde nao ha denominador o
# indicador nao existe, do mesmo jeito que o app ja trata ano parcial: um
# numero inventado fica indistinguivel de um medido. Ver GUIA_base_long.md §4,
# "denominador externo acaba antes da serie".
#
# O PIB VAI EM R$ MIL CORRENTES, como o IBGE publica, e a exportacao esta em
# US$ FOB. A divisao entre os dois PRECISA DE CAMBIO, nao de deflator, e o
# cambio foi de 1,10 a 5,50 no periodo. Por isso aqui so sai o PIB cru, com a
# unidade declarada: quem montar o indicador tem que converter antes, e a
# escolha da taxa e decisao de metodo.

cods_app <- unique(as.character(base$cod_municipio))

# Le a base inteira da Amazonia Legal, NAO so os municipios que exportam.
#
# Essa distincao e o indicador inteiro. As celulas por municipio so precisam
# dos 450 que o app ranqueia, mas o DENOMINADOR DE ESCOPO ("por habitante da
# Amazonia Legal", "do Para") tem que somar os 772 municipios da regiao:
# municipio que nunca exportou continua tendo habitante e continua tendo PIB.
#
# Restringir os dois aos 450 infla o indicador agregado, e muito onde poucos
# municipios exportam: no Maranhao sao 49 de 181, e o denominador sai 43%
# menor, o que empurra o numero 76% para cima com "Total exportado no ano"
# escrito do lado. Na regiao inteira sao 22,1 de 26,5 milhoes de habitantes.
le_denominador <- function(caminho, coluna, rotulo) {
  d <- readRDS(caminho) %>%
    filter(nivel == "municipio", amazonia_legal == 1) %>%
    transmute(cod = as.character(cod_ibge), uf = uf, ano = as.integer(ano),
              valor = .data[[coluna]]) %>%
    filter(!is.na(valor))
  if (anyDuplicated(d[c("cod", "ano")]) > 0) {
    stop(rotulo, ": mais de uma linha para o mesmo municipio e ano")
  }
  # Nada e descartado por ano incompleto, e isso e deliberado: municipio novo
  # nao tem denominador antes de existir. Mojui dos Campos foi instalado em
  # 2013, entao 2001 tem 447 dos 450 e isso esta CERTO. Uma regra de "so entra
  # ano completo" jogaria fora uma decada de dado bom de 447 municipios por
  # causa de tres que ainda nao tinham sido criados. Cada par municipio-ano que
  # existe entra; o que nao existe simplesmente nao esta nas celulas, e o app
  # nao mostra o indicador ali.
  #
  # O aviso abaixo continua, porque ano baixado pela metade tem a mesma cara.
  # Quem separa os dois casos e a ordem de grandeza: faltar um punhado e
  # municipio novo, faltar muito e download truncado. As bases de origem ja tem
  # conferencia propria para isso (ver data-raw/README_population_data.md).
  n_amz <- length(unique(d$cod))
  ralos <- d %>% count(ano) %>% filter(n < 0.95 * n_amz)
  if (nrow(ralos)) {
    message(sprintf(" - %s: ANO RALO, conferir se a base de origem baixou inteira: %s",
                    rotulo,
                    paste(sprintf("%d (%d de %d)", ralos$ano, ralos$n, n_amz),
                          collapse = ", ")))
  }
  d
}

# Os agregados saem prontos do R, somados sobre a Amazonia Legal inteira, em
# vez de o navegador soma-los a partir das celulas. As celulas so tem os 450
# municipios do app, entao somar la daria justamente o denominador errado que
# este bloco existe para evitar.
agrega <- function(d) {
  list(
    regiao = d %>% group_by(ano) %>% summarise(v = round(sum(valor)), .groups = "drop") %>%
      arrange(ano) %>% as.matrix() %>% unname(),
    # Por UF NAO vai como matriz: as.matrix() numa tabela com coluna de texto
    # converte TUDO para texto, e o ano viraria "2001" e o valor " 574355",
    # com espaco de alinhamento. Sai como lista de registros, que o jsonlite
    # escreve com os tipos certos.
    uf = d %>% group_by(uf, ano) %>% summarise(v = round(sum(valor)), .groups = "drop") %>%
      arrange(uf, ano)
  )
}

den_pop <- le_denominador("data/population.rds", "populacao", "populacao")
den_pib <- le_denominador("data/pibmunic.rds", "pib", "pib")

# O cambio viaja junto com o PIB, nao convertido nele.
#
# O PIB sai em R$ mil, como o IBGE publica, e a taxa sai do lado. Quem divide
# e o navegador: pib * 1000 / cambio_medio[ano] da o PIB em US$, na mesma
# moeda da exportacao. Guardar o PIB ja convertido seria menos codigo no app e
# pior em tudo o mais. Assim quem abrir o JSON ve as duas coisas que a conta
# usou, a taxa aparece no tooltip para a conversao nao ser invisivel, e trocar
# de serie cambial no futuro nao obriga a reexportar o PIB.
#
# Sao 30 linhas: o arquivo nao sente.
cambio <- readRDS("data/cambio_anual.rds") %>%
  transmute(ano = as.integer(ano), cambio_medio)

# Ano de PIB sem cambio nao tem como virar indicador, e sumir calado seria o
# pior jeito de descobrir isso.
sem_cambio <- setdiff(unique(den_pib$ano), cambio$ano)
if (length(sem_cambio)) {
  stop("anos com PIB e sem cambio (rodar data-raw/cambio.R): ",
       paste(sort(sem_cambio), collapse = ", "))
}

# O nome do municipio vem da base de COMEX, que e a que o app usa como chave em
# todos os outros arquivos. Traduzir o codigo aqui evita que o app tenha que
# conhecer codigo nenhum.
nome_de <- base %>% distinct(cod = as.character(cod_municipio), municipio)
if (anyDuplicated(nome_de$cod) > 0) stop("o mesmo codigo de municipio com dois nomes na base")

denom_municipios <- ordena_texto(unique(nome_de$municipio))
celulas <- function(d) {
  d %>%
    inner_join(nome_de, by = "cod") %>%
    transmute(municipio_idx = match(municipio, denom_municipios) - 1L,
              ano = ano, valor = round(valor)) %>%
    arrange(municipio_idx, ano) %>%
    as.matrix() %>%
    unname()
}

# ------------------------------------------------------------------ BACI
# Total exportado NO MUNDO por ano, para a medida "% das exportacoes
# mundiais". O BACI publica em mil US$ e a COMEX em US$ FOB: a conversao
# acontece aqui, uma vez so, para o app precisar apenas dividir.
#
# A agregacao por capitulo sai de substr(cod_sh4, 1, 2), NUNCA de uma juncao
# com os SH4 que a Amazonia exporta: o BACI tem 117 posicoes que ela nunca
# exportou, e ignora-las encolheria o denominador. Foi exatamente esse o erro
# do denominador de populacao na primeira versao das medidas relativas, e a
# licao esta no ARQUITETURA.md: denominador errado nao quebra nada na tela.
baci <- readRDS("data/baci.rds") %>%
  mutate(cod_sh2 = substr(cod_sh4, 1, 2))

# Capitulo -> secao e capitulo -> nome, tirados da propria base, que e de onde
# saem os rotulos que o app usa como chave de categoria (o campo `var` de
# products_sec/sh2.json e o nome em portugues).
cap_secao <- base %>% distinct(cod_sh2, cat = sec_pt)
cap_nome  <- base %>% distinct(cod_sh2, cat = sh2_pt)
if (anyDuplicated(cap_secao$cod_sh2) > 0) stop("um capitulo com mais de uma secao")
if (anyDuplicated(cap_nome$cod_sh2) > 0) stop("um capitulo com mais de um nome")

sem_mapa <- setdiff(unique(baci$cod_sh2), cap_secao$cod_sh2)
if (length(sem_mapa) > 0) {
  stop("capitulo do BACI sem secao na base: ", paste(sem_mapa, collapse = ", "))
}

# O capitulo 99 ("Transacoes especiais") existe na COMEX e nao no BACI, entao
# entra no numerador e nao no denominador. O vies e relativo e pequeno: 1,003%
# no pior ano (2000), mediana 0,364%, no maximo 0,250% na ultima decada, bem
# abaixo da precisao que a tela mostra. Carregar o valor do capitulo 99 por
# municipio, por pais e por ano em todos os arquivos so para subtrai-lo
# custaria muito mais do que o erro que corrige. Quem escolhe a secao
# "Transacoes especiais" cai no estado de "sem denominador", que ja existe.
baci_anos <- sort(intersect(unique(baci$ano), unique(base$ano)))
if (length(baci_anos) == 0) stop("BACI e COMEX sem nenhum ano em comum")

em_dolar <- function(v) round(sum(v) * 1000)

mundo_all <- baci %>%
  filter(ano %in% baci_anos) %>%
  group_by(ano) %>%
  summarise(v = em_dolar(valor_total), .groups = "drop") %>%
  arrange(ano) %>%
  as.matrix() %>%
  unname()

# Indice inteiro, e nao o nome, nas celulas: as.matrix() numa tabela com
# coluna de texto converte TUDO para texto (ver o comentario de agrega()).
celulas_mundo <- function(chave) {
  d <- baci %>%
    filter(ano %in% baci_anos) %>%
    left_join(chave, by = "cod_sh2") %>%
    group_by(cat, ano) %>%
    summarise(v = em_dolar(valor_total), .groups = "drop")
  if (anyNA(d$cat)) stop("categoria NA depois da juncao com o mapa de capitulos")
  nomes <- ordena_texto(unique(d$cat))
  list(
    nomes = nomes,
    celulas = d %>%
      transmute(cat_idx = match(cat, nomes) - 1L, ano = ano, v = v) %>%
      arrange(cat_idx, ano) %>%
      as.matrix() %>%
      unname()
  )
}
mundo_sec <- celulas_mundo(cap_secao)
mundo_sh2 <- celulas_mundo(cap_nome)

# A mesma pergunta nos niveis agregados, e aqui ela PARA em vez de retirar: uma
# secao inteira passando do comercio mundial dela nao e residuo de nomenclatura,
# e sinal de que o denominador esta errado (unidade esquecida, por exemplo). Hoje
# o maximo e 14,1% ("Sementes e frutos oleaginosos", 2023).
confere_nivel <- function(chave, rotulo) {
  den <- baci %>%
    filter(ano %in% baci_anos) %>%
    left_join(chave, by = "cod_sh2") %>%
    group_by(cat, ano) %>%
    summarise(v = em_dolar(valor_total), .groups = "drop")
  num <- base %>%
    filter(ano %in% baci_anos) %>%
    left_join(chave, by = "cod_sh2") %>%
    group_by(cat, ano) %>%
    summarise(num = sum(valor), .groups = "drop")
  ruim <- inner_join(den, num, by = c("cat", "ano")) %>% filter(num > v)
  if (nrow(ruim) > 0) {
    stop(sprintf("%s: %s em %d tem numerador (%.0f) maior que o denominador mundial (%.0f)",
                 rotulo, ruim$cat[1], ruim$ano[1], ruim$num[1], ruim$v[1]))
  }
}
confere_nivel(cap_secao, "secao")
confere_nivel(cap_nome, "capitulo")

# SH4 tambem, porque o Ranking ranqueia nesse nivel e ele e o nivel NATIVO do
# BACI: aqui nao ha agregacao nenhuma, o numero sai como o CEPII publicou.
#
# So os SH4 que a Amazonia exporta (1146 dos 1241 do BACI), e so os pares
# (sh4, ano) que o BACI de fato cobre. O resto fica ausente, e ausente aqui
# quer dizer "sem denominador", que o app ja sabe mostrar como traco: sao 194
# pares, 1,1% dos que a Amazonia tem dentro da janela do BACI (193 porque o
# BACI nao cobre aquele par, mais o 8524/2024 que o bloco abaixo retira).
#
# A chave e o CODIGO, nao o rotulo, por dois motivos: e o que o
# product_ranking.json usa, e codigo e ASCII, entao a ordenacao dele nao
# depende do LC_COLLATE como a dos nomes depende.
sh4_do_app <- sort(unique(base$cod_sh4))
mundo_sh4_d <- baci %>%
  filter(ano %in% baci_anos, cod_sh4 %in% sh4_do_app) %>%
  group_by(cod_sh4, ano) %>%
  summarise(v = em_dolar(valor_total), .groups = "drop")
# ---- Denominador que morreu debaixo do numerador ----
# Uma revisao do SH tira um codigo da nomenclatura: o BACI encolhe para o
# residuo e a COMEX segue reportando o codigo. O 8524 ("Discos, fitas e outros
# suportes para gravacao de som") sai de US$ 15,4 bi de comercio mundial em
# 2015 para US$ 3,05 mi em 2024, enquanto a Amazonia reporta US$ 3,21 mi para
# Manaus. A fatia dava 105,2%, e a tela mostrava isso na PRIMEIRA linha do
# ranking de produtos em 2024, que e justamente o ano em que a medida pousa
# sozinha (a serie do BACI acaba ali).
#
# Passar de 100% aqui nao e como passar de 100% no % do PIB, onde e esperado
# (exportacao e valor bruto, PIB e valor adicionado). Aqui quer dizer que o
# numerador NAO esta contido no denominador, ou seja, que aquilo nao e um
# denominador. O par sai, e sair significa "sem denominador", que e o estado
# que o app ja sabe mostrar.
#
# A aferição que existia era a SOMA dos SH4 contra o total mundial, e ela nao
# olha codigo por codigo: passava com o 8524 dentro.
num_sh4 <- base %>%
  filter(ano %in% baci_anos) %>%
  group_by(cod_sh4, ano) %>%
  summarise(num = sum(valor), .groups = "drop")

excede <- mundo_sh4_d %>%
  inner_join(num_sh4, by = c("cod_sh4", "ano")) %>%
  filter(num > v) %>%
  arrange(desc(num / v))

if (nrow(excede) > 0) {
  message(sprintf(
    "%d par(es) (sh4, ano) com numerador maior que o denominador mundial, retirados do denominador:",
    nrow(excede)
  ))
  for (i in seq_len(nrow(excede))) {
    message(sprintf(
      "  %s %d: Amazonia US$ %s vs mundo US$ %s (%.1f%%)",
      excede$cod_sh4[i], excede$ano[i],
      format(excede$num[i], big.mark = ".", decimal.mark = ","),
      format(excede$v[i], big.mark = ".", decimal.mark = ","),
      100 * excede$num[i] / excede$v[i]
    ))
  }
  # Um punhado e residuo de revisao do SH. Muitos seria outra coisa, um erro
  # de unidade por exemplo, e ai nao da para seguir retirando em silencio.
  if (nrow(excede) > 20) {
    stop(nrow(excede), " pares com numerador maior que o denominador: isso nao e residuo de nomenclatura")
  }
  mundo_sh4_d <- mundo_sh4_d %>% anti_join(excede %>% select(cod_sh4, ano), by = c("cod_sh4", "ano"))
}

# E agora nenhum par pode passar, nem por um centavo.
sobrou <- mundo_sh4_d %>%
  inner_join(num_sh4, by = c("cod_sh4", "ano")) %>%
  filter(num > v)
if (nrow(sobrou) > 0) stop("ainda ha par (sh4, ano) com numerador maior que o denominador")

mundo_sh4_codigos <- sort(unique(mundo_sh4_d$cod_sh4))
mundo_sh4 <- list(
  codigos = mundo_sh4_codigos,
  celulas = mundo_sh4_d %>%
    transmute(cod_idx = match(cod_sh4, mundo_sh4_codigos) - 1L, ano = ano, v = v) %>%
    arrange(cod_idx, ano) %>%
    as.matrix() %>%
    unname()
)
if (nrow(mundo_sh4$celulas) == 0) stop("nenhuma celula de SH4 no denominador mundial")

# O SH4 nao soma o total mundial, e nao pode mesmo: ele cobre so os SH4 que a
# Amazonia exporta. Mas tem que ser MENOR, nunca maior.
for (a_ in baci_anos) {
  soma4 <- sum(mundo_sh4$celulas[mundo_sh4$celulas[, 2] == a_, 3])
  geral <- mundo_all[mundo_all[, 1] == a_, 2]
  if (soma4 > geral) stop("soma dos SH4 maior que o total mundial em ", a_)
}

# Aferição: o comercio mundial de mercadorias esta na casa das dezenas de
# trilhoes de dolares, e a Amazonia Legal fica entre 0,1% e 0,5% dele. Um
# denominador em mil US$ esquecido daria 1000x, e passaria despercebido numa
# tela de porcentagem pequena.
mundo_2015 <- mundo_all[mundo_all[, 1] == 2015, 2]
if (length(mundo_2015) == 1 && !(mundo_2015 > 1e13 && mundo_2015 < 3e13)) {
  stop("total mundial de 2015 fora da faixa esperada: ", mundo_2015)
}
fatia <- 100 * sum(base$valor[base$ano == 2015]) / mundo_2015
if (length(mundo_2015) == 1 && !(fatia > 0.05 && fatia < 1)) {
  stop("fatia mundial da Amazonia em 2015 fora da faixa esperada: ", fatia)
}

# A soma das secoes e a soma dos capitulos tem que dar o total, nos dois
# casos: se um capitulo ficar de fora do mapa, o total por categoria fica
# menor que o geral e a participacao daquela categoria sai inflada.
for (nome_nivel in c("sec", "sh2")) {
  cel <- if (nome_nivel == "sec") mundo_sec$celulas else mundo_sh2$celulas
  por_ano <- tapply(cel[, 3], cel[, 2], sum)
  geral <- setNames(mundo_all[, 2], mundo_all[, 1])
  dif <- max(abs(por_ano[names(geral)] - geral))
  if (dif > 1) stop("soma das categorias (", nome_nivel, ") difere do total mundial em ", dif)
}

denominadores <- list(
  municipios = denom_municipios,
  # Declarada no arquivo para o app nao ter que lembrar de cor, e para quem
  # abrir o JSON ver o que esta dividindo o que.
  unidades = list(
    populacao = "habitantes",
    pib = "R$ mil correntes",
    # Este texto viaja no JSON e pode aparecer na interface, entao ele diz o
    # que a serie 1 do SGS e de fato: PTAX de venda, cotacao de fechamento.
    # Ver data-raw/README_cambio_data.md.
    cambio = "R$ por US$, media anual da PTAX de venda (fechamento)",
    mundo = "US$ correntes (BACI/CEPII, convertido de mil US$ na exportacao)"
  ),
  anos_populacao = sort(unique(den_pop$ano)),
  anos_pib = sort(unique(den_pib$ano)),
  # Celulas: so os municipios do app, que sao os unicos que ele ranqueia.
  populacao = celulas(den_pop),
  pib = celulas(den_pib),
  # Agregados: a Amazonia Legal INTEIRA, inclusive quem nunca exportou.
  # [ano, valor] na regiao, [uf, ano, valor] por estado.
  agregados = list(populacao = agrega(den_pop), pib = agrega(den_pib)),
  # [ano, taxa], so dos anos que o PIB alcanca: o cambio vai ate 2026 e nao ha
  # o que fazer com a taxa de um ano sem PIB.
  cambio = cambio %>%
    filter(ano %in% den_pib$ano) %>%
    arrange(ano) %>%
    as.matrix() %>%
    unname(),
  # Denominador da fatia mundial. Diferente dos outros dois: eles dividem por
  # algo do LUGAR (municipio, UF, regiao) e este divide por algo do PRODUTO,
  # entao a chave e a categoria selecionada, nao o escopo geografico.
  # [ano, valor] em `all`, [cat_idx, ano, valor] nos dois niveis.
  mundo = list(
    anos = baci_anos,
    all = mundo_all,
    sec_nomes = mundo_sec$nomes,
    sec = mundo_sec$celulas,
    sh2_nomes = mundo_sh2$nomes,
    sh2 = mundo_sh2$celulas,
    # SH4 pelo CODIGO, que e a chave do product_ranking.json.
    sh4_codigos = mundo_sh4$codigos,
    sh4 = mundo_sh4$celulas
  )
)

write_json(denominadores, file.path(out_dir, "denominadores.json"), auto_unbox = TRUE)

cat(sprintf(" - denominadores: populacao %d-%d (sem %s), pib %d-%d (cambio %.2f a %.2f), %d municipios nas celulas, %d na Amazonia Legal\n",
            min(denominadores$anos_populacao), max(denominadores$anos_populacao),
            paste(setdiff(seq(min(denominadores$anos_populacao), max(denominadores$anos_populacao)),
                          denominadores$anos_populacao), collapse = ", "),
            min(denominadores$anos_pib), max(denominadores$anos_pib),
            min(denominadores$cambio[, 2]), max(denominadores$cambio[, 2]),
            length(denom_municipios), length(unique(den_pop$cod))))

dictionary <- list(
  year_inicio = year_inicio,
  year_final = year_final,
  # Last year with 12 months of data. The app opens here rather than on
  # year_final, so the default view is never a partial year.
  year_final_completo = year_final_completo,
  # ano -> meses publicados, for the years that are incomplete.
  anos_parciais = anos_parciais
)

write_json(dictionary, file.path(out_dir, "dictionary.json"),
           auto_unbox = TRUE, pretty = TRUE)

# ---- Map view export (GeoJSON + map_data.json) ----
#
# Derived directly from `base` and global/*.rds geometry.
# Attributes represent each municipality's top exported product (overall and among
# forest-compatible products), its FOB value, net weight in kg, and its relative
# percentage against Legal Amazon's total exports of that product.
map_out_dir <- file.path(out_dir, "map")
dir.create(map_out_dir, recursive = TRUE, showWarnings = FALSE)

munic_geo <- readr::read_rds("global/munic_shapefile.rds") %>%
  filter(legal_amazon == 1) %>%
  st_make_valid() %>%
  transmute(cod_ibge = as.character(municipality_code), geometry = geom) %>%
  st_transform(crs = 4326)

sf::write_sf(munic_geo, file.path(map_out_dir, "municipalities.geojson"),
             driver = "GeoJSON", delete_dsn = TRUE)

states_boundary <- readr::read_rds("global/states_boundary.rds") %>%
  st_transform(crs = 4326)
sf::write_sf(states_boundary, file.path(map_out_dir, "states_boundary.geojson"),
             driver = "GeoJSON", delete_dsn = TRUE)

legal_amazon_boundary <- readr::read_rds("global/legal_amazon_boundary.rds") %>%
  st_transform(crs = 4326)
sf::write_sf(legal_amazon_boundary, file.path(map_out_dir, "legal_amazon_boundary.geojson"),
             driver = "GeoJSON", delete_dsn = TRUE)

municipios_idx <- munic_geo$cod_ibge

# Nome do municipio no tooltip do mapa. O do pacote vem sem acento e em
# minusculas, e saia "NOVA CANAA DO NORTE" onde o resto do app escreve
# "Nova Canaã do Norte - MT". Usa o nome da propria base do COMEX, para o mapa
# dizer o mesmo que as outras telas, e o da base do MapBiomas para os
# municipios que nunca exportaram (o mapa desenha os 772). Os dois divergem em
# 7 municipios renomeados pelo IBGE, em que o MDIC mantem a grafia antiga
# ("Poxoréo", hoje "Poxoréu"); vale a do COMEX.
muni_dz <- datazoom.amazonia::municipalities %>%
  filter(legal_amazon == 1) %>%
  transmute(cod_ibge = as.character(code_muni), uf = abbrev_state)
nome_comex <- base %>%
  distinct(cod_ibge = as.character(cod_municipio), municipio) %>%
  transmute(cod_ibge, nome_comex = sub(" - [A-Z]{2}$", "", municipio))
nome_mapbiomas <- readRDS("data/mapbiomas_cobertura_base.rds") %>%
  distinct(cod_ibge = as.character(cod_municipio), nome_mapbiomas = municipio)
stopifnot(!anyDuplicated(nome_comex$cod_ibge), !anyDuplicated(nome_mapbiomas$cod_ibge))

municipio_meta <- data.frame(cod_ibge = municipios_idx) %>%
  left_join(muni_dz, by = "cod_ibge") %>%
  left_join(nome_comex, by = "cod_ibge") %>%
  left_join(nome_mapbiomas, by = "cod_ibge") %>%
  transmute(cod_ibge, nome = coalesce(nome_comex, nome_mapbiomas), uf)
if (anyNA(municipio_meta$nome) || anyNA(municipio_meta$uf)) {
  stop("municipio do mapa sem nome ou UF: ",
       paste(municipio_meta$cod_ibge[is.na(municipio_meta$nome) | is.na(municipio_meta$uf)], collapse = ", "))
}

sh4_floresta <- c("0301", "0302", "0303", "0304", "0305", "0306",
                  "0801", "0811", "0904", "1207", "1301", "1511",
                  "1515", "1801", "2008", "2009")

tot_prod_ano <- base %>%
  group_by(ano, cod_sh4) %>%
  summarise(tot_fob_amazonia = sum(valor_fob), .groups = "drop")

mun_prod_ano <- base %>%
  group_by(ano, cod_ibge = as.character(cod_municipio), cod_sh4, sh4_pt, sh2_pt, sh4_en, sh2_en) %>%
  summarise(
    valor_fob_mun = sum(valor_fob),
    kg_mun = sum(kg_liquido),
    .groups = "drop"
  ) %>%
  left_join(tot_prod_ano, by = c("ano", "cod_sh4")) %>%
  mutate(pct = (valor_fob_mun / tot_fob_amazonia) * 100)

top_all <- mun_prod_ano %>%
  group_by(ano, cod_ibge) %>%
  slice_max(order_by = valor_fob_mun, n = 1, with_ties = FALSE) %>%
  ungroup() %>%
  mutate(floresta = FALSE)

top_flor <- mun_prod_ano %>%
  filter(cod_sh4 %in% sh4_floresta) %>%
  group_by(ano, cod_ibge) %>%
  slice_max(order_by = valor_fob_mun, n = 1, with_ties = FALSE) %>%
  ungroup() %>%
  mutate(floresta = TRUE)

corta_rotulo <- function(x, n) ifelse(nchar(x) > n, paste0(substr(x, 1, n - 1), "\u2026"), x)

# Rotulo de produto do tooltip: o nome cortado em 60 caracteres, a nao ser
# quando o corte deixa dois produtos com o mesmo rotulo. Acontecia com 63 SH4
# em 30 rotulos ("Álcool etílico não desnaturado, com um teor alcoólico em…"
# era o 2207 e o 2208), e como o indice era o proprio rotulo, os dois viravam
# um produto so no map_data.json. Agora o indice e o codigo, e quem colide
# leva o nome inteiro.
rotulo_unico <- function(nome) {
  lab <- corta_rotulo(nome, 60)
  colide <- lab %in% lab[duplicated(lab)]
  lab[colide] <- nome[colide]
  if (anyDuplicated(lab)) stop("dois produtos do mapa com o mesmo nome inteiro: ",
                               paste(head(lab[duplicated(lab)], 3), collapse = " | "))
  lab
}

top_comb <- bind_rows(top_all, top_flor) %>%
  mutate(
    # A elipse vai como "\u2026" e nao como o caractere: um literal nao-ASCII
    # no fonte e lido na codificacao da sessao, e numa sessao C o R nao sabe
    # que aqueles bytes sao UTF-8 e o jsonlite grava "<e2><80><a6>" como
    # texto. Aconteceu: 182 rotulos do mapa, na prova de locale do F.
    nome_sh2 = corta_rotulo(sh2_pt, 50),
    nome_sh2_en = corta_rotulo(sh2_en, 50)
  )

# As 8 categorias da legenda saem da FREQUENCIA com que a categoria e o produto
# principal de um municipio, nao do valor exportado.
#
# Por valor parece mais coerente, ja que o produto principal e escolhido por FOB,
# e foi assim por um tempo. Mas o mapa colore MUNICIPIOS, entao as 8 cores
# precisam cobrir o maior numero de municipios possivel, e valor otimiza outra
# coisa: minerio de ferro domina em dolares (US$ 199 bi) sendo principal em so 74
# municipio-anos, enquanto madeira serrada sao 1023 municipio-anos e US$ 3,1 bi.
# Por valor, o modo "compativel com a floresta" ia de 11% para 84% dos
# municipio-anos em cinza, que e o que sobra para quem fica fora das 8.
#
#   por valor       cobre 30% das celulas, 86% do valor
#   por frequencia  cobre 57% das celulas, 36% do valor
#
# Se um dia o mapa passar a codificar valor no visual (circulo por municipio,
# tamanho pelo FOB), a conta muda e vale reavaliar.
categoria_counts <- top_comb %>%
  filter(!is.na(nome_sh2)) %>%
  count(nome_sh2, sort = TRUE)
categorias_idx <- head(categoria_counts$nome_sh2, 8)

produtos_mapa <- top_comb %>%
  distinct(cod_sh4, sh4_pt, sh4_en) %>%
  mutate(lab = rotulo_unico(sh4_pt), lab_en = rotulo_unico(sh4_en))
if (anyDuplicated(produtos_mapa$cod_sh4)) stop("SH4 do mapa com mais de um nome")
produtos_mapa <- produtos_mapa[match(ordena_texto(produtos_mapa$lab), produtos_mapa$lab), ]

cells <- top_comb %>%
  transmute(
    municipio_idx = match(cod_ibge, municipios_idx) - 1L,
    ano = as.integer(ano),
    floresta = as.integer(floresta),
    categoria_idx = ifelse(nome_sh2 %in% categorias_idx, match(nome_sh2, categorias_idx) - 1L, -1L),
    produto_idx = match(cod_sh4, produtos_mapa$cod_sh4) - 1L,
    valor = round(pct, 4),
    fob = round(valor_fob_mun),
    kg = round(kg_mun)
  )

# Nomes em ingles, na mesma ordem dos indices (que seguem os nomes em
# portugues). Antes o mapa em ingles mostrava a legenda e os produtos em
# portugues. Os produtos ja saem pareados pelo codigo (produtos_mapa); as
# categorias saem do nome, e cada uma tem que ter UMA traducao.
traduz <- function(pt, de, para) {
  pares <- distinct(top_comb, pt = .data[[de]], en = .data[[para]]) %>% filter(!is.na(pt))
  if (anyDuplicated(pares$pt)) {
    stop("nome do mapa com mais de uma traducao: ", paste(head(pares$pt[duplicated(pares$pt)], 5), collapse = " | "))
  }
  en <- pares$en[match(pt, pares$pt)]
  if (anyNA(en)) stop("nome do mapa sem traducao: ", paste(head(pt[is.na(en)], 5), collapse = " | "))
  en
}

map_data <- list(
  municipios = municipio_meta,
  categorias = categorias_idx,
  categorias_en = traduz(categorias_idx, "nome_sh2", "nome_sh2_en"),
  produtos = produtos_mapa$lab,
  produtos_en = produtos_mapa$lab_en,
  cells = cells %>% as.matrix() %>% unname()
)

write_json(map_data, file.path(map_out_dir, "map_data.json"), auto_unbox = TRUE)

cat("Exported:\n",
    " -", file.path(out_dir, "municipality_totals.json"), "\n",
    " -", file.path(out_dir, "region_totals.json"), "\n",
    " -", file.path(out_dir, "composition_sec.json"), "\n",
    " -", file.path(out_dir, "composition_sh2.json"), "\n",
    " -", file.path(out_dir, "municipality_composition_sec.json"), "\n",
    " -", file.path(out_dir, "municipality_composition_sh2.json"), "\n",
    " -", file.path(out_dir, "products_sec.json"), "\n",
    " -", file.path(out_dir, "products_sh2.json"), "\n",
    " -", file.path(out_dir, "product_ranking.json"), "\n",
    " -", file.path(out_dir, "composition_pais.json"), "\n",
    " -", file.path(out_dir, "municipality_composition_pais.json"), "\n",
    " -", file.path(out_dir, "paises.json"), "\n",
    " -", file.path(out_dir, "municipality_sh2_pais.json"), "\n",
    " -", file.path(out_dir, "denominadores.json"), "\n",
    " -", file.path(out_dir, "dictionary.json"), "\n",
    " -", file.path(map_out_dir, "municipalities.geojson"), "\n",
    " -", file.path(map_out_dir, "states_boundary.geojson"), "\n",
    " -", file.path(map_out_dir, "legal_amazon_boundary.geojson"), "\n",
    " -", file.path(map_out_dir, "map_data.json"), "\n")
cat(sprintf("\nAnos: %d-%d (ultimo completo: %d)\n", year_inicio, year_final, year_final_completo))
if (length(anos_parciais)) {
  for (a in names(anos_parciais)) cat(sprintf(" - %s e parcial: %d meses\n", a, anos_parciais[[a]]))
}
