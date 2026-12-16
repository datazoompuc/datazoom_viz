############################################################
# Export static GeoJSON + JSON for the JS PoC of app_map_dz_munic_cempre
#
# Reuses the same join logic as scripts/map_dz_munic_cempre/server.R
# (geometry + datazoom.amazonia::municipalities + CEMPRE attributes),
# but writes static files instead of feeding a Shiny session. Output
# goes to web/map_dz_munic_cempre/data/, consumed by app.js.
#
# Besides the CEMPRE base, reads data/population.rds and data/pibmunic.rds
# (denominators) and data/inpc.rds (price index for real wages). Each has
# its own script in data-raw/.
#
# Run from repo root: Rscript web/_export/export_cempre_mapa.R
############################################################

library(dplyr)
library(sf)
library(jsonlite)

out_dir <- "web/map_dz_munic_cempre/data"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

# ---- Geometry: Legal Amazon municipalities ----
#
# NOTE: not simplified for this PoC (rmapshaper needs the geojsonio
# package, not installed locally, and full resolution is already only
# ~1MB for 772 polygons). If this becomes the real template, revisit
# topology-aware simplification (rmapshaper::ms_simplify, after
# installing geojsonio) so shared municipal borders don't crack apart
# the way sf::st_simplify would produce independently per polygon.

munic_geo <- readr::read_rds("global/munic_shapefile.rds") %>%
  filter(legal_amazon == 1) %>%
  st_make_valid() %>%
  transmute(cod_ibge = as.character(municipality_code), geometry = geom) %>%
  st_transform(crs = 4326)

write_sf(munic_geo, file.path(out_dir, "municipalities.geojson"),
         driver = "GeoJSON", delete_dsn = TRUE)

# ---- Boundary overlays (state lines, Legal Amazon outline) ----

states_boundary <- readr::read_rds("global/states_boundary.rds") %>%
  st_transform(crs = 4326)
write_sf(states_boundary, file.path(out_dir, "states_boundary.geojson"),
         driver = "GeoJSON", delete_dsn = TRUE)

legal_amazon_boundary <- readr::read_rds("global/legal_amazon_boundary.rds") %>%
  st_transform(crs = 4326)
write_sf(legal_amazon_boundary, file.path(out_dir, "legal_amazon_boundary.geojson"),
         driver = "GeoJSON", delete_dsn = TRUE)

# ---- Attributes: municipality metadata + CEMPRE variables, all years ----

munic_meta <- datazoom.amazonia::municipalities %>%
  transmute(
    cod_ibge = as.character(code_muni),
    nm_municip = municipality_mapbiomas,
    estado = abbrev_state
  )

# O CEMPRE do IBGE publica "Salarios e outras remuneracoes" em MIL REAIS, mas o
# dicionario (data/dz_munic_dic.csv) rotula a variavel como "R$", e o app mostra
# o numero cru seguido desse rotulo. Resultado: o mapa subestimava a massa
# salarial em mil vezes, no tooltip e na legenda.
#
# Nem o pacote nem o dicionario declaram a unidade, entao a evidencia e
# aritmetica. Dividindo pelo numero de assalariados:
#
#   Manaus 2020      471.815 assalariados, 19.404.748 -> R$ 41 por pessoa por ANO
#                                                     ou R$ 3.427 por MES em R$ mil
#   Porto Velho 2020 127.711 assalariados,  5.636.631 -> R$ 44/ano ou R$ 3.678/mes
#   mediana dos municipios: 1,7 a 2,1 salarios minimos, estavel de 2006 a 2020
#
# Converter aqui, e nao trocar o rotulo, mantem UMA unidade (R$) em tudo que o
# app toca, inclusive no `pib` convertido logo abaixo. Sem isso, per capita e
# % do PIB sairiam mil vezes errados.
#
# O mesmo dicionario alimenta apps Shiny antigos, que seguem com o rotulo errado.
df_attrs <- readRDS("data/cempre_municipality_dza.rds") %>%
  mutate(
    cod_ibge = as.character(cod_ibge),
    ano = as.integer(ano),
    cempre_salarios_remuneracoes = cempre_salarios_remuneracoes * 1000
  )

