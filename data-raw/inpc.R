############################################################
#### INPC: índice de preços para corrigir salários (IBGE)
#### Gera, em ./data/, a base inpc.rds: o número-índice mensal do INPC (base:
#### dezembro de 1993 = 100), de janeiro de 1995 até o último mês publicado.
#### Serve para levar valores em R$ de anos diferentes a R$ de um mesmo ano.
####
#### Por que o INPC, e não o IPCA: o INPC é o índice que o IBGE calcula para
#### corrigir o poder de compra dos salários (famílias com rendimento de 1 a 5
#### salários mínimos, cuja pessoa de referência é assalariada). É o do reajuste
#### do salário mínimo e das negociações salariais. O IPCA, mais amplo (1 a 40
#### salários mínimos), é o da meta de inflação. Para deflacionar salários, INPC.
#### Para usar o IPCA: tabela 1737, variável 2266 (mesma base, dez/1993 = 100),
#### e outro arquivo de saída.
####
#### Fonte: IBGE, Sistema Nacional de Índices de Preços ao Consumidor, tabela
#### 1736 do SIDRA, variável 2289, nível Brasil. O datazoom.amazonia não tem
#### função para índice de preços, então o script lê direto a API de agregados do
#### IBGE (servicodados.ibge.gov.br/api/v3), a mesma que
#### data-raw/epe_energia_sistemas_isolados.R já usa para o IPCA. Ela não passa
#### pela página do SIDRA bloqueada pelo Cloudflare.
####
#### Checagem de atualização:
####   1. lê na API a lista de meses publicados;
####   2. baixa o número-índice de todos os meses desde ano_inicial (a série
####      inteira cabe em quatro consultas, uma por década);
####   3. compara com a base salva. Se for idêntica, não há mês novo nem revisão,
####      e o script para aí, sem tocar em data/inpc.rds.
####   Para regravar mesmo sem diferença, use forcar_atualizacao <- TRUE.
####
#### Para atualizar: rodar o script inteiro a partir da raiz do repositório.
####   setwd("~/datazoom_viz"); source("data-raw/inpc.R")
####
#### Quem usa: web/_export/export_cempre_mapa.R, para mostrar os salários do
#### CEMPRE em R$ constantes.
####
#### Seções:
####   1. Download
####   2. Checagens
####   3. Comparação com a base salva e gravação
############################################################

library(dplyr)
library(jsonlite)

# Parâmetros
tabela_sidra       <- "1736"   # INPC - série histórica com número-índice
variavel_sidra     <- "2289"   # INPC - número-índice (base: dezembro de 1993 = 100)
ano_inicial        <- 1995     # primeiro ano inteiro depois do Plano Real (jul/1994)
forcar_atualizacao <- FALSE    # TRUE regrava a base mesmo sem dado novo
arquivo_saida      <- "data/inpc.rds"

api_agregados <- "https://servicodados.ibge.gov.br/api/v3/agregados"
options(timeout = max(120, getOption("timeout")))

# Os caminhos são relativos à raiz do repositório (datazoom_viz).
if (!dir.exists("data")) {
  stop("Pasta 'data/' não encontrada em ", getwd(),
       ". Rode setwd() para a raiz do repositório e tente de novo.")
}


# ================================================================
# FUNÇÕES AUXILIARES (mesmo esquema de data-raw/population.R)
# ================================================================

# Roda f() até dar certo, com uma pausa crescente entre as tentativas: a API do
# IBGE às vezes recusa ou corta uma consulta, e uma falha isolada não deve parar
# tudo.
com_tentativas <- function(f, rotulo, tentativas = 3) {
  for (i in seq_len(tentativas)) {
    resultado <- tryCatch(f(), error = function(e) {
      message(rotulo, ": tentativa ", i, " de ", tentativas, " falhou: ",
              conditionMessage(e))
      NULL
    })
    if (!is.null(resultado)) return(resultado)
    if (i < tentativas) Sys.sleep(10 * i)
  }
  stop(rotulo, ": não deu certo depois de ", tentativas, " tentativas.",
       call. = FALSE)
}

# Lê uma URL da API e devolve o JSON como lista, sem simplificar: a resposta
# fica com a mesma estrutura da documentação da API (variável > resultados >
# séries > série), e nada vira data.frame por acaso.
ler_api <- function(url, rotulo) {
  com_tentativas(function() fromJSON(url, simplifyVector = FALSE), rotulo)
}

# "199501" -> "jan/1995" (só para as mensagens).
mes_legivel <- function(periodo) {
  meses <- c("jan", "fev", "mar", "abr", "mai", "jun",
             "jul", "ago", "set", "out", "nov", "dez")
  paste0(meses[as.integer(substr(periodo, 5, 6))], "/", substr(periodo, 1, 4))
}

# Ano e mês -> "AAAAMM", o formato de período da API.
periodo_de <- function(ano, mes) sprintf("%04d%02d", as.integer(ano), as.integer(mes))

