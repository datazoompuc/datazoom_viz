# scripts/pnadc_combina.R
#
# Junta os resultados de todos os anos (um .rds por ano, gerados pelos jobs do
# workflow "Atualiza PNADC") e grava as bases finais em data/
# (3 bases largas antigas + 3 bases novas "_base").
#
# Uso:  Rscript scripts/pnadc_combina.R <pasta_com_os_resultados> <pasta_de_saida>
# Padrao: resultados  data

suppressPackageStartupMessages({
  library(dplyr)
  library(purrr)
  library(readr)
})

args  <- commandArgs(trailingOnly = TRUE)
raiz  <- if (length(args) >= 1) args[1] else "resultados"
saida <- if (length(args) >= 2) args[2] else "data"

dir.create(saida, recursive = TRUE, showWarnings = FALSE)

# Em teste (so alguns anos) nao da para exigir a serie completa
parcial <- tolower(Sys.getenv("PNADC_PARCIAL", "false")) %in% c("true", "1", "sim")

bases <- c("ibge_pnadc_taxas", "ibge_pnadc_atividades", "ibge_pnadc_ocupacoes",
           "ibge_pnadc_taxas_base", "ibge_pnadc_atividades_base", "ibge_pnadc_ocupacoes_base")

# chave de cada base nova (as bases largas antigas usam group x composicao_demografica)
chave_base <- c("nivel", "cod_territorio", "recorte", "categoria_pt", "ano", "trimestre")

for (nome in bases) {
  arquivos <- list.files(
    raiz,
    pattern = paste0("^", nome, "\\.rds$"),
    recursive = TRUE, full.names = TRUE
  )
  if (length(arquivos) == 0) stop("Nenhum arquivo encontrado para ", nome, " em ", raiz)

  dat <- map_dfr(arquivos, readr::read_rds)
  nova <- grepl("_base$", nome)
  col_ano <- if (nova) "ano" else "Ano"
  col_tri <- if (nova) "trimestre" else "Trimestre"
  dat <- dat %>% arrange(across(all_of(c(col_ano, col_tri))))   # arrange() e estavel

  # conferencias: se algo nao fecha, para sem gravar
  trim_novo <- dat %>% select(all_of(c(col_ano, col_tri))) %>% distinct()
  names(trim_novo) <- c("ano", "tri")
  if (nova) {
    chave <- if ("setor" %in% names(dat)) c(chave_base, "setor") else chave_base
    if (anyDuplicated(dat[, chave]) > 0) stop("Chave duplicada em ", nome)
  }
  # a base nova nao pode perder trimestres que a salva (em data/) tinha
  salva <- file.path(saida, paste0(nome, ".rds"))
  if (file.exists(salva)) {
    ant <- as.data.frame(readr::read_rds(salva)) %>% select(all_of(c(col_ano, col_tri))) %>% distinct()   # as.data.frame: a base salva pode ser um grouped_df com grupos que nao existem mais
    names(ant) <- c("ano", "tri")
    perdidos <- anti_join(ant, trim_novo, by = c("ano", "tri"))
    if (nrow(perdidos) > 0) {
      stop(nome, ": a base nova perderia trimestres que a salva tinha (ex.: ",
           perdidos$ano[1], "-T", perdidos$tri[1], "). Nada foi gravado.")
    }
  }
  # serie completa: comeca em 2012-T1 e nao tem buraco (anos anteriores ao ultimo com 4 trimestres)
  if (!parcial) {
    ult_ano <- max(trim_novo$ano)
    if (min(trim_novo$ano) != 2012 || !(1 %in% trim_novo$tri[trim_novo$ano == 2012])) {
      stop(nome, ": a serie nao comeca em 2012-T1.")
    }
    for (a in 2012:ult_ano) {
      tris <- sort(trim_novo$tri[trim_novo$ano == a])
      esperado <- if (a < ult_ano) 1:4 else seq_len(max(tris))
      if (!identical(as.integer(tris), as.integer(esperado))) {
        stop(nome, ": faltam trimestres em ", a, " (encontrei ", paste(tris, collapse = ","), ").")
      }
    }
  }
  n_trim <- nrow(trim_novo)
  ult <- max(trim_novo$ano)
  message(nome, ": ", length(arquivos), " arquivos, ", n_trim, " trimestres, ",
          nrow(dat), " linhas, ate ", ult, "-T", max(trim_novo$tri[trim_novo$ano == ult]))

  readr::write_rds(dat, file.path(saida, paste0(nome, ".rds")), compress = "gz")
}

# dicionario (igual em todos os jobs; basta copiar um)
dic <- list.files(raiz, pattern = "^ibge_pnadc_taxas_dic\\.csv$",
                  recursive = TRUE, full.names = TRUE)
if (length(dic) > 0) {
  file.copy(dic[1], file.path(saida, "ibge_pnadc_taxas_dic.csv"), overwrite = TRUE)
}

message("OK: bases gravadas em ", saida)
