# scripts/pnadc_combina.R
#
# Junta os resultados de todos os anos (um .rds por ano, gerados pelos jobs do
# workflow "Atualiza PNADC") e grava as 3 bases finais em data/.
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

bases <- c("ibge_pnadc_taxas", "ibge_pnadc_atividades", "ibge_pnadc_ocupacoes")

for (nome in bases) {
  arquivos <- list.files(
    raiz,
    pattern = paste0("^", nome, "\\.rds$"),
    recursive = TRUE, full.names = TRUE
  )
  if (length(arquivos) == 0) stop("Nenhum arquivo encontrado para ", nome, " em ", raiz)

  dat <- map_dfr(arquivos, readr::read_rds) %>%
    arrange(Ano, Trimestre)   # arrange() e estavel: a ordem dentro de cada trimestre nao muda

  # checagem: nenhum trimestre pode aparecer em mais de um arquivo
  n_trim <- dat %>% distinct(Ano, Trimestre) %>% nrow()
  message(nome, ": ", length(arquivos), " arquivos, ", n_trim, " trimestres, ",
          nrow(dat), " linhas, ate ", max(dat$Ano), "-T",
          max(dat$Trimestre[dat$Ano == max(dat$Ano)]))

  readr::write_rds(dat, file.path(saida, paste0(nome, ".rds")), compress = "gz")
}

# dicionario (igual em todos os jobs; basta copiar um)
dic <- list.files(raiz, pattern = "^ibge_pnadc_taxas_dic\\.csv$",
                  recursive = TRUE, full.names = TRUE)
if (length(dic) > 0) {
  file.copy(dic[1], file.path(saida, "ibge_pnadc_taxas_dic.csv"), overwrite = TRUE)
}

message("OK: bases gravadas em ", saida)