# Primeiro e último mês de um conjunto, para as mensagens: "jan/1995 a nov/2026".
faixa_de_meses <- function(periodos) {
  if (length(periodos) == 0) return("nenhum")
  periodos <- sort(periodos)
  paste0(length(periodos), " (", mes_legivel(periodos[1]), " a ",
         mes_legivel(periodos[length(periodos)]), ")")
}

# Os meses que a tabela tem publicados, em "AAAAMM", do mais antigo ao mais novo.
meses_publicados <- function() {
  resposta <- ler_api(paste0(api_agregados, "/", tabela_sidra, "/periodos"),
                      rotulo = "Lista de meses publicados")
  sort(vapply(resposta, function(p) as.character(p$id), character(1)))
}

# Número-índice de um lote de meses -> tibble(periodo, valor_texto).
# A API aceita vários períodos separados por "|" (aqui já codificado, %7C). Os
# lotes de 120 meses mantêm a URL em ~1.200 caracteres: o jsonlite só trata o
# texto como URL abaixo de 2.084, e acima disso tentaria lê-lo como JSON.
baixar_lote <- function(periodos) {
  url <- paste0(api_agregados, "/", tabela_sidra,
                "/periodos/", paste(periodos, collapse = "%7C"),
                "/variaveis/", variavel_sidra,
                "?localidades=N1[all]")
  resposta <- ler_api(url, rotulo = paste("INPC,", faixa_de_meses(periodos)))

  # Uma entrada por variável pedida (aqui, uma só). Conferir o nome evita gravar
  # outra coisa (a variação mensal, por exemplo) se o código da variável mudar.
  # Busca "ndice" e não "índice" para não depender da codificação do arquivo
  # no Windows.
  variavel <- resposta[[1]]
  nome <- as.character(variavel$variavel)
  if (as.character(variavel$id) != variavel_sidra ||
      !grepl("INPC", nome, fixed = TRUE) ||
      !grepl("ndice", nome, fixed = TRUE) ||
      !grepl("1993", nome, fixed = TRUE)) {
    stop("A variável ", variavel_sidra, " da tabela ", tabela_sidra,
         " não é mais o número-índice do INPC (base dez/1993): veio \"", nome,
         "\". Conferir os códigos no SIDRA.", call. = FALSE)
  }

  # A série vem como lista nomeada: período -> valor em texto ("6286.79").
  serie <- variavel$resultados[[1]]$series[[1]]$serie
  valores <- vapply(serie, function(x) {
    if (is.null(x)) NA_character_ else as.character(x)
  }, character(1))
  tibble::tibble(periodo = names(serie), valor_texto = unname(valores))
}

# Para de propósito se a série vier com qualquer defeito. O fator de deflação de
# um ano sai da média dos 12 meses, então um mês faltando ou mal lido estraga o
# ano inteiro sem erro nenhum.
checar_base <- function(d, periodos_pedidos) {
  recebidos <- periodo_de(d$ano, d$mes)
  if (anyDuplicated(recebidos)) {
    stop("Mês repetido na resposta da API.", call. = FALSE)
  }
  faltam <- setdiff(periodos_pedidos, recebidos)
  if (length(faltam) > 0) {
    stop("A API não devolveu ", length(faltam), " mês(es): ",
         paste(mes_legivel(faltam), collapse = ", "), call. = FALSE)
  }
  vazios <- recebidos[is.na(d$inpc)]
  if (length(vazios) > 0) {
    stop("Número-índice vazio ou não numérico em: ",
         paste(mes_legivel(vazios), collapse = ", "), call. = FALSE)
  }
  if (any(d$inpc <= 0)) {
    stop("Há número-índice zero ou negativo.", call. = FALSE)
  }

  # Meses consecutivos, sem buraco no meio (ano * 12 + mês sobe de 1 em 1).
  sequencia <- d$ano * 12 + d$mes
  if (any(diff(sequencia) != 1)) {
    stop("A série tem buraco ou está fora de ordem.", call. = FALSE)
  }

  # Variação mensal fora de -5% a +10% depois do Plano Real é erro de leitura
  # (separador decimal trocado, variável errada), não inflação: nenhum mês do
  # INPC desde 1995 chegou perto disso.
  variacao <- d$inpc[-1] / d$inpc[-nrow(d)] - 1
  estranhos <- which(variacao < -0.05 | variacao > 0.10)
  if (length(estranhos) > 0) {
    stop("Variação mensal implausível em: ",
         paste(mes_legivel(recebidos[estranhos + 1]), collapse = ", "),
         ". Conferir a leitura do número-índice.", call. = FALSE)
  }

  invisible(TRUE)
}