# A base de dez/2026 em diante (data-raw/cempre_municipality.R) traz a tabela do
# SIDRA de cada ano. A anterior nao trazia, e parava em 2020.
if (!"tabela_sidra" %in% names(df_attrs)) {
  stop("data/cempre_municipality_dza.rds esta no formato antigo (sem tabela_sidra). ",
       "Rode data-raw/cempre_municipality.R antes do export.")
}

# Os anos saem da propria base, como o RUNBOOK promete ("o intervalo sai do
# proprio dado"). Ate dez/2026 havia 2006 e 2020 fixos aqui, e por isso o mapa
# nunca passou de 2020 mesmo com dado novo.
year_inicio <- min(df_attrs$ano)
year_final  <- max(df_attrs$ano)
all_years   <- year_inicio:year_final

# Quebra de serie: o IBGE encerrou a tabela 6449 em 2021 e publica 2022 em
# diante na 9418, com outra metodologia (Nota tecnica 01/2024). As duas nao sao
# comparaveis, e o app precisa saber onde avisar. quebra_serie = primeiro ano
# cuja tabela e diferente da do primeiro ano; NULL se a base tiver uma serie so.
tabela_por_ano <- df_attrs %>% distinct(ano, tabela_sidra) %>% arrange(ano)
if (anyDuplicated(tabela_por_ano$ano)) {
  stop("Um mesmo ano aparece com duas tabelas do SIDRA na base do CEMPRE.")
}
anos_outra_tabela <- tabela_por_ano$ano[tabela_por_ano$tabela_sidra != tabela_por_ano$tabela_sidra[1]]
quebra_serie <- if (length(anos_outra_tabela) > 0) min(anos_outra_tabela) else NULL
message("  CEMPRE: ", year_inicio, "-", year_final,
        if (is.null(quebra_serie)) ", uma serie so" else paste0(", nova serie a partir de ", quebra_serie))

complete_grid <- tidyr::expand_grid(cod_ibge = munic_geo$cod_ibge, ano = all_years)

# Denominadores para as medidas derivadas (per capita, % do PIB).
#
# Vao os DENOMINADORES, nao as medidas prontas: per capita e % do PIB sao
# divisoes, e o app calcula em tempo de render. Guardar as derivadas seria
# 4 variaveis x 2 normalizacoes = 8 colunas a mais por linha, todas
# recalculaveis. Mesma razao pela qual o COMEX nao guarda valor unitario.
#
# O PIB do IBGE vem em R$ mil correntes; aqui vira R$ para o app nao precisar
# saber disso. Os salarios do CEMPRE ja estao em R$.
#
# Mojui dos Campos (PA) fica sem denominador de 2006 a 2011 (populacao) e ate
# 2012 (PIB): o municipio foi criado em 2012, desmembrado de Santarem, entao
# nao existia. Sao 6 e 7 linhas, e ficar NA ali e o certo.
pop_munic <- readRDS("data/population.rds") %>%
  filter(nivel == "municipio", !is.na(populacao)) %>%
  transmute(cod_ibge = as.character(cod_ibge), ano = as.integer(ano), populacao)

# 2023 nao existe na populacao do IBGE: nao houve estimativa entre o Censo 2022
# e a estimativa de 2024 (ver data-raw/README_population_data.md). Sem ela, o
# "por 100 mil habitantes" de 2023 sairia todo em branco. Um ano do app sem
# populacao nenhuma, mas com o anterior e o seguinte, e preenchido pela media
# geometrica dos dois, municipio a municipio: e o valor de um crescimento
# constante entre eles. So isso; um buraco de dois anos ou na ponta fica NA.
anos_pop <- unique(pop_munic$ano)
anos_interpolar <- all_years[!all_years %in% anos_pop &
                               (all_years - 1) %in% anos_pop &
                               (all_years + 1) %in% anos_pop]
