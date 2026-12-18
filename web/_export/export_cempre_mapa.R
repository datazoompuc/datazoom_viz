############################################################
# Exporta GeoJSON e JSON estáticos para web/map_dz_munic_cempre/.
# Fonte de atributos: data/cempre_municipality_dza.rds (base central).
# Geografia e nomes: global/*.rds e datazoom.amazonia::municipalities.
# O período vem dos anos existentes na base central. O app atual percorre
# anos inteiros; o script falha se encontrar lacunas na série.
# Execute da raiz: Rscript web/_export/export_cempre_mapa.R
############################################################

pacotes <- c("dplyr", "tidyr", "sf", "jsonlite", "data.table", "datazoom.amazonia")
faltando_pacotes <- pacotes[!vapply(pacotes, requireNamespace, logical(1), quietly = TRUE)]
if (length(faltando_pacotes)) {
  stop("Instale as dependências: ", paste(faltando_pacotes, collapse = ", "),
       call. = FALSE)
}
if (!dir.exists("data") || !dir.exists("global")) {
  stop("Execute o exportador da raiz de datazoom_viz. Diretório atual: ", getwd(),
       call. = FALSE)
}

exportar_cempre <- function() {
  out_dir <- "web/map_dz_munic_cempre/data"
  arquivos_entrada <- c(
    "data/cempre_municipality_dza.rds", "data/population.rds", "data/pibmunic.rds",
    "data/dz_munic_dic.csv", "data/dz_munic_dic_en.csv",
    "global/munic_shapefile.rds", "global/states_boundary.rds",
    "global/legal_amazon_boundary.rds"
  )
  faltando <- arquivos_entrada[!file.exists(arquivos_entrada)]
  if (length(faltando)) {
    stop("Entradas obrigatórias ausentes:\n- ", paste(faltando, collapse = "\n- "),
         call. = FALSE)
  }

  assert <- function(condicao, mensagem) {
    if (!isTRUE(condicao)) stop(mensagem, call. = FALSE)
  }
  assert_chave_unica <- function(d, chave, rotulo) {
    if (anyDuplicated(as.data.frame(d)[chave])) {
      stop(rotulo, ": chave duplicada em ", paste(chave, collapse = " × "), ".",
           call. = FALSE)
    }
  }

  geometria_bruta <- readRDS("global/munic_shapefile.rds")
  assert(all(c("municipality_code", "legal_amazon", "geom") %in% names(geometria_bruta)),
         "global/munic_shapefile.rds mudou de esquema.")
  munic_geo <- geometria_bruta |>
    dplyr::filter(legal_amazon == 1) |>
    sf::st_make_valid() |>
    dplyr::mutate(cod_ibge = as.character(municipality_code)) |>
    dplyr::select(cod_ibge, geom) |>
    sf::st_transform(crs = 4326)
  assert(nrow(munic_geo) == 772L,
         paste0("Esperadas 772 geometrias da Amazônia Legal; encontradas ", nrow(munic_geo),
                ". Revise a geografia antes de exportar."))
  assert(!anyNA(munic_geo$cod_ibge) && !anyDuplicated(munic_geo$cod_ibge),
         "Códigos IBGE ausentes ou duplicados na geometria municipal.")
  assert(all(sf::st_is_valid(munic_geo)), "Há geometrias municipais inválidas após st_make_valid().")

  # Nomes e recorte geográfico do pacote devem representar as mesmas 772 unidades.
  metadados_geo <- datazoom.amazonia::municipalities
  campos_geo <- c("code_muni", "municipality_mapbiomas", "abbrev_state", "legal_amazon")
  assert(all(campos_geo %in% names(metadados_geo)),
         "datazoom.amazonia::municipalities mudou de esquema.")
  munic_meta <- metadados_geo |>
    dplyr::filter(legal_amazon == 1) |>
    dplyr::transmute(cod_ibge = as.character(code_muni),
                     nm_municip = as.character(municipality_mapbiomas),
                     estado = as.character(abbrev_state))
  assert_chave_unica(munic_meta, "cod_ibge", "Metadados municipais")
  assert(setequal(munic_geo$cod_ibge, munic_meta$cod_ibge),
         "Os códigos da geometria não coincidem com os metadados de Amazônia Legal.")
  assert(!anyNA(munic_meta$nm_municip) && all(nzchar(munic_meta$nm_municip)) &&
           !anyNA(munic_meta$estado) && all(nzchar(munic_meta$estado)),
         "Há municípios sem nome ou sigla de estado nos metadados.")

  # Salários e PIB são publicados em mil R$; converter para R$ como no rótulo
  # do app. Preservar NA e zeros.
  cempre <- readRDS("data/cempre_municipality_dza.rds")
  vars_cempre <- c("cempre_n_empresas_organizacoes", "cempre_n_ocupados",
                   "cempre_n_ocupados_assalariados", "cempre_salarios_remuneracoes")
  chave <- c("cod_ibge", "ano")
  assert(all(c(chave, vars_cempre) %in% names(cempre)),
         "A base central do CEMPRE mudou de esquema.")
  cempre <- cempre |>
    dplyr::transmute(
      cod_ibge = as.character(cod_ibge), ano = as.integer(ano),
      cempre_n_empresas_organizacoes = as.numeric(cempre_n_empresas_organizacoes),
      cempre_n_ocupados = as.numeric(cempre_n_ocupados),
      cempre_n_ocupados_assalariados = as.numeric(cempre_n_ocupados_assalariados),
      cempre_salarios_remuneracoes = as.numeric(cempre_salarios_remuneracoes) * 1000
    )
  assert_chave_unica(cempre, chave, "Base CEMPRE")
  anos <- sort(unique(cempre$ano))
  assert(length(anos) > 0L && all(is.finite(anos)), "A base CEMPRE não tem anos válidos.")
  if (length(anos) > 1L && any(diff(anos) != 1L)) {
    stop("A série CEMPRE tem lacunas (", paste(anos, collapse = ", "),
         "). O slider atual percorre anos inteiros; revise a série antes de exportar.",
         call. = FALSE)
  }
  if (min(anos) != 2006L || max(anos) > 2021L) {
    stop("Este exportador cobre a série antiga do CEMPRE, de 2006 até no máximo 2021. ",
         "A série 2022+ tem quebra metodológica e deve ser integrada separadamente.",
         call. = FALSE)
  }
  codigos_base <- sort(unique(cempre$cod_ibge))
  assert(length(codigos_base) >= 5500L && !anyNA(codigos_base),
         "Cobertura municipal inesperada na base central.")
  assert(all(table(cempre$ano) == length(codigos_base)),
         "A base central não tem cobertura município-ano completa.")
  assert(all(grepl("^[0-9]{7}$", codigos_base)),
         "Há códigos IBGE municipais fora do padrão de 7 dígitos.")

  complete_grid <- tidyr::expand_grid(cod_ibge = munic_geo$cod_ibge, ano = anos)
  ausentes <- dplyr::anti_join(complete_grid, cempre, by = chave)
  assert(nrow(ausentes) == 0L,
         paste0("A base central não tem ", nrow(ausentes),
                " registros para municípios/anos com geometria; nenhum foi inventado."))

  pop_raw <- readRDS("data/population.rds")
  pib_raw <- readRDS("data/pibmunic.rds")
  assert(all(c("nivel", "cod_ibge", "ano", "populacao") %in% names(pop_raw)),
         "data/population.rds mudou de esquema.")
  assert(all(c("nivel", "cod_ibge", "ano", "pib") %in% names(pib_raw)),
         "data/pibmunic.rds mudou de esquema.")
  pop_munic <- pop_raw |>
    dplyr::filter(nivel == "municipio", !is.na(populacao)) |>
    dplyr::transmute(cod_ibge = as.character(cod_ibge), ano = as.integer(ano),
                     populacao = as.numeric(populacao))
  pib_munic <- pib_raw |>
    dplyr::filter(nivel == "municipio", !is.na(pib)) |>
    dplyr::transmute(cod_ibge = as.character(cod_ibge), ano = as.integer(ano),
                     pib = as.numeric(pib) * 1000)
  assert_chave_unica(pop_munic, chave, "População municipal")
  assert_chave_unica(pib_munic, chave, "PIB municipal")

  # Ausências conhecidas: Mojuí dos Campos (1504752), criado em 2012.
  # Outro município ou período ausente exige revisão, não preenchimento por zero.
  verificar_ausencias_denominador <- function(d, nome, anos_ausentes) {
    chaves_sem <- dplyr::anti_join(complete_grid, d, by = chave)
    esperadas <- complete_grid |>
      dplyr::filter(cod_ibge == "1504752", ano %in% anos_ausentes)
    obtidas <- paste(chaves_sem$cod_ibge, chaves_sem$ano)
    previstas <- paste(esperadas$cod_ibge, esperadas$ano)
    if (!identical(obtidas, previstas)) {
      exemplos <- utils::head(obtidas, 10L)
      stop(nome, ": cobertura ausente diferente do conhecido para Mojuí dos Campos. ",
           "Exemplos: ", paste(exemplos, collapse = ", "), call. = FALSE)
    }
  }
  verificar_ausencias_denominador(pop_munic, "População", anos[anos < 2012L])
  verificar_ausencias_denominador(pib_munic, "PIB", anos[anos <= 2012L])

  attrs <- complete_grid |>
    dplyr::left_join(cempre, by = chave) |>
    dplyr::left_join(munic_meta, by = "cod_ibge") |>
    dplyr::left_join(pop_munic, by = chave) |>
    dplyr::left_join(pib_munic, by = chave) |>
    dplyr::select(cod_ibge, ano, nm_municip, estado,
                  cempre_n_empresas_organizacoes, cempre_n_ocupados,
                  cempre_n_ocupados_assalariados, cempre_salarios_remuneracoes,
                  populacao, pib)
  assert(nrow(attrs) == nrow(complete_grid), "Os joins alteraram a contagem município-ano.")
  assert_chave_unica(attrs, chave, "Atributos finais")
  assert(!anyNA(attrs$nm_municip) && !anyNA(attrs$estado),
         "Há códigos sem nome/sigla após os joins.")

  # Confere os valores do CEMPRE, incluindo a posição dos NA.
  cempre_esperado <- complete_grid |>
    dplyr::left_join(cempre, by = chave) |>
    dplyr::arrange(cod_ibge, ano)
  attrs_ordenados <- attrs |>
    dplyr::arrange(cod_ibge, ano)
  for (v in vars_cempre) {
    x <- attrs_ordenados[[v]]
    y <- cempre_esperado[[v]]
    assert(identical(is.na(x), is.na(y)), paste("A exportação alterou NA em", v))
    assert(all(is.na(x) | x == y), paste("A exportação alterou valores de", v))
  }

  # Dicionários: exatamente os quatro indicadores em PT e EN, sem rótulos vazios.
  ler_dicionario <- function(arquivo) {
    data.table::fread(arquivo, encoding = "UTF-8") |>
      dplyr::filter(var_group == "IBGE - CEMPRE") |>
      dplyr::transmute(var = as.character(var), label = as.character(label),
                       unidade = as.character(unidade))
  }
  dic_pt <- ler_dicionario("data/dz_munic_dic.csv")
  dic_en <- ler_dicionario("data/dz_munic_dic_en.csv")
  for (dic in list(dic_pt, dic_en)) {
    assert(setequal(dic$var, vars_cempre) && nrow(dic) == length(vars_cempre),
           "O dicionário CEMPRE deve conter exatamente as quatro variáveis do mapa.")
    assert(!anyNA(dic$label) && all(nzchar(dic$label)) &&
             !anyNA(dic$unidade) && all(nzchar(dic$unidade)),
           "Há rótulo ou unidade vazios no dicionário CEMPRE.")
  }

  states_boundary <- readRDS("global/states_boundary.rds") |>
    sf::st_transform(crs = 4326)
  legal_amazon_boundary <- readRDS("global/legal_amazon_boundary.rds") |>
    sf::st_transform(crs = 4326)
  assert(all(sf::st_is_valid(states_boundary)), "Há geometria estadual inválida.")
  assert(all(sf::st_is_valid(legal_amazon_boundary)), "Há geometria da Amazônia Legal inválida.")

  year_inicio <- min(anos)
  year_final <- max(anos)
  dictionary <- list(pt = dic_pt, en = dic_en,
                     year_inicio = year_inicio, year_final = year_final)
  arquivos_saida <- c("attributes.json", "dictionary.json", "municipalities.geojson",
                      "states_boundary.geojson", "legal_amazon_boundary.geojson")

  # Geração temporária, validação dos cinco arquivos e troca com rollback.
  dir.create(dirname(out_dir), recursive = TRUE, showWarnings = FALSE)
  stage_dir <- tempfile(pattern = ".cempre-export-stage-", tmpdir = dirname(out_dir))
  backup_dir <- tempfile(pattern = ".cempre-export-backup-", tmpdir = dirname(out_dir))
  dir.create(stage_dir)
  on.exit(if (dir.exists(stage_dir)) unlink(stage_dir, recursive = TRUE), add = TRUE)

  sf::st_write(munic_geo, file.path(stage_dir, "municipalities.geojson"),
               driver = "GeoJSON", quiet = TRUE)
  sf::st_write(states_boundary, file.path(stage_dir, "states_boundary.geojson"),
               driver = "GeoJSON", quiet = TRUE)
  sf::st_write(legal_amazon_boundary,
               file.path(stage_dir, "legal_amazon_boundary.geojson"),
               driver = "GeoJSON", quiet = TRUE)
  jsonlite::write_json(attrs, file.path(stage_dir, "attributes.json"),
                       dataframe = "rows", na = "null", auto_unbox = TRUE)
  jsonlite::write_json(dictionary, file.path(stage_dir, "dictionary.json"),
                       dataframe = "rows", auto_unbox = TRUE, pretty = TRUE)

  caminhos <- file.path(stage_dir, arquivos_saida)
  assert(all(file.exists(caminhos)), "A geração temporária não contém os cinco arquivos.")
  assert(all(file.info(caminhos)$size > 0), "Um arquivo exportado está vazio.")
  attrs_json <- jsonlite::fromJSON(file.path(stage_dir, "attributes.json"), simplifyVector = TRUE)
  assert(nrow(attrs_json) == nrow(complete_grid), "attributes.json tem contagem inesperada.")
  assert_chave_unica(attrs_json, chave, "attributes.json")
  assert(setequal(attrs_json$cod_ibge, munic_geo$cod_ibge),
         "attributes.json e GeoJSON têm códigos municipais diferentes.")
  assert(setequal(as.integer(attrs_json$ano), anos), "attributes.json tem anos inesperados.")
  for (v in vars_cempre) {
    assert(identical(is.na(attrs_json[[v]]), is.na(attrs_ordenados[[v]])),
           paste("JSON alterou NA em", v))
    assert(all(is.na(attrs_json[[v]]) | attrs_json[[v]] == attrs_ordenados[[v]]),
           paste("JSON alterou valores de", v))
  }
  geo_json <- sf::st_read(file.path(stage_dir, "municipalities.geojson"), quiet = TRUE)
  assert(nrow(geo_json) == nrow(munic_geo) && !anyDuplicated(as.character(geo_json$cod_ibge)),
         "municipalities.geojson tem contagem ou chave inválida.")
  assert(setequal(as.character(geo_json$cod_ibge), munic_geo$cod_ibge),
         "Códigos de municipalities.geojson divergem da entrada.")
  dic_json <- jsonlite::fromJSON(file.path(stage_dir, "dictionary.json"), simplifyVector = TRUE)
  assert(identical(as.integer(dic_json$year_inicio), year_inicio) &&
           identical(as.integer(dic_json$year_final), year_final),
         "dictionary.json não reflete os anos exportados.")
  assert(setequal(dic_json$pt$var, vars_cempre) && setequal(dic_json$en$var, vars_cempre),
         "Dicionários exportados não cobrem as quatro variáveis.")

  if (dir.exists(out_dir) && !file.rename(out_dir, backup_dir)) {
    stop("Não foi possível guardar os arquivos anteriores; exportação cancelada.",
         call. = FALSE)
  }
  if (!file.rename(stage_dir, out_dir)) {
    restaurou <- !dir.exists(backup_dir) || file.rename(backup_dir, out_dir)
    stop(if (restaurou) "Não foi possível instalar a geração validada; arquivos anteriores restaurados."
         else paste("Falha ao instalar arquivos. Backup preservado em", backup_dir),
         call. = FALSE)
  }
  if (dir.exists(backup_dir)) unlink(backup_dir, recursive = TRUE)

  tamanhos <- file.info(file.path(out_dir, arquivos_saida))$size
  message(sprintf("Exportação validada: %d municípios × %d anos (%d–%d); %d linhas; %.2f MB.",
                  nrow(munic_geo), length(anos), year_inicio, year_final,
                  nrow(attrs), sum(tamanhos) / 1e6))
  invisible(list(anos = anos, municipios = nrow(munic_geo), linhas = nrow(attrs)))
}

exportar_cempre()
