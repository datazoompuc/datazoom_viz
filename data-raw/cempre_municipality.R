# Projeção de compatibilidade da base central CEMPRE para consumidores legados.
# Execute da raiz do repositório. A fonte e as unidades são as de data/cempre.rds.

gerar_cempre_legado <- function() {
  if (!requireNamespace("dplyr", quietly = TRUE)) {
    stop("Instale dplyr para gerar a base legada.", call. = FALSE)
  }
  entrada <- "data/cempre.rds"
  saida <- "data/cempre_municipality_dza.rds"
  if (!file.exists(entrada)) stop("Base central não encontrada: ", entrada, call. = FALSE)
  base <- readRDS(entrada)
  indicadores <- c("cempre_n_empresas_organizacoes", "cempre_n_ocupados",
                   "cempre_n_ocupados_assalariados", "cempre_salarios_remuneracoes")
  colunas <- c("cod_ibge", "ano", indicadores)
  if (!all(c("nivel", colunas) %in% names(base))) {
    stop("Esquema inesperado na base central.", call. = FALSE)
  }
  legado <- base |>
    dplyr::filter(nivel == "municipio") |>
    dplyr::select(dplyr::all_of(colunas)) |>
    dplyr::arrange(cod_ibge, ano)
  if (!nrow(legado) || anyNA(legado[c("cod_ibge", "ano")]) ||
      any(!grepl("^[0-9]{7}$", legado$cod_ibge)) ||
      anyDuplicated(legado[c("cod_ibge", "ano")]) ||
      nrow(legado) != length(unique(legado$cod_ibge)) * length(unique(legado$ano)) ||
      !all(vapply(legado[indicadores], is.numeric, logical(1)))) {
    stop("Chaves, cobertura ou indicadores inválidos na projeção legada.", call. = FALSE)
  }
  if (file.exists(saida) && identical(readRDS(saida), legado)) {
    message("Base legada já corresponde à base central.")
    return(invisible(legado))
  }
  temporario <- tempfile(".cempre-legado-", tmpdir = "data", fileext = ".rds")
  backup <- paste0(temporario, ".backup")
  on.exit(unlink(temporario), add = TRUE)
  saveRDS(legado, temporario)
  if (!identical(readRDS(temporario), legado)) {
    stop("Falha ao validar a projeção temporária.", call. = FALSE)
  }
  if (file.exists(saida) && !file.rename(saida, backup)) {
    stop("Não foi possível guardar a base legada anterior.", call. = FALSE)
  }
  if (!file.rename(temporario, saida)) {
    restaurou <- !file.exists(backup) || file.rename(backup, saida)
    stop(if (restaurou) "Falha na gravação da base legada."
         else paste("Falha na restauração. Backup preservado em", backup), call. = FALSE)
  }
  if (file.exists(backup)) unlink(backup)
  message("Base legada gerada em ", saida, " com ", nrow(legado), " linhas.")
  invisible(legado)
}

gerar_cempre_legado()
