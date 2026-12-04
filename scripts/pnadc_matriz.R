# scripts/pnadc_matriz.R
#
# Monta a lista de jobs do workflow "Atualiza PNADC": um job por ano, com os
# trimestres que JA existem no FTP do IBGE.
# Variavel de ambiente opcional PNADC_ANOS (ex. "2024" ou "2023 2024") para
# testar so com alguns anos. Em branco = de 2012 ate o ano atual.
#
# Escreve em $GITHUB_OUTPUT uma linha:  matriz={"include":[{"ano":2012,"tris":"1,2,3,4"}, ...]}

suppressPackageStartupMessages(library(httr))

anos_env <- trimws(Sys.getenv("PNADC_ANOS", ""))
ano_atual <- as.integer(format(Sys.Date(), "%Y"))

anos <- if (nzchar(anos_env)) {
  as.integer(strsplit(anos_env, "[ ,]+")[[1]])
} else {
  2012:ano_atual
}

existe <- function(ano, tri, tentativas = 3) {
  url <- sprintf(
    paste0(
      "https://ftp.ibge.gov.br/Trabalho_e_Rendimento/",
      "Pesquisa_Nacional_por_Amostra_de_Domicilios_continua/",
      "Trimestral/Microdados/%d/PNADC_0%d%d.zip"
    ),
    ano, tri, ano
  )
  for (i in seq_len(tentativas)) {
    resp <- tryCatch(
      httr::GET(url, httr::timeout(60), httr::add_headers(Range = "bytes=0-0")),
      error = function(e) NULL
    )
    if (!is.null(resp)) {
      codigo <- httr::status_code(resp)
      if (codigo %in% c(200, 206)) return(TRUE)
      if (codigo == 404) return(FALSE)   # nao existe: nao precisa tentar de novo
    }
    Sys.sleep(5)
  }
  FALSE
}

itens <- character(0)
for (ano in anos) {
  tris <- Filter(function(tri) existe(ano, tri), 1:4)
  message(ano, ": trimestres encontrados = ", paste(tris, collapse = ","))
  if (length(tris) > 0) {
    itens <- c(itens, sprintf('{"ano":%d,"tris":"%s"}', ano, paste(tris, collapse = ",")))
  }
}

if (length(itens) == 0) stop("Nenhum trimestre encontrado no FTP do IBGE.")

matriz <- sprintf('{"include":[%s]}', paste(itens, collapse = ","))
message("matriz: ", matriz)

saida <- Sys.getenv("GITHUB_OUTPUT", "")
if (nzchar(saida)) cat("matriz=", matriz, "\n", sep = "", file = saida, append = TRUE)
