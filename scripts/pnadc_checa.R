# scripts/pnadc_checa.R
#
# Checagem de atualizacao da PNADC (item 2 da skill limpeza_bases), SEM baixar os microdados.
#
# Le a lista de arquivos do FTP do IBGE (nome + data/tamanho que o indice mostra) e compara
# com a "assinatura" salva no repositorio (data/ibge_pnadc_fonte.csv), gravada na ultima
# atualizacao. Se for igual: nada mudou, o workflow para. Se for diferente (trimestre novo ou
# arquivo republicado): baixa tudo de novo, porque o deflator e revisado retroativamente.
#
# Saidas: $GITHUB_OUTPUT  mudou=true|false
#         fonte_nova/ibge_pnadc_fonte.csv  (a assinatura atual; o job final a grava em data/)
#
# Variaveis: PNADC_FORCAR=true (ignora a comparacao), PNADC_ANOS (so para teste).

source("scripts/pnadc_ftp.R")

caminho_salvo <- "data/ibge_pnadc_fonte.csv"
forcar <- tolower(Sys.getenv("PNADC_FORCAR", "false")) %in% c("true", "1", "sim")

partes <- list()
for (ano in anos_pnadc()) {
  lista <- lista_ftp_ano(ano)
  if (is.null(lista)) stop("O FTP do IBGE nao respondeu para o ano ", ano, ". Checagem interrompida.")
  partes[[length(partes) + 1]] <- lista
}
atual <- do.call(rbind, partes)
if (is.null(atual) || nrow(atual) == 0) stop("Nenhum arquivo da PNADC encontrado no FTP do IBGE.")
atual <- atual[order(atual$ano, atual$tri, atual$arquivo), c("ano", "tri", "arquivo", "detalhe")]
rownames(atual) <- NULL

dir.create("fonte_nova", showWarnings = FALSE)
utils::write.csv(atual, "fonte_nova/ibge_pnadc_fonte.csv", row.names = FALSE, fileEncoding = "UTF-8")

ult <- atual[nrow(atual), ]
message("Fonte: ", nrow(atual), " arquivos; ultimo = ", ult$ano, "-T", ult$tri, " (", ult$arquivo, ")")

mudou <- TRUE
motivo <- ""
if (forcar) {
  motivo <- "atualizacao forcada"
} else if (!file.exists(caminho_salvo)) {
  motivo <- "nao ha assinatura salva (primeira vez)"
} else {
  salvo <- utils::read.csv(caminho_salvo, stringsAsFactors = FALSE, encoding = "UTF-8")
  chave <- function(d) paste(d$ano, d$tri, d$arquivo, d$detalhe, sep = "|")
  novos <- setdiff(chave(atual), chave(salvo))
  sumiram <- setdiff(chave(salvo), chave(atual))
  if (length(novos) == 0 && length(sumiram) == 0) {
    mudou <- FALSE
    motivo <- "o FTP esta igual a ultima atualizacao"
  } else {
    motivo <- paste0(length(novos), " arquivo(s) novo(s) ou alterado(s), ", length(sumiram), " removido(s) (ex.: ",
                     if (length(novos) > 0) novos[1] else sumiram[1], ")")
  }
}
message(if (mudou) "MUDOU: " else "SEM MUDANCA: ", motivo)

saida <- Sys.getenv("GITHUB_OUTPUT", "")
if (nzchar(saida)) cat("mudou=", tolower(as.character(mudou)), "\n", sep = "", file = saida, append = TRUE)
