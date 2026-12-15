############################################################
#### Teste do data-raw/cambio.R, sem rede.
####
#### Rodar da raiz do repositório:  Rscript data-raw/testa_cambio.R
#### Sai com status 1 se algum cenário não der o resultado esperado.
####
#### Como funciona: o script de produção é carregado dentro de um ambiente
#### onde `busca_http` devolve uma série SINTÉTICA em vez de chamar a API do
#### Banco Central, e onde `Sys.Date`, `saveRDS` e `quit` também são trocados.
#### Isso permite exercitar o que a rede não deixa provocar de propósito:
#### começo de janeiro, bloco truncado no meio da série e erro de servidor.
####
#### Os dois cenários que vieram de achados de revisão:
####   - "bloco truncado no meio" (achado 9): um ano passado cortado se
####     disfarçava de parcial e escapava das duas conferências;
####   - "começo de janeiro" (achado 10): o intervalo vazio do ano corrente
####     devolve HTTP 404 e derrubava o script até a primeira PTAX do ano.
############################################################

library(dplyr)
library(jsonlite)

stopifnot(basename(getwd()) == "datazoom_viz")

SCRIPT <- Sys.getenv("CAMBIO_SCRIPT", "data-raw/cambio.R")

# Dias úteis entre duas datas, que é a cara de uma série de PTAX. Feriado não
# entra na conta: o que se testa aqui é a forma da série, não o calendário.
uteis <- function(de, ate) {
  d <- seq(as.Date(de), as.Date(ate), by = "day")
  d[!format(d, "%u") %in% c("6", "7")]
}

# Uma cotação qualquer que passa pela faixa plausível do script (0,5 a 12).
serie_de <- function(dias) tibble(data = dias, cambio = 5 + seq_along(dias) / 1e5)

resposta <- function(d) {
  if (nrow(d) == 0) {
    return(list(status_code = 404L,
                content = charToRaw('{"erro":{"statusCode":404}}')))
  }
  corpo <- toJSON(data.frame(data = format(d$data, "%d/%m/%Y"),
                             valor = sprintf("%.4f", d$cambio)))
  list(status_code = 200L, content = charToRaw(as.character(corpo)))
}

# Roda o script de produção com a fonte trocada. Devolve o que ele teria
# gravado, a saída que ele imprimiu, e o erro, se parou.
roda <- function(serie, hoje, salva = NULL, status = 200L) {
  e <- new.env(parent = globalenv())
  e$gravado <- NULL
  cache <- file.path(tempdir(), paste0("teste_", as.integer(runif(1, 1, 1e9))))
  dir.create(cache, showWarnings = FALSE)

  e$busca_http <- function(url) {
    if (status != 200L) {
      return(list(status_code = status, content = charToRaw("erro")))
    }
    de <- as.integer(sub(".*dataInicial=01/01/(\\d{4}).*", "\\1", url))
    ate <- as.integer(sub(".*dataFinal=31/12/(\\d{4}).*", "\\1", url))
    anos <- as.integer(format(serie$data, "%Y"))
    resposta(serie[anos >= de & anos <= ate, ])
  }
  e$Sys.Date <- function() as.Date(hoje)
  e$Sys.sleep <- function(...) invisible(NULL)
  e$tempdir <- function() cache
  # Só a gravação da BASE é interceptada. O cache de blocos também usa
  # saveRDS, e capturar os dois fazia `gravado` guardar o último bloco
  # baixado: um cenário que parava antes de gravar parecia ter gravado.
  e$saveRDS <- function(object, file, ...) {
    if (identical(file, "data/cambio_anual.rds")) {
      e$gravado <- object
      invisible(NULL)
    } else {
      base::saveRDS(object, file, ...)
    }
  }
  e$file.size <- function(...) 1024
  e$quit <- function(...) stop("QUIT", call. = FALSE)
  e$file.exists <- function(f) {
    if (identical(f, "data/cambio_anual.rds")) !is.null(salva) else base::file.exists(f)
  }
  e$readRDS <- function(f) {
    if (identical(f, "data/cambio_anual.rds")) salva else base::readRDS(f)
  }

  saida <- character(0)
  erro <- NULL
  con <- textConnection("saida", "w", local = TRUE)
  sink(con, type = "output")
  sink(con, type = "message")
  tryCatch(source(SCRIPT, local = e),
           error = function(x) erro <<- conditionMessage(x))
  sink(type = "message")
  sink(type = "output")
  close(con)
  list(gravado = e$gravado, saida = paste(saida, collapse = "\n"), erro = erro)
}

## Cenários #################################################

`%||%` <- function(a, b) if (is.null(a)) b else a

