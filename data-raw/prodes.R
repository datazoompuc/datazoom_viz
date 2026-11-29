# Carrega o pacote
library(datazoom.amazonia)

if (!dir.exists("data")) {
    stop(
        "Pasta 'data/' não encontrada. Rode o script a partir da raiz do repositório (datazoom_viz)."
    )
}

# Robustez de download
options(
    timeout = max(3600, getOption("timeout")),
    download.file.method = "curl",
    download.file.extra = "-L -C - --retry 30 --retry-all-errors --retry-delay 3 --speed-limit 5000 --speed-time 60"
)

com_tentativas <- function(f, tentativas = 3) {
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

# Parâmetros de ano
ano_inicial <- 2007
ano_final_manual <- NULL

# Obtém os anos disponíveis dinamicamente
anos_disponiveis <- function(dataset) {
    anos_fonte <- datazoom.amazonia:::parse_years(datazoom.amazonia:::dataset_meta("prodes", dataset, "available_time"))
    if (length(anos_fonte) == 0) {
        stop("O manifest do pacote não traz o available_time de prodes/",
             dataset)
    }
    ultimo_ano <- if (is.null(ano_final_manual))
        max(anos_fonte)
    else
        ano_final_manual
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
})

stopifnot(
    nrow(prodes_deforestation) > 0,
    !anyDuplicated(prodes_deforestation, by = c("cod_ibge", "ano")),
    !anyNA(prodes_deforestation),
    all(as.numeric(prodes_deforestation$desmatamento_km2) >= 0),
    setequal(unique(prodes_deforestation$ano), anos_def)
)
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
})

stopifnot(
    nrow(prodes_residual_deforestation) > 0,
    !anyDuplicated(prodes_residual_deforestation, by = c("cod_ibge", "ano")),
    !anyNA(prodes_residual_deforestation),
    all(as.numeric(prodes_residual_deforestation$desmatamento_residual_km2) >= 0),
    setequal(unique(prodes_residual_deforestation$ano), anos_res)
)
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
})

stopifnot(
    nrow(prodes_native_vegetation) > 0,
    !anyDuplicated(prodes_native_vegetation, by = c("cod_ibge", "ano")),
    !anyNA(prodes_native_vegetation),
    all(as.numeric(prodes_native_vegetation$vegetacao_nativa_km2) >= 0),
    setequal(unique(prodes_native_vegetation$ano), anos_veg)
)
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
})

stopifnot(
    nrow(prodes_non_forest) > 0,
    !anyDuplicated(prodes_non_forest, by = c("cod_ibge", "ano")),
    !anyNA(prodes_non_forest),
    all(as.numeric(prodes_non_forest$nao_floresta_km2) >= 0),
    setequal(unique(prodes_non_forest$ano), anos_nf)
)
saveRDS(prodes_non_forest, file = "./data/prodes_non_forest.rds")