if (length(anos_interpolar) > 0) {
  interpolada <- bind_rows(lapply(anos_interpolar, function(a) {
    inner_join(
      filter(pop_munic, ano == a - 1) %>% select(cod_ibge, antes = populacao),
      filter(pop_munic, ano == a + 1) %>% select(cod_ibge, depois = populacao),
      by = "cod_ibge"
    ) %>%
      transmute(cod_ibge, ano = as.integer(a), populacao = sqrt(antes * depois))
  }))
  pop_munic <- bind_rows(pop_munic, interpolada)
  message("  populacao interpolada (media geometrica dos vizinhos) em: ",
          paste(anos_interpolar, collapse = ", "))
}

pib_munic <- readRDS("data/pibmunic.rds") %>%
  filter(nivel == "municipio", !is.na(pib)) %>%
  transmute(cod_ibge = as.character(cod_ibge), ano = as.integer(ano), pib = pib * 1000)

# Indice de precos para os salarios reais (Issue #271).
#
# Vai um FATOR por ano, nao os salarios ja deflacionados, pelo mesmo motivo dos
# denominadores: o app alterna entre nominal e real em tempo de render, e o
# fator e o unico pedaco que o navegador nao tem como calcular. Valor real =
# nominal x fator. E um numero por ano, entao vao no dictionary.json, junto com
# o indice e o ano-base que o rotulo do app precisa mostrar.
#
# O salario do CEMPRE e o total pago ao longo do ano, entao o nivel de precos
# de cada ano e a MEDIA dos 12 meses do INPC, e nao o de dezembro. Fator do
# ano t = media do ano-base / media de t. So entram anos com os 12 meses.
#
# Ano-base NULL = o ultimo ano completo do INPC, para os valores sairem em R$
# de hoje e nao de 2020. Ele avanca sozinho quando o INPC fecha um ano e o
# export roda de novo, e o rotulo do app ("R$ de 2025") sai daqui: nao ha nada
# fixo para editar. Para travar um ano, ponha o numero.
#
# Por que INPC e nao IPCA: ver data-raw/README_inpc_data.md.
ano_base_precos <- NULL

inpc_anual <- readRDS("data/inpc.rds") %>%
  group_by(ano) %>%
  summarise(meses = n(), inpc_medio = mean(inpc), .groups = "drop") %>%
  filter(meses == 12)

if (is.null(ano_base_precos)) ano_base_precos <- max(inpc_anual$ano)
if (!ano_base_precos %in% inpc_anual$ano) {
  stop("O INPC nao tem os 12 meses de ", ano_base_precos, ", o ano-base pedido.")
}
anos_sem_inpc <- setdiff(all_years, inpc_anual$ano)
if (length(anos_sem_inpc) > 0) {
  stop("Falta o INPC (12 meses) de ", paste(anos_sem_inpc, collapse = ", "),
       ". Rode data-raw/inpc.R antes do export.")
}

inpc_base <- inpc_anual$inpc_medio[inpc_anual$ano == ano_base_precos]
fatores <- inpc_anual %>%
  filter(ano %in% all_years) %>%
  mutate(fator = round(inpc_base / inpc_medio, 6)) %>%
  arrange(ano)
message(sprintf("  INPC: valores reais em R$ de %d; fator de %d = %.3f, de %d = %.3f",
                ano_base_precos, min(fatores$ano), fatores$fator[1],
                max(fatores$ano), fatores$fator[nrow(fatores)]))

attrs <- complete_grid %>%
  left_join(df_attrs, by = c("cod_ibge", "ano")) %>%
  left_join(munic_meta, by = "cod_ibge") %>%
  left_join(pop_munic, by = c("cod_ibge", "ano")) %>%
  left_join(pib_munic, by = c("cod_ibge", "ano")) %>%
  select(cod_ibge, ano, nm_municip, estado,
         cempre_n_empresas_organizacoes, cempre_n_ocupados,
         cempre_n_ocupados_assalariados, cempre_salarios_remuneracoes,
         populacao, pib)

