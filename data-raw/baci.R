# Carrega os pacotes
library(tidyverse)
library(data.table)
library(datazoom.amazonia)

if (!dir.exists("data")) {
  stop("Pasta 'data/' não encontrada. Rode o script a partir da raiz do repositório (datazoom_viz).")
}

# Robustez de download
options(
  timeout = max(36000, getOption("timeout")),
  download.file.method = "curl",
  download.file.extra = "-L -C - --retry 30 --retry-all-errors --retry-delay 5 --ssl-no-revoke"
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
  stop("Download do BACI falhou após ", tentativas, " tentativas.", call. = FALSE)
}

# Parâmetros de ano
ano_inicial <- 1995
ano_final_manual <- NULL

# Obtém os anos disponíveis dinamicamente do manifest
anos_fonte <- datazoom.amazonia:::parse_years(
  datazoom.amazonia:::dataset_meta("baci", "HS92", "available_time")
)
if (length(anos_fonte) == 0) {
  stop("O manifest do pacote não traz o available_time de baci/HS92.")
}
ultimo_ano <- if (is.null(ano_final_manual)) max(anos_fonte) else ano_final_manual
anos <- anos_fonte[anos_fonte >= ano_inicial & anos_fonte <= ultimo_ano]

# Download do zip com retomada e registro no cache
url_baci <- datazoom.amazonia:::dataset_url("baci", "HS92")
dir_baci <- file.path(dirname(tempdir()), "baci_cache")
dir.create(dir_baci, showWarnings = FALSE)
zip_baci <- file.path(dir_baci, basename(url_baci))

com_tentativas(function() {
  if (length(list.files(dir_baci, pattern = "\\.csv$")) < length(anos)) {
    status <- utils::download.file(url = url_baci, destfile = zip_baci, method = "curl", quiet = FALSE)
    if (!identical(status, 0L)) stop("download.file retornou status ", status)
    utils::unzip(zip_baci, exdir = dir_baci)
  }
  if (length(list.files(dir_baci, pattern = "\\.csv$")) == 0) {
    stop("Nenhum CSV encontrado após descompactar o zip do BACI.")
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

# Salva o RDS final
saveRDS(
  world_trade_sh4,
  file = "./data/auxiliar_exportacoes_totais_produtos_sh4_selecionados_baci.rds"
)
