# Teste local sem acesso à rede. Execute da raiz do repositório.
source("data-raw/cempre_simbologia.R")
base <- tibble::tibble(
  nivel = "municipio", cod_ibge = c("2100105", "2104651"),
  ano = 2008L, tabela = 6449L, registro_com_valor = TRUE,
  cempre_n_empresas_organizacoes = c(10, 20),
  cempre_n_ocupados = c(15, 30),
  cempre_n_ocupados_assalariados = c(NA_real_, NA_real_),
  cempre_salarios_remuneracoes = c(NA_real_, NA_real_)
)
bruto <- data.frame(
  `Município (Código)` = rep(base$cod_ibge, each = 2),
  `Ano (Código)` = 2008L,
  `Variável (Código)` = rep(c(708, 662), 2),
  Valor = c("-", "X", "...", "-"),
  check.names = FALSE
)
resultado <- reconciliar_zeros_cempre(base, function(...) bruto)
stopifnot(resultado$corrigidos == 2L,
          identical(resultado$base$cempre_n_ocupados_assalariados, c(0, NA_real_)),
          identical(resultado$base$cempre_salarios_remuneracoes, c(NA_real_, 0)),
          identical(resultado$base$cempre_n_ocupados, base$cempre_n_ocupados))
repetido <- reconciliar_zeros_cempre(resultado$base, function(...) bruto)
stopifnot(repetido$corrigidos == 0L, identical(repetido$base, resultado$base))
bruto$Valor[1] <- "123"
stopifnot(inherits(try(reconciliar_zeros_cempre(base, function(...) bruto), silent = TRUE),
                   "try-error"))
message("Testes de simbologia CEMPRE concluídos.")
