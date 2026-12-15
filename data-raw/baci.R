# Carrega os pacotes
library(tidyverse)
library(datazoom.amazonia)

if (!dir.exists("data")) {
  stop("Pasta 'data/' não encontrada. Rode o script a partir da raiz do repositório (datazoom_viz).")
}

faltando <- c("file_cache_set", "file_cache_key", "dataset_url", "dataset_meta", "parse_years") |>
  purrr::discard(exists, envir = asNamespace("datazoom.amazonia"))
if (length(faltando) > 0) {
  stop("Atualize o pacote: remotes::install_github('datazoompuc/datazoom.amazonia')")
}

# Robustez de download
com_tentativas <- function(f, tentativas = 3) {
  old_opts <- options(
    download.file.method = "curl",
    download.file.extra = "-L -C - --retry 30 --retry-all-errors --retry-delay 5 --speed-limit 5000 --speed-time 60"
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
  stop("Download do BACI falhou após ", tentativas, " tentativas.", call. = FALSE)
}

# Parâmetros de ano
ano_inicial <- 1995
ano_final_manual <- NULL
arquivo_saida <- "./data/baci.rds"

# Obtém os anos disponíveis dinamicamente do manifest
anos_fonte <- datazoom.amazonia:::parse_years(
  datazoom.amazonia:::dataset_meta("baci", "HS92", "available_time")
)
if (length(anos_fonte) == 0) {
  stop("O manifest do pacote não traz o available_time de baci/HS92.")
}
ultimo_ano <- if (is.null(ano_final_manual)) max(anos_fonte) else ano_final_manual
anos <- anos_fonte[anos_fonte >= ano_inicial & anos_fonte <= ultimo_ano]

# Download do zip com retomada por versão e registro no cache do pacote
url_baci <- datazoom.amazonia:::dataset_url("baci", "HS92")
versao_baci <- sub("^BACI_[^_]+_", "", tools::file_path_sans_ext(basename(url_baci)))
pasta_cache_raiz <- file.path(dirname(tempdir()), "baci_cache")
dir_baci <- file.path(pasta_cache_raiz, versao_baci)
dir.create(dir_baci, recursive = TRUE, showWarnings = FALSE)
zip_baci <- file.path(dir_baci, basename(url_baci))

com_tentativas(function() {
  csvs_anos <- function() list.files(dir_baci, pattern = "^BACI_HS92_Y[0-9]{4}_.*\\.csv$")
  if (!file.exists(zip_baci) || length(csvs_anos()) < length(anos)) {
    status <- utils::download.file(url = url_baci, destfile = zip_baci, method = "curl", quiet = FALSE)
    if (!identical(status, 0L)) stop("download.file retornou status ", status)
    tryCatch(
      utils::unzip(zip_baci, exdir = dir_baci),
      warning = function(w) {
        unlink(zip_baci)
        unlink(list.files(dir_baci, pattern = "\\.csv$", full.names = TRUE))
        stop("Falha ao descompactar o zip do BACI: ", conditionMessage(w), call. = FALSE)
      },
      error = function(e) {
        unlink(zip_baci)
        unlink(list.files(dir_baci, pattern = "\\.csv$", full.names = TRUE))
        stop("Falha ao descompactar o zip do BACI: ", conditionMessage(e), call. = FALSE)
      }
    )
  }
  n_csv <- length(csvs_anos())
  if (n_csv < length(anos)) {
    unlink(zip_baci)
    unlink(list.files(dir_baci, pattern = "\\.csv$", full.names = TRUE))
    stop("Encontrados ", n_csv, " CSVs anuais após descompactar o zip do BACI (esperados ao menos ", length(anos), ").")
  }
  datazoom.amazonia:::file_cache_set(
    datazoom.amazonia:::file_cache_key(url_baci, ".zip"),
    dir = dir_baci, temp = zip_baci
  )
  TRUE
})

# Processa e agrega ano a ano para otimizar o uso de memória
soma_bruta <- 0
world_trade_sh4 <- dplyr::bind_rows(lapply(anos, function(a) {
  df <- suppressMessages(load_baci(
    dataset     = "HS92",
    raw_data    = TRUE,
    time_period = a
  ))[[1]]

  soma_bruta <<- soma_bruta + sum(as.numeric(df$v), na.rm = TRUE)

  res <- tibble::as_tibble(df) |>
    dplyr::rename(
      ano   = t,
      valor = v
    ) |>
    dplyr::mutate(
      ano     = as.integer(ano),
      cod_sh4 = substr(stringr::str_pad(as.character(k), 6, pad = "0"), 1, 4)
    ) |>
    dplyr::group_by(ano, cod_sh4) |>
    dplyr::summarise(valor_total = sum(valor, na.rm = TRUE), .groups = "drop")

  rm(df)
  gc(verbose = FALSE)
  res
}))

# Conferências antes de gravar
stopifnot(
  nrow(world_trade_sh4) > 0,
  !anyDuplicated(world_trade_sh4[c("ano", "cod_sh4")]),
  !anyNA(world_trade_sh4),
  all(nchar(world_trade_sh4$cod_sh4) == 4),
  all(world_trade_sh4$valor_total > 0),
  setequal(unique(world_trade_sh4$ano), anos),
  isTRUE(all.equal(sum(world_trade_sh4$valor_total), soma_bruta))
)

# Salva o RDS final e limpa o cache temporário do BACI
saveRDS(world_trade_sh4, file = arquivo_saida)
unlink(pasta_cache_raiz, recursive = TRUE)

message(
  "Base salva em ", arquivo_saida, ": ",
  nrow(world_trade_sh4), " linhas | anos: ",
  min(world_trade_sh4$ano), "-", max(world_trade_sh4$ano),
  " | SH4: ", dplyr::n_distinct(world_trade_sh4$cod_sh4),
  " | tamanho: ", round(file.size(arquivo_saida) / 1024, 1), " KB"
)