# Compara a base nova com a salva, mês a mês.
# Devolve list(iguais, perdeu_meses, resumo = texto para a mensagem).
comparar_com_salva <- function(novo, salvo) {
  if (is.null(salvo)) {
    return(list(iguais = FALSE, perdeu_meses = FALSE,
                resumo = "não há base salva ainda"))
  }
  if (!setequal(names(novo), names(salvo))) {
    return(list(iguais = FALSE, perdeu_meses = FALSE, resumo = paste0(
      "as colunas mudaram (salva: ", paste(names(salvo), collapse = ", "),
      " | nova: ", paste(names(novo), collapse = ", "), ")")))
  }

  juntas <- full_join(novo, salvo, by = c("ano", "mes"),
                      suffix = c("_novo", "_salvo"))
  novos    <- filter(juntas, is.na(inpc_salvo))
  sumiram  <- filter(juntas, is.na(inpc_novo))
  revistos <- filter(juntas, !is.na(inpc_novo), !is.na(inpc_salvo),
                     inpc_novo != inpc_salvo)

  list(
    iguais = nrow(novos) + nrow(sumiram) + nrow(revistos) == 0,
    perdeu_meses = nrow(sumiram) > 0,
    resumo = paste0(
      "meses novos: ", faixa_de_meses(periodo_de(novos$ano, novos$mes)),
      " | revistos: ", faixa_de_meses(periodo_de(revistos$ano, revistos$mes)),
      " | que sumiram: ", faixa_de_meses(periodo_de(sumiram$ano, sumiram$mes))
    )
  )
}


# ================================================================
# 1. DOWNLOAD
# ================================================================

publicados <- meses_publicados()
periodos   <- publicados[as.integer(substr(publicados, 1, 4)) >= ano_inicial]
if (length(periodos) == 0) {
  stop("A API não lista nenhum mês do INPC desde ", ano_inicial, ".", call. = FALSE)
}
message("INPC: meses publicados desde ", ano_inicial, ": ", faixa_de_meses(periodos))

# O INPC de um mês sai por volta do dia 10 do mês seguinte. Mais de três meses
# sem mês novo é sinal de que o IBGE mudou de tabela ou de variável.
ultimo <- periodos[length(periodos)]
hoje   <- Sys.Date()
atraso <- (as.integer(format(hoje, "%Y")) * 12 + as.integer(format(hoje, "%m"))) -
          (as.integer(substr(ultimo, 1, 4)) * 12 + as.integer(substr(ultimo, 5, 6)))
if (atraso > 3) {
  warning("O último INPC na tabela ", tabela_sidra, " é de ", mes_legivel(ultimo),
          ". Conferir se o IBGE passou a publicar em outra tabela.", call. = FALSE)
}

lotes <- split(periodos, ceiling(seq_along(periodos) / 120))
bruto <- bind_rows(lapply(lotes, baixar_lote))

inpc <- bruto %>%
  transmute(
    ano  = as.integer(substr(periodo, 1, 4)),
    mes  = as.integer(substr(periodo, 5, 6)),
    inpc = suppressWarnings(as.numeric(valor_texto))
  ) %>%
  arrange(ano, mes)


# ================================================================
# 2. CHECAGENS
# ================================================================

checar_base(inpc, periodos)


# ================================================================
# 3. COMPARAÇÃO COM A BASE SALVA E GRAVAÇÃO
# ================================================================

salvar_rds_atomico <- function(objeto, caminho) {
  pasta <- dirname(caminho)
  temporario <- tempfile(pattern = ".inpc-stage-", tmpdir = pasta)
  backup <- tempfile(pattern = ".inpc-backup-", tmpdir = pasta)
  on.exit(if (file.exists(temporario)) unlink(temporario), add = TRUE)
  saveRDS(objeto, temporario)
  if (!file.exists(caminho)) {
    if (!file.rename(temporario, caminho)) {
      stop("Não foi possível instalar a nova base em ", caminho, call. = FALSE)
    }
    return(invisible(caminho))
  }
  if (!file.rename(caminho, backup)) {
    stop("Não foi possível guardar a base anterior; nada foi substituído.",
         call. = FALSE)
  }
  if (!file.rename(temporario, caminho)) {
    restaurou <- file.rename(backup, caminho)
    stop(if (restaurou) "Falha ao instalar a nova base; a anterior foi restaurada."
         else paste("Falha ao instalar a nova base. Backup preservado em", backup),
         call. = FALSE)
  }
  unlink(backup)
  invisible(caminho)
}

base_salva <- if (file.exists(arquivo_saida)) readRDS(arquivo_saida) else NULL
comparacao <- comparar_com_salva(inpc, base_salva)
message("INPC - ", comparacao$resumo)

# Uma base nova com menos meses que a salva quase sempre é falha da API, não
# decisão: para aqui, a não ser com forcar_atualizacao.
if (comparacao$perdeu_meses && !forcar_atualizacao) {
  stop("A nova base perderia meses que a salva tem. Se for de propósito, rode ",
       "com forcar_atualizacao <- TRUE.", call. = FALSE)
}

if (comparacao$iguais && !forcar_atualizacao) {
  message("Nenhum mês novo: ", arquivo_saida, " continua atualizado.")
} else {
  salvar_rds_atomico(inpc, arquivo_saida)
  message("Base salva em ", arquivo_saida, ": ", nrow(inpc), " meses, de ",
          mes_legivel(periodo_de(inpc$ano[1], inpc$mes[1])), " a ",
          mes_legivel(ultimo), ".")
}

