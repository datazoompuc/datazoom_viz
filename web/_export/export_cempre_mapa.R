############################################################
# Exporta GeoJSON e JSON estáticos para web/map_dz_munic_cempre/.
# Fonte de atributos: data/cempre.rds (base central integrada).
# Geografia e nomes: global/*.rds e datazoom.amazonia::municipalities.
# O período vem dos anos existentes na base central. O app atual percorre
# anos inteiros; o script falha se encontrar lacunas na série.
# Execute da raiz: Rscript web/_export/export_cempre_mapa.R
############################################################

pacotes <- c("dplyr", "tidyr", "sf", "jsonlite", "datazoom.amazonia")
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
    "data/cempre.rds", "data/population.rds", "data/pibmunic.rds",
    "data/inpc.rds",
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

  # A base central guarda a tabela SIDRA de cada ano. Preservar as duas séries
  # e a identificação da quebra de 2022 para que o app possa sinalizá-la.
  cempre_integrado <- readRDS("data/cempre.rds")
  vars_cempre <- c("cempre_n_empresas_organizacoes", "cempre_n_ocupados",
                   "cempre_n_ocupados_assalariados", "cempre_salarios_remuneracoes")
  chave <- c("cod_ibge", "ano")
  assert(all(c("nivel", "tabela", chave, vars_cempre) %in% names(cempre_integrado)),
         "A base central do CEMPRE mudou de esquema.")
  assert(all(cempre_integrado$tabela %in% c(6449L, 9418L)),
         "A base central contém um código de tabela SIDRA não documentado.")
  # Salários e PIB são publicados em mil R$; converter para R$ como no rótulo
  # do app. Preservar NA e zeros.
  cempre <- cempre_integrado |>
    dplyr::filter(nivel == "municipio") |>
    dplyr::transmute(
      cod_ibge = as.character(cod_ibge), ano = as.integer(ano),
      tabela_sidra = as.integer(tabela),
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
  tabela_esperada <- ifelse(cempre$ano <= 2021L, 6449L, 9418L)
  assert(all(cempre$tabela_sidra == tabela_esperada),
         "A tabela SIDRA não corresponde à série documentada (6449 até 2021; 9418 desde 2022).")
  tabela_por_ano <- cempre |>
    dplyr::distinct(ano, tabela_sidra) |>
    dplyr::arrange(ano)
  assert(!anyDuplicated(tabela_por_ano$ano),
         "Um ano aparece associado a mais de uma tabela SIDRA.")
  anos_outra_tabela <- tabela_por_ano$ano[
    tabela_por_ano$tabela_sidra != tabela_por_ano$tabela_sidra[1]
  ]
  quebra_serie <- if (length(anos_outra_tabela)) min(anos_outra_tabela) else NULL
  if (!is.null(quebra_serie) && quebra_serie != 2022L) {
    stop("A quebra de tabela esperada para 2022 ocorreu em ", quebra_serie,
         ". Revise a documentação e a apresentação do mapa.", call. = FALSE)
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
  assert(all(is.finite(pop_munic$populacao) & pop_munic$populacao > 0),
         "População municipal contém valores inválidos para a interpolação.")

  # Quando falta um ano inteiro entre dois anos publicados, estimar a população
  # pela média geométrica dos vizinhos. A origem fica identificada na exportação.
  anos_pop <- unique(pop_munic$ano)
  anos_interpolar <- anos[!anos %in% anos_pop & (anos - 1L) %in% anos_pop &
                            (anos + 1L) %in% anos_pop]
  pop_munic <- dplyr::mutate(pop_munic, populacao_interpolada = FALSE)
  if (length(anos_interpolar)) {
    interpolada <- dplyr::bind_rows(lapply(anos_interpolar, function(a) {
      antes <- pop_munic |>
        dplyr::filter(ano == a - 1L) |>
        dplyr::select(cod_ibge, antes = populacao)
      depois <- pop_munic |>
        dplyr::filter(ano == a + 1L) |>
        dplyr::select(cod_ibge, depois = populacao)
      dplyr::inner_join(antes, depois, by = "cod_ibge") |>
        dplyr::transmute(cod_ibge, ano = as.integer(a),
                         populacao = sqrt(antes * depois),
                         populacao_interpolada = TRUE)
    }))
    pop_munic <- dplyr::bind_rows(pop_munic, interpolada)
    assert_chave_unica(pop_munic, chave, "População com estimativas")
    message("População interpolada pela média geométrica em: ",
            paste(anos_interpolar, collapse = ", "))
  }

  # Preservar ausências restantes. Fora dos anos inteiros sem publicação,
  # Mojuí dos Campos (1504752) pode faltar por ter sido instalado em 2012.
  verificar_cobertura_denominador <- function(d, nome, ano_limite_mojui) {
    chaves_sem <- dplyr::anti_join(complete_grid, d, by = chave)
    anos_sem <- chaves_sem |>
      dplyr::count(ano, name = "faltantes") |>
      dplyr::filter(faltantes == length(munic_geo$cod_ibge)) |>
      dplyr::pull(ano)
    ausencias_parciais <- chaves_sem |>
      dplyr::filter(!ano %in% anos_sem) |>
      dplyr::filter(!(cod_ibge == "1504752" & ano <= ano_limite_mojui))
    assert(nrow(ausencias_parciais) == 0L,
           paste0(nome, ": faltam códigos município-ano além de anos inteiros sem publicação e Mojuí dos Campos. Exemplos: ",
                  paste(utils::head(paste(ausencias_parciais$cod_ibge,
                                           ausencias_parciais$ano), 10L), collapse = ", ")))
    if (length(anos_sem)) {
      message(nome, " sem dados para todos os municípios em: ",
              paste(sort(anos_sem), collapse = ", "))
    }
    message(nome, " ausente em ", nrow(chaves_sem), " combinações do grid do mapa.")
  }
  verificar_cobertura_denominador(pop_munic, "População", 2011L)
  verificar_cobertura_denominador(pib_munic, "PIB", 2012L)

  # O salário é pago ao longo do ano: deflacionar pela média dos 12 índices
  # mensais do INPC. O ano-base padrão é o último ano completo disponível.
  inpc_base <- readRDS("data/inpc.rds")
  assert(all(c("ano", "mes", "inpc") %in% names(inpc_base)),
         "data/inpc.rds mudou de esquema.")
  assert(!anyDuplicated(inpc_base[c("ano", "mes")]),
         "data/inpc.rds tem mês duplicado.")
  inpc_anual <- inpc_base |>
    dplyr::group_by(ano) |>
    dplyr::summarise(meses = dplyr::n(), inpc_medio = mean(inpc), .groups = "drop") |>
    dplyr::filter(meses == 12L)
  ano_base_precos <- max(inpc_anual$ano)
  anos_sem_inpc <- setdiff(anos, inpc_anual$ano)
  assert(length(anos_sem_inpc) == 0L,
         paste0("Falta INPC anual completo para: ", paste(anos_sem_inpc, collapse = ", ")))
  inpc_base_valor <- inpc_anual$inpc_medio[inpc_anual$ano == ano_base_precos]
  fatores_preco <- inpc_anual |>
    dplyr::filter(ano %in% anos) |>
    dplyr::mutate(fator = round(inpc_base_valor / inpc_medio, 6L)) |>
    dplyr::arrange(ano)

  attrs <- complete_grid |>
    dplyr::left_join(cempre, by = chave) |>
    dplyr::left_join(munic_meta, by = "cod_ibge") |>
    dplyr::left_join(pop_munic, by = chave) |>
    dplyr::left_join(pib_munic, by = chave) |>
    dplyr::mutate(populacao_interpolada = dplyr::coalesce(populacao_interpolada, FALSE)) |>
    dplyr::select(cod_ibge, ano, nm_municip, estado,
                  cempre_n_empresas_organizacoes, cempre_n_ocupados,
                  cempre_n_ocupados_assalariados, cempre_salarios_remuneracoes,
                  populacao, populacao_interpolada, pib)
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

  # Rótulos específicos do app, com escopo formal do CEMPRE e unidades corretas.
  dic_pt <- tibble::tribble(
    ~var, ~label, ~unidade, ~nota,
    "cempre_n_empresas_organizacoes", "Empresas e outras organizações formais", "Empresas e organizações", "Empresas, órgãos públicos e entidades sem fins lucrativos com CNPJ ativo no município. Não inclui MEI.",
    "cempre_n_ocupados", "Pessoal ocupado em empresas e organizações formais", "Pessoas", "Assalariados mais sócios e proprietários, em 31 de dezembro. Só emprego formal: não inclui trabalho informal nem MEI.",
    "cempre_n_ocupados_assalariados", "Assalariados em empresas e organizações formais", "Pessoas", "Pessoas com vínculo empregatício, inclusive servidores públicos, em 31 de dezembro. Não inclui sócios e proprietários.",
    "cempre_salarios_remuneracoes", "Massa salarial paga por empresas e organizações formais", "R$", "Soma dos salários e outras remunerações pagos ao longo do ano por empresas, órgãos públicos e entidades com CNPJ no município."
  )
  dic_en <- tibble::tribble(
    ~var, ~label, ~unidade, ~nota,
    "cempre_n_empresas_organizacoes", "Formal companies and other organizations", "Companies and organizations", "Companies, public bodies and non-profits with an active CNPJ (tax ID) in the municipality. Excludes individual micro-entrepreneurs (MEI).",
    "cempre_n_ocupados", "People employed by formal companies and organizations", "People", "Employees plus partners and owners, on December 31. Formal jobs only: excludes informal work and MEI.",
    "cempre_n_ocupados_assalariados", "Employees of formal companies and organizations", "People", "People with an employment contract (including civil servants), on December 31. Excludes partners and owners.",
    "cempre_salarios_remuneracoes", "Wage bill paid by formal companies and organizations", "R$", "Sum of wages and other remuneration paid over the year by companies, public bodies and non-profits with a CNPJ in the municipality."
  )
  for (dic in list(dic_pt, dic_en)) {
    assert(setequal(dic$var, vars_cempre) && nrow(dic) == length(vars_cempre),
           "O dicionário CEMPRE deve conter exatamente as quatro variáveis do mapa.")
    assert(!anyNA(dic$label) && all(nzchar(dic$label)) &&
             !anyNA(dic$unidade) && all(nzchar(dic$unidade)) &&
             !anyNA(dic$nota) && all(nzchar(dic$nota)),
           "Há rótulo, unidade ou nota vazia no dicionário.")
  }

  states_boundary <- readRDS("global/states_boundary.rds") |>
    sf::st_transform(crs = 4326)
  legal_amazon_boundary <- readRDS("global/legal_amazon_boundary.rds") |>
    sf::st_transform(crs = 4326)
  assert(all(sf::st_is_valid(states_boundary)), "Há geometria estadual inválida.")
  assert(all(sf::st_is_valid(legal_amazon_boundary)), "Há geometria da Amazônia Legal inválida.")

  year_inicio <- min(anos)
  year_final <- max(anos)
  dictionary <- list(
    pt = dic_pt, en = dic_en,
    year_inicio = year_inicio, year_final = year_final,
    populacao_anos_interpolados = as.list(anos_interpolar),
    precos = list(indice = "INPC", ano_base = ano_base_precos,
                  fator = as.list(stats::setNames(fatores_preco$fator,
                                                   fatores_preco$ano)))
  )
  if (!is.null(quebra_serie)) dictionary$quebra_serie <- quebra_serie
  arquivos_saida <- c("attributes.json", "dictionary.json", "municipalities.geojson",
                      "states_boundary.geojson", "legal_amazon_boundary.geojson")

  # Geração temporária fora de web/ (para nunca entrar no deploy), validação
  # dos cinco arquivos e troca com rollback. O temporário fica no mesmo volume
  # do repositório para que file.rename() seja atômico.
  stage_dir <- tempfile(pattern = ".cempre-export-stage-", tmpdir = ".")
  backup_dir <- tempfile(pattern = ".cempre-export-backup-", tmpdir = ".")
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
                       dataframe = "rows", auto_unbox = TRUE, pretty = TRUE,
                       digits = NA)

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
  assert(!is.null(dic_json$precos$fator) &&
           identical(as.integer(dic_json$precos$ano_base), ano_base_precos),
         "dictionary.json não contém os fatores INPC esperados.")
  if (!is.null(quebra_serie)) {
    assert(identical(as.integer(dic_json$quebra_serie), quebra_serie),
           "dictionary.json não informa corretamente a quebra metodológica.")
  }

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
