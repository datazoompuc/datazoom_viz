# scripts/pnadc_matriz.R
#
# Monta a lista de jobs do workflow "Atualiza PNADC": um job por ano, com os
# trimestres que JA existem no FTP do IBGE.
# Variavel de ambiente opcional PNADC_ANOS (ex. "2024" ou "2023 2024") para
# testar so com alguns anos. Em branco = de 2012 ate o ano atual.
#
# Escreve em $GITHUB_OUTPUT uma linha:  matriz={"include":[{"ano":2012,"tris":"1,2,3,4"}, ...]}

source("scripts/pnadc_ftp.R")

itens <- character(0)
for (ano in anos_pnadc()) {
  lista <- lista_ftp_ano(ano)
  if (is.null(lista)) stop("O FTP do IBGE nao respondeu para o ano ", ano, ". Nada foi montado.")
  tris <- sort(unique(lista$tri))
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