falhas <- character(0)
checa <- function(nome, ok, detalhe = "") {
  if (is.null(detalhe) || length(detalhe) == 0) detalhe <- "(vazio)"
  detalhe <- paste(as.character(detalhe), collapse = ", ")
  cat(sprintf("  %s %s%s\n", if (isTRUE(ok)) "ok " else "FALHA", nome,
              if (isTRUE(ok) || detalhe == "") "" else paste0(": ", detalhe)))
  if (!isTRUE(ok)) falhas <<- c(falhas, nome)
}

completa <- serie_de(uteis("1997-01-01", "2026-12-04"))

cat("1) série completa, 8 de dezembro: grava e marca só o ano corrente como parcial\n")
r <- roda(completa, "2026-12-08")
checa("não parou", is.null(r$erro), r$erro)
if (!is.null(r$gravado)) {
  g <- r$gravado
  checa("30 anos", nrow(g) == 30, nrow(g))
  checa("só 2026 é parcial", identical(g$ano[g$ano_parcial], 2026L),
        paste(g$ano[g$ano_parcial], collapse = ", "))
  checa("faixa plausível", all(g$cambio_medio > 4 & g$cambio_medio < 6))
}

# O recorte deste cenário é estreito de propósito, e é o que o achado 9
# descreve: um ano PASSADO que acaba no meio, com o ano seguinte presente.
#
# Buraco mais largo não chega aqui: se 2011 inteiro faltasse, a conferência de
# "anos sem cotação nenhuma" pegaria antes. O que escapava era exatamente
# isto, porque a data de fim ligava `ano_parcial` e a conferência de pregões
# ralos pula os parciais. Resultado com o código antigo: média de meio ano de
# 2025 gravada em silêncio, marcada como parcial.
cat("2) ACHADO 9: 2025 cortado em 30/06, com 2026 presente\n")
cortada <- completa %>%
  filter(!(data > as.Date("2025-06-30") & data <= as.Date("2025-12-31")))
r <- roda(cortada, "2026-12-08")
checa("parou", !is.null(r$erro), "gravou sem reclamar")
checa("disse que é truncado", grepl("truncado", r$erro %||% ""), r$erro)
checa("nomeou 2025", grepl("2025", r$erro %||% ""), r$erro)
checa("não gravou", is.null(r$gravado))

cat("3) ACHADO 10: 5 de janeiro, ano corrente sem nenhum pregão\n")
virada <- serie_de(uteis("1997-01-01", "2026-12-30"))
r <- roda(virada, "2027-01-05")
checa("não parou", is.null(r$erro), r$erro)
if (!is.null(r$gravado)) {
  g <- r$gravado
  checa("vai até 2026", max(g$ano) == 2026, max(g$ano))
  checa("nenhum ano parcial", !any(g$ano_parcial),
        paste(g$ano[g$ano_parcial], collapse = ", "))
}

cat("4) ACHADO 10: a checagem de atualização recua para dezembro do ano anterior\n")
salva_igual <- roda(virada, "2026-12-31")$gravado
r <- roda(virada, "2027-01-05", salva = salva_igual)
# O dublê de `quit` levanta "QUIT", então sair limpo chega aqui como esse erro
# e qualquer outro texto é falha de verdade.
checa("saiu limpo, sem erro", identical(r$erro, "QUIT"), r$erro)
checa("disse que não há novidade", grepl("Sem novidade", r$saida), r$saida)
checa("não gravou de novo", is.null(r$gravado))

cat("5) a novidade de fim de dezembro é percebida mesmo em janeiro\n")
salva_atrasada <- roda(serie_de(uteis("1997-01-01", "2026-12-15")), "2026-12-16")$gravado
r <- roda(virada, "2027-01-05", salva = salva_atrasada)
checa("não disse 'sem novidade'", !grepl("Sem novidade", r$saida))
checa("gravou", !is.null(r$gravado))
if (!is.null(r$gravado)) {
  checa("2026 agora vai até 30/12",
        r$gravado$ultimo_dia[r$gravado$ano == 2026] == as.Date("2026-12-30"))
}

cat("6) ano corrente vazio em FEVEREIRO não é janeiro: tem que parar\n")
r <- roda(virada, "2027-02-10")
checa("parou", !is.null(r$erro), "gravou sem reclamar")
checa("falou do SGS fora do ar", grepl("não tem nenhum pregão", r$erro %||% ""), r$erro)

cat("7) erro de servidor continua sendo erro\n")
r <- roda(completa, "2026-12-08", status = 500L)
checa("parou", !is.null(r$erro), "gravou sem reclamar")
checa("disse o status", grepl("500", r$erro %||% ""), r$erro)

cat("\n")
if (length(falhas)) {
  cat(sprintf("::error::%d checagem(ns) falharam: %s\n",
              length(falhas), paste(falhas, collapse = "; ")))
  quit(status = 1)
}
cat("TUDO OK\n")