# Os joins nao podem ter multiplicado linhas nem perdido o que ja existia.
stopifnot(nrow(attrs) == nrow(complete_grid))

# Cobertura dos denominadores, por ano. Um ano INTEIRO sem denominador e
# esperado e so avisado: o PIB municipal sai uns dois anos depois do CEMPRE (o
# de 2024 foi adiado pelo IBGE para 2027), e o app mostra "sem dado" com um
# aviso nesse ano. Fora desses anos, so Mojui dos Campos pode faltar.
cobertura <- attrs %>%
  group_by(ano) %>%
  summarise(sem_pop = sum(is.na(populacao)), sem_pib = sum(is.na(pib)),
            linhas = n(), .groups = "drop")
anos_sem_pop <- cobertura$ano[cobertura$sem_pop == cobertura$linhas]
anos_sem_pib <- cobertura$ano[cobertura$sem_pib == cobertura$linhas]
if (length(anos_sem_pop) > 0) message("  ano(s) sem populacao: ", paste(anos_sem_pop, collapse = ", "))
if (length(anos_sem_pib) > 0) message("  ano(s) sem PIB municipal: ", paste(anos_sem_pib, collapse = ", "))

buracos_pop <- sum(cobertura$sem_pop[!cobertura$ano %in% anos_sem_pop])
buracos_pib <- sum(cobertura$sem_pib[!cobertura$ano %in% anos_sem_pib])
if (buracos_pop > 20 || buracos_pib > 20) {
  stop(sprintf(
    "Denominador faltando em linhas demais (%d sem populacao, %d sem PIB, fora dos anos inteiros sem dado). Esperado: so Mojui dos Campos, ate 13 linhas.",
    buracos_pop, buracos_pib))
}
message(sprintf("  denominadores: %d linhas sem populacao, %d sem PIB (de %d), fora dos anos inteiros sem dado",
                buracos_pop, buracos_pib, nrow(attrs)))

write_json(attrs, file.path(out_dir, "attributes.json"),
           dataframe = "rows", na = "null", auto_unbox = TRUE)

# ---- Dicionario das 4 variaveis (pt/en): rotulo, unidade e nota ----
#
# Proprio deste app desde dez/2026 (Issue #271: "esses dados sao de formais ou
# sao gerais? Nao esta claro"). Antes vinha de data/dz_munic_dic.csv, que e
# compartilhado com os apps Shiny e (1) nao dizia que o CEMPRE cobre so o setor
# formal e (2) dava "Estabelecimentos" como unidade de uma contagem de empresas.
# O CSV e o data-raw/dz_munic.R nao mudaram, para nao mexer nos apps Shiny; se
# um dia forem corrigidos, este bloco pode voltar a le-los.
#
# `label` e `unidade` montam a legenda, o tooltip e o titulo da imagem salva;
# `nota` aparece embaixo do seletor de variavel. As notas seguem as definicoes
# do IBGE: organizacoes ativas com CNPJ (inclusive orgaos publicos e entidades
# sem fins lucrativos), sem MEI; pessoal ocupado em 31/12 = assalariados mais
# socios e proprietarios. A ordem das linhas e a ordem do menu.
# Os acentos vao escritos como \uXXXX ("\u00e7" e o "c" cedilha): o arquivo
# continua so em ASCII, como sempre foi, e o R le o texto certo em qualquer
# codificacao. Um acento literal, lido por um R para Windows anterior ao 4.2,
# chegaria ao JSON como lixo.
dic_pt <- tibble::tribble(
  ~var, ~label, ~unidade, ~nota,
  "cempre_n_empresas_organizacoes",
  "Empresas e outras organiza\u00e7\u00f5es formais",
  "Empresas e organiza\u00e7\u00f5es",
  "Empresas, \u00f3rg\u00e3os p\u00fablicos e entidades sem fins lucrativos com CNPJ ativo no munic\u00edpio. N\u00e3o inclui MEI.",
  "cempre_n_ocupados",
  "Pessoal ocupado em empresas e organiza\u00e7\u00f5es formais",
  "Pessoas",
  "Assalariados mais s\u00f3cios e propriet\u00e1rios, em 31 de dezembro. S\u00f3 emprego formal: n\u00e3o inclui trabalho informal nem MEI.",
  "cempre_n_ocupados_assalariados",
  "Assalariados em empresas e organiza\u00e7\u00f5es formais",
  "Pessoas",
  "Pessoas com v\u00ednculo empregat\u00edcio (inclusive servidores p\u00fablicos), em 31 de dezembro. N\u00e3o inclui s\u00f3cios e propriet\u00e1rios.",
  "cempre_salarios_remuneracoes",
  "Massa salarial paga por empresas e organiza\u00e7\u00f5es formais",
  "R$",
  "Soma dos sal\u00e1rios e outras remunera\u00e7\u00f5es pagos ao longo do ano por empresas, \u00f3rg\u00e3os p\u00fablicos e entidades com CNPJ no munic\u00edpio."
)

