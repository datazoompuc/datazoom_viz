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

# Lista os arquivos da pasta do ano no FTP (os nomes podem ter data no final,
# ex.: PNADC_042023_20240822.zip), e devolve os trimestres encontrados.
trimestres_do_ano <- function(ano, tentativas = 3) {
  url <- sprintf(
    paste0(
      "https://ftp.ibge.gov.br/Trabalho_e_Rendimento/",
      "Pesquisa_Nacional_por_Amostra_de_Domicilios_continua/",
      "Trimestral/Microdados/%d/"
    ),
    ano
  )
  for (i in seq_len(tentativas)) {
    resp <- tryCatch(httr::GET(url, httr::timeout(60)), error = function(e) NULL)
    if (!is.null(resp)) {
      codigo <- httr::status_code(resp)
      message(ano, ": HTTP ", codigo)
      if (codigo == 404) return(integer(0))
      if (codigo == 200) {
        html <- rawToChar(httr::content(resp, as = "raw"))   # a pagina do IBGE vem em ISO-8859-1
        html <- iconv(html, from = "latin1", to = "UTF-8", sub = "")
        message(ano, ": pagina com ", nchar(html), " caracteres; tipo: ",
                httr::headers(resp)[["content-type"]])
        message(ano, ": inicio da pagina: ", substr(gsub("[[:space:]]+", " ", html), 1, 600))
        message(ano, ": 'PNADC' aparece ", lengths(regmatches(html, gregexpr("PNADC", html))), " vezes")
        achados <- regmatches(
          html,
          gregexpr(sprintf("PNADC_0[1-4]%d[^\"'<> ]*\\.zip", ano), html, ignore.case = TRUE)
        )[[1]]
        tris <- unique(as.integer(substr(achados, 8, 8)))
        return(sort(tris))
      }
    } else {
      message(ano, ": sem resposta do servidor (tentativa ", i, ")")
    }
    Sys.sleep(5)
  }
  integer(0)
}

itens <- character(0)
for (ano in anos) {
  tris <- trimestres_do_ano(ano)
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
