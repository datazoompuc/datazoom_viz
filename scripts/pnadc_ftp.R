# scripts/pnadc_ftp.R
#
# Funcoes comuns de leitura do FTP do IBGE (usadas por pnadc_matriz.R e pnadc_checa.R).
# Usa httr2, com repeticao automatica (a fonte as vezes recusa ou corta a conexao).

url_ftp_pnadc <- function(ano) {
  # PNADC_FTP_BASE so existe para testar o script sem o IBGE
  base <- Sys.getenv(
    "PNADC_FTP_BASE",
    paste0("https://ftp.ibge.gov.br/Trabalho_e_Rendimento/",
           "Pesquisa_Nacional_por_Amostra_de_Domicilios_continua/Trimestral/Microdados/")
  )
  sprintf("%s%d/", base, ano)
}

# Lista os arquivos PNADC_0<tri><ano>*.zip da pasta do ano.
# Devolve um data.frame (ano, tri, arquivo, detalhe), vazio se a pasta nao existe (404),
# ou NULL se o servidor nao respondeu (o chamador decide: nao e o mesmo que "nao ha arquivos").
# `detalhe` e o que o indice do servidor mostra ao lado do nome (data e tamanho): se o IBGE
# republicar um trimestre (deflator revisado), esse texto muda.
lista_ftp_ano <- function(ano) {
  # repete ate 4 vezes, com pausa crescente, se a conexao cair; erros HTTP transitorios
  # (429, 5xx) sao repetidos pelo proprio req_retry
  resp <- NULL
  for (tentativa in 1:4) {
    resp <- tryCatch(
      httr2::request(url_ftp_pnadc(ano)) |>
        httr2::req_timeout(60) |>
        httr2::req_retry(
          max_tries = 3,
          is_transient = function(r) httr2::resp_status(r) %in% c(429, 500, 502, 503, 504),
          backoff = function(i) 5 * i
        ) |>
        httr2::req_error(is_error = function(r) FALSE) |>
        httr2::req_perform(),
      error = function(e) {
        message(ano, ": falha de conexao na tentativa ", tentativa, " (", conditionMessage(e), ")")
        NULL
      }
    )
    if (!is.null(resp)) break
    if (tentativa < 4) Sys.sleep(5 * tentativa)
  }
  if (is.null(resp)) return(NULL)

  codigo <- httr2::resp_status(resp)
  message(ano, ": HTTP ", codigo)
  vazio <- data.frame(ano = integer(0), tri = integer(0),
                      arquivo = character(0), detalhe = character(0))
  if (codigo == 404) return(vazio)
  if (codigo != 200) return(NULL)

  # a pagina do IBGE vem em ISO-8859-1
  html <- rawToChar(httr2::resp_body_raw(resp))
  html <- iconv(html, from = "latin1", to = "UTF-8", sub = "")

  padrao <- sprintf("href=\"(PNADC_0[1-4]%d[^\"]*\\.zip)\"[^>]*>[^<]*</a>([^<]{0,60})", ano)
  achados <- regmatches(html, gregexpr(padrao, html, ignore.case = TRUE))[[1]]
  if (length(achados) == 0) return(vazio)

  arquivo <- sub(padrao, "\\1", achados, ignore.case = TRUE)
  detalhe <- trimws(gsub("[[:space:]]+", " ", sub(padrao, "\\2", achados, ignore.case = TRUE)))
  out <- data.frame(
    ano = as.integer(ano),
    tri = as.integer(substr(arquivo, 8, 8)),
    arquivo = arquivo,
    detalhe = detalhe,
    stringsAsFactors = FALSE
  )
  out[order(out$tri, out$arquivo), ]
}

# Anos a consultar: PNADC_ANOS ("2024" ou "2023 2024") ou de 2012 ate o ano atual
anos_pnadc <- function() {
  anos_env <- trimws(Sys.getenv("PNADC_ANOS", ""))
  if (nzchar(anos_env)) as.integer(strsplit(anos_env, "[ ,]+")[[1]])
  else 2012:as.integer(format(Sys.Date(), "%Y"))
}
