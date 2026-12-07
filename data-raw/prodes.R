# Carrega o pacote
library(datazoom.amazonia)

if (!dir.exists("data")) {
    stop(
        "Pasta 'data/' não encontrada. Rode o script a partir da raiz do repositório (datazoom_viz)."
    )
}

ns_dza <- asNamespace("datazoom.amazonia")
if (!all(vapply(c("dataset_meta", "parse_years"), exists, logical(1), envir = ns_dza))) {
    stop("Atualize o pacote: remotes::install_github('datazoompuc/datazoom.amazonia')")
}

# Robustez de download
com_tentativas <- function(f, tentativas = 3) {
    old_opts <- options(
        download.file.method = "curl",
        download.file.extra = "--retry 30 --retry-all-errors --retry-delay 3 --speed-limit 5000 --speed-time 60"
    )
    on.exit(options(old_opts), add = TRUE)

    for (i in seq_len(tentativas)) {
        res <- tryCatch(f(), error = function(e) {
            message("Tentativa ", i, " de ", tentativas, " falhou: ", conditionMessage(e))
            NULL
        })
        if (!is.null(res)) return(res)
        if (i < tentativas) Sys.sleep(10 * i)
    }
    stop("Download do PRODES falhou após ", tentativas, " tentativas.", call. = FALSE)
}

# Tabela de referência da Amazônia Legal (datazoom.amazonia::municipalities)
municipios_amz <- data.table::data.table(
    cod_ibge = sprintf("%07d", as.integer(datazoom.amazonia::municipalities$code_muni)),
    amazonia_legal = datazoom.amazonia::municipalities$legal_amazon == 1
)
stopifnot(
    nrow(municipios_amz) > 0,
    !anyDuplicated(municipios_amz$cod_ibge),
    !anyNA(municipios_amz)
)

# Padroniza tipos de coluna: códigos em texto, flag amazonia_legal, áreas sem 'units' e ano inteiro
padronizar_prodes <- function(df) {
    df <- data.table::as.data.table(units::drop_units(df))
    df$cod_ibge   <- sprintf("%07d", as.integer(df$cod_ibge))
    df$cod_uf     <- sprintf("%02d", as.integer(df$cod_uf))
    df$cod_regiao <- as.character(as.integer(df$cod_regiao))
    df$ano        <- as.integer(df$ano)
    if ("amazonia_legal" %in% names(df)) df[, amazonia_legal := NULL]
    df <- merge(df, municipios_amz, by = "cod_ibge", all.x = TRUE, sort = FALSE)
    data.table::setorder(df, ano, cod_ibge)
    cols_inicio <- c(
        "cod_ibge", "municipio", "cod_uf", "uf", "nome_uf",
        "cod_regiao", "regiao", "amazonia_legal"
    )
    data.table::setcolorder(df, c(cols_inicio, setdiff(names(df), cols_inicio)))
    df
}

# Conferências antes de gravar cada base
conferir_prodes <- function(df, col_area, anos_esperados) {
    stopifnot(
        nrow(df) > 0,
        !anyDuplicated(df, by = c("cod_ibge", "ano")),
        !anyNA(df),
        is.character(df$cod_ibge),
        all(nchar(df$cod_ibge) == 7),
        is.character(df$cod_uf),
        is.character(df$cod_regiao),
        is.logical(df$amazonia_legal),
        length(unique(df$cod_ibge[df$amazonia_legal])) == sum(municipios_amz$amazonia_legal),
        is.integer(df$ano),
        !inherits(df$area_km2, "units"),
        !inherits(df[[col_area]], "units"),
        all(df[[col_area]] >= 0),
        setequal(unique(df$ano), anos_esperados)
    )
}

resumo_prodes <- function(df, arquivo) {
    anos_df <- sort(unique(df$ano))
    faixa <- if (length(anos_df) == 1) {
        as.character(anos_df)
    } else {
        paste0(min(anos_df), "-", max(anos_df))
    }
    n_mun <- length(unique(df$cod_ibge))
    n_amz <- length(unique(df$cod_ibge[df$amazonia_legal]))
    message(
        sprintf(
            "  %-40s %6d linhas | anos: %-9s | municípios: %d (%d Amazônia Legal) | %.1f KB",
            arquivo,
            nrow(df),
            faixa,
            n_mun,
            n_amz,
            file.size(arquivo) / 1024
        )
    )
}

# Parâmetros de ano
ano_inicial <- 2007
ano_final_manual <- NULL

# Obtém os anos disponíveis dinamicamente
anos_disponiveis <- function(dataset) {
    anos_fonte <- datazoom.amazonia:::parse_years(
        datazoom.amazonia:::dataset_meta("prodes", dataset, "available_time")
    )
    if (length(anos_fonte) == 0) {
        stop("O manifest do pacote não traz o available_time de prodes/", dataset)
    }
    ultimo_ano <- if (is.null(ano_final_manual)) max(anos_fonte) else ano_final_manual
    anos_fonte[anos_fonte >= ano_inicial & anos_fonte <= ultimo_ano]
}

# 1. Base de desmatamento
anos_def <- anos_disponiveis("deforestation")
prodes_deforestation <- com_tentativas(function() {
    load_prodes(
        dataset = "deforestation",
        time_period = anos_def,
        raw_data = FALSE,
        language = "pt"
    )
}) |> padronizar_prodes()

conferir_prodes(prodes_deforestation, "desmatamento_km2", anos_def)
saveRDS(prodes_deforestation, file = "./data/prodes_deforestation.rds")

# 2. Base de desmatamento residual
anos_res <- anos_disponiveis("residual_deforestation")
prodes_residual_deforestation <- com_tentativas(function() {
    load_prodes(
        dataset = "residual_deforestation",
        time_period = anos_res,
        raw_data = FALSE,
        language = "pt"
    )
}) |> padronizar_prodes()

conferir_prodes(prodes_residual_deforestation, "desmatamento_residual_km2", anos_res)
saveRDS(prodes_residual_deforestation, file = "./data/prodes_residual_deforestation.rds")

# 3. Base de vegetação nativa
anos_veg <- anos_disponiveis("native_vegetation")
prodes_native_vegetation <- com_tentativas(function() {
    load_prodes(
        dataset = "native_vegetation",
        time_period = anos_veg,
        raw_data = FALSE,
        language = "pt"
    )
}) |> padronizar_prodes()

conferir_prodes(prodes_native_vegetation, "vegetacao_nativa_km2", anos_veg)
saveRDS(prodes_native_vegetation, file = "./data/prodes_native_vegetation.rds")

# 4. Base de não-floresta
anos_nf <- anos_disponiveis("non_forest")
prodes_non_forest <- com_tentativas(function() {
    load_prodes(
        dataset = "non_forest",
        time_period = anos_nf,
        raw_data = FALSE,
        language = "pt"
    )
}) |> padronizar_prodes()

conferir_prodes(prodes_non_forest, "nao_floresta_km2", anos_nf)
saveRDS(prodes_non_forest, file = "./data/prodes_non_forest.rds")

# Resumo final
message("Bases do PRODES salvas com sucesso:")
resumo_prodes(prodes_deforestation, "./data/prodes_deforestation.rds")
resumo_prodes(prodes_residual_deforestation, "./data/prodes_residual_deforestation.rds")
resumo_prodes(prodes_native_vegetation, "./data/prodes_native_vegetation.rds")
resumo_prodes(prodes_non_forest, "./data/prodes_non_forest.rds")