dic_en <- tibble::tribble(
  ~var, ~label, ~unidade, ~nota,
  "cempre_n_empresas_organizacoes",
  "Formal companies and other organizations",
  "Companies and organizations",
  "Companies, public bodies and non-profits with an active CNPJ (tax ID) in the municipality. Excludes individual micro-entrepreneurs (MEI).",
  "cempre_n_ocupados",
  "People employed by formal companies and organizations",
  "People",
  "Employees plus partners and owners, on December 31. Formal jobs only: excludes informal work and MEI.",
  "cempre_n_ocupados_assalariados",
  "Employees of formal companies and organizations",
  "People",
  "People with an employment contract (including civil servants), on December 31. Excludes partners and owners.",
  "cempre_salarios_remuneracoes",
  "Wage bill paid by formal companies and organizations",
  "R$",
  "Sum of wages and other remuneration paid over the year by companies, public bodies and non-profits with a CNPJ in the municipality."
)

# As duas linguas e os dados tem de falar das mesmas variaveis.
stopifnot(identical(dic_pt$var, dic_en$var),
          setequal(dic_pt$var, grep("^cempre_", names(attrs), value = TRUE)))

dictionary <- list(
  pt = dic_pt,
  en = dic_en,
  year_inicio = year_inicio,
  year_final = year_final,
  # Fator por ano para levar os salarios a R$ do ano-base (ver o bloco do INPC
  # acima). Lista nomeada para sair como objeto {"2006": 2.1, ...}, que o app
  # le pelo ano.
  precos = list(
    indice   = "INPC",
    ano_base = ano_base_precos,
    fator    = as.list(setNames(fatores$fator, fatores$ano))
  )
)

# Primeiro ano da serie nova do IBGE, onde o app marca a quebra. So entra se
# existir: um NULL viraria {} no JSON, e o app o leria como uma quebra.
if (!is.null(quebra_serie)) dictionary$quebra_serie <- quebra_serie

# digits = NA: o padrao do jsonlite (4 casas) cortaria o fator.
write_json(dictionary, file.path(out_dir, "dictionary.json"),
           dataframe = "rows", auto_unbox = TRUE, pretty = TRUE, digits = NA)

cat("Exported:\n",
    " -", file.path(out_dir, "municipalities.geojson"), "\n",
    " -", file.path(out_dir, "states_boundary.geojson"), "\n",
    " -", file.path(out_dir, "legal_amazon_boundary.geojson"), "\n",
    " -", file.path(out_dir, "attributes.json"), "\n",
    " -", file.path(out_dir, "dictionary.json"), "\n")
