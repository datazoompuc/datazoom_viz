############################################################
#### CEMPRE municipal: série histórica anterior à quebra de 2022
#### Gera data/cempre_municipality_dza.rds, uma linha por município-ano.
#### Fonte: SIDRA/IBGE, tabela 6449, CNAE 2.0 = Total (117897).
#### Variáveis: 2585, 707, 708 e 662.
#### Chave: cod_ibge × ano.
#### Valores de salários permanecem em mil reais, como publicados pelo IBGE.
#### A série desta base termina em 2021; não misturar com 2022+.
############################################################

# Execute da raiz de datazoom_viz:
#   source("data-raw/cempre_municipality.R")

pacote <- "datazoom.amazonia"
if (!requireNamespace(pacote, quietly = TRUE)) {
  stop("Instale o pacote necessário: remotes::install_github(\"datazoompuc/datazoom.amazonia\").",
       call. = FALSE)
}
if (!requireNamespace("jsonlite", quietly = TRUE)) {
  stop("Instale a dependência necessária: install.packages(\"jsonlite\").",
       call. = FALSE)
}
if (!dir.exists("data")) {
  stop("Pasta 'data/' não encontrada em ", getwd(),
       ". Rode o script a partir da raiz do repositório.", call. = FALSE)
}

ns <- asNamespace(pacote)
objetos_necessarios <- c("dataset_meta", "parse_years")
faltando <- objetos_necessarios[!vapply(
  objetos_necessarios, exists, logical(1), envir = ns, inherits = FALSE
)]
if (length(faltando)) {
  stop("O datazoom.amazonia instalado não tem: ", paste(faltando, collapse = ", "),
       ". Atualize com remotes::install_github(\"datazoompuc/datazoom.amazonia\").",
       call. = FALSE)
}

# Parâmetros
ano_inicial <- 2006L
ano_final_manual <- 2021L # confirmado diretamente na série encerrada do SIDRA, tabela 6449
forcar_atualizacao <- FALSE # TRUE baixa e reprocessa todos os anos 2006–2021
arquivo_saida <- "data/cempre_municipality_dza.rds"
codigo_tabela <- 6449L
codigo_classificacao <- 12762L
categoria_total <- 117897L
variaveis <- c(
  "2585" = "cempre_n_empresas_organizacoes",
  "707" = "cempre_n_ocupados",
  "708" = "cempre_n_ocupados_assalariados",
  "662" = "cempre_salarios_remuneracoes"
)
variaveis_saida <- unname(variaveis)
url_api <- "https://apisidra.ibge.gov.br/values"
options(timeout = max(300, getOption("timeout")))

# O manifest atualmente instalado informa 2006–2020 para CEMPRE. A tabela 6449
# do SIDRA foi consultada diretamente e informa 2006–2021; o ano 2021 é incluído
# abaixo como exceção explícita até o manifest do pacote ser atualizado.
anos_manifest <- datazoom.amazonia:::parse_years(
  datazoom.amazonia:::dataset_meta("cempre", "cempre", "available_time")
)
anos_manifest <- sort(unique(as.integer(anos_manifest)))
anos <- sort(unique(c(
  anos_manifest[anos_manifest >= ano_inicial & anos_manifest < ano_final_manual],
  ano_final_manual
)))
if (!length(anos) || min(anos) != ano_inicial || max(anos) != ano_final_manual) {
  stop("O manifest do pacote não cobre o início esperado da série. Anos informados: ",
       paste(anos_manifest, collapse = ", "), call. = FALSE)
}
if (any(diff(anos) != 1L)) {
  stop("A série do manifest contém lacunas: ", paste(anos, collapse = ", "),
       ". Revise a cobertura antes de atualizar.", call. = FALSE)
}
message("CEMPRE/SIDRA: anos planejados ", min(anos), "–", max(anos),
        " (série antiga; quebra de 2022 excluída).")
if (!(ano_final_manual %in% anos_manifest)) {
  message("Exceção ao manifest: 2021 foi confirmado na tabela 6449 do SIDRA; ",
          "o pacote instalado ainda lista até 2020.")
}

# Auxiliares de robustez -------------------------------------------------------

com_tentativas <- function(f, rotulo, tentativas = 3L) {
  for (i in seq_len(tentativas)) {
    resultado <- tryCatch(f(), error = function(e) {
      message(rotulo, ": tentativa ", i, " de ", tentativas, " falhou: ",
              conditionMessage(e))
      NULL
    })
    if (!is.null(resultado)) return(resultado)
    if (i < tentativas) Sys.sleep(5 * 2^(i - 1L))
  }
  stop(rotulo, ": falhou após ", tentativas,
       " tentativas; nenhum arquivo de produção foi alterado.", call. = FALSE)
}

pasta_cache <- file.path(tempdir(), "cempre_sidra_6449")
dir.create(pasta_cache, recursive = TRUE, showWarnings = FALSE)

ler_sidra <- function(arquivo) {
  linhas <- readLines(arquivo, warn = FALSE, encoding = "UTF-8")
  if (!length(linhas)) stop("Resposta SIDRA vazia.", call. = FALSE)
  bruto <- jsonlite::fromJSON(paste(linhas, collapse = "\n"), simplifyVector = TRUE)
  if (!is.data.frame(bruto) || nrow(bruto) < 2L) {
    stop("Resposta SIDRA sem observações (tabela/ano indisponível).", call. = FALSE)
  }
  d <- bruto[-1L, , drop = FALSE] # a primeira linha JSON contém os nomes dos campos
  campos <- c("D1C", "D2C", "D3C", "V")
  if (!all(campos %in% names(d))) {
    stop("Formato inesperado na resposta SIDRA. Campos: ",
         paste(names(d), collapse = ", "), call. = FALSE)
  }
  d$D1C <- as.character(d$D1C)
  d$D2C <- as.character(d$D2C)
  d$D3C <- as.integer(as.character(d$D3C))
  valor_txt <- trimws(as.character(d$V))
  ausentes <- c("", "..", "...", "-", "X")
  d$valor <- suppressWarnings(as.numeric(ifelse(valor_txt %in% ausentes, NA, valor_txt)))
  conversao_invalida <- is.na(d$valor) & !valor_txt %in% ausentes
  if (any(conversao_invalida)) {
    stop("Valor SIDRA não reconhecido: ",
         paste(utils::head(unique(valor_txt[conversao_invalida]), 5L), collapse = ", "),
         call. = FALSE)
  }
  d
}

baixar_sidra <- function(url, arquivo_cache, validar, rotulo) {
  if (file.exists(arquivo_cache)) {
    cache_ok <- tryCatch(validar(ler_sidra(arquivo_cache)), error = function(e) FALSE)
    if (isTRUE(cache_ok)) return(ler_sidra(arquivo_cache))
    unlink(arquivo_cache)
  }
  com_tentativas(function() {
    parcial <- paste0(arquivo_cache, ".part")
    unlink(parcial)
    on.exit(unlink(parcial), add = TRUE)
    status <- utils::download.file(
      url = url, destfile = parcial, method = "libcurl", mode = "wb", quiet = TRUE
    )
    if (!identical(status, 0L) || !file.exists(parcial) || file.info(parcial)$size == 0) {
      unlink(parcial)
      stop("download incompleto (status ", status, ").")
    }
    d <- ler_sidra(parcial)
    if (!isTRUE(validar(d))) {
      unlink(parcial)
      stop("a validação da resposta falhou; arquivo temporário descartado.")
    }
    if (!file.rename(parcial, arquivo_cache)) {
      unlink(parcial)
      stop("não foi possível guardar a resposta validada no cache temporário.")
    }
    d
  }, rotulo)
}

url_sidra <- function(nivel, variaveis_id, periodo) {
  paste0(url_api, "/t/", codigo_tabela,
         "/n", nivel, "/all/v/", paste(variaveis_id, collapse = ","),
         "/p/", periodo, "/c", codigo_classificacao, "/", categoria_total)
}

montar_ano <- function(d, ano, codigos_esperados) {
  d <- d[d$D3C == ano, , drop = FALSE]
  if (nrow(d) != length(codigos_esperados) * length(variaveis)) {
    stop("SIDRA ", ano, ": quantidade inesperada de registros (", nrow(d), ").",
         call. = FALSE)
  }
  codigos <- sort(unique(d$D1C))
  if (!identical(codigos, codigos_esperados)) {
    stop("SIDRA ", ano, ": códigos municipais diferentes da base existente.",
         call. = FALSE)
  }
  saida <- data.frame(cod_ibge = codigos, ano = as.integer(ano), stringsAsFactors = FALSE)
  for (id in names(variaveis)) {
    v <- d[d$D2C == id, c("D1C", "valor"), drop = FALSE]
    if (nrow(v) != length(codigos) || anyDuplicated(v$D1C)) {
      stop("SIDRA ", ano, ": cobertura ou unicidade inválida para a variável ", id,
           ".", call. = FALSE)
    }
    saida[[variaveis[[id]]]] <- v$valor[match(codigos, v$D1C)]
  }
  saida <- saida[c("cod_ibge", "ano", variaveis_saida)]
  if (any(!grepl("^[0-9]{7}$", saida$cod_ibge))) {
    stop("SIDRA ", ano, ": código municipal fora do padrão IBGE de 7 dígitos.",
         call. = FALSE)
  }
  saida
}

# A base antiga é necessária para preservar compatibilidade e conferir a chave.
if (!file.exists(arquivo_saida)) {
  stop("Base central não encontrada: ", arquivo_saida,
       ". Este atualizador preserva os anos já publicados e não cria uma base vazia.",
       call. = FALSE)
}
base_antiga <- readRDS(arquivo_saida)
colunas_esperadas <- c("cod_ibge", "ano", variaveis_saida)
if (!all(colunas_esperadas %in% names(base_antiga))) {
  stop("A base central não tem o esquema esperado: ",
       paste(setdiff(colunas_esperadas, names(base_antiga)), collapse = ", "),
       call. = FALSE)
}
if (!setequal(names(base_antiga), colunas_esperadas)) {
  stop("A base central tem colunas inesperadas: ",
       paste(setdiff(names(base_antiga), colunas_esperadas), collapse = ", "),
       ". Nenhuma coluna será descartada automaticamente.", call. = FALSE)
}
base_antiga <- base_antiga[colunas_esperadas]
base_antiga$cod_ibge <- as.character(base_antiga$cod_ibge)
base_antiga$ano <- as.integer(base_antiga$ano)
if (anyNA(base_antiga$cod_ibge) || anyNA(base_antiga$ano) ||
    !all(vapply(base_antiga[variaveis_saida], is.numeric, logical(1)))) {
  stop("A base central tem código/ano ausente ou indicadores não numéricos.",
       call. = FALSE)
}
if (anyDuplicated(base_antiga[c("cod_ibge", "ano")])) {
  stop("A base central tem chave cod_ibge × ano duplicada.", call. = FALSE)
}
anos_antigos <- sort(unique(base_antiga$ano))
if (any(!anos_antigos %in% anos)) {
  stop("A base contém anos fora do escopo 2006–2021: ",
       paste(setdiff(anos_antigos, anos), collapse = ", "),
       ". Não descartei esses dados; trate a série separadamente.", call. = FALSE)
}
codigos_esperados <- sort(unique(base_antiga$cod_ibge))
if (length(codigos_esperados) < 5500L || any(!grepl("^[0-9]{7}$", codigos_esperados))) {
  stop("Cobertura de códigos municipais inválida na base central.", call. = FALSE)
}
for (a in anos_antigos) {
  if (sum(base_antiga$ano == a) != length(codigos_esperados)) {
    stop("Base central incompleta em ", a, ": esperados ", length(codigos_esperados),
         " municípios.", call. = FALSE)
  }
}

# Consulta pequena à tabela completa estadual: detecta UF/ano ausente ou revisão
# grande antes de decidir preservar anos antigos. A tolerância de 1% acomoda
# diferenças pequenas entre soma municipal e total publicado pela UF; desvios
# maiores interrompem o processo, sem sobrescrever a base.
arquivo_estados <- file.path(pasta_cache, "totais_estaduais.json")
estados <- baixar_sidra(
  url_sidra("3", names(variaveis), "all"), arquivo_estados,
  validar = function(d) {
    anos_api <- sort(unique(d$D3C))
    cobertura_uf <- vapply(anos_api, function(a) {
      linha <- d[d$D3C == a, , drop = FALSE]
      length(unique(linha$D1C)) == 27L &&
        setequal(unique(linha$D2C), names(variaveis)) &&
        nrow(linha) == 27L * length(variaveis)
    }, logical(1))
    length(anos_api) > 0L &&
      setequal(unique(d$D2C), names(variaveis)) &&
      !anyDuplicated(d[c("D1C", "D2C", "D3C")]) &&
      all(cobertura_uf)
  },
  rotulo = "totais estaduais SIDRA/tabela 6449"
)
anos_api <- sort(unique(estados$D3C))
if (!all(anos %in% anos_api)) {
  stop("A tabela 6449 não retornou todos os anos planejados. SIDRA: ",
       paste(anos_api, collapse = ", "), "; planejados: ", paste(anos, collapse = ", "),
       call. = FALSE)
}

somar_municipios <- function(d) {
  grupos <- split(d, interaction(substr(d$cod_ibge, 1L, 2L), d$ano, drop = TRUE))
  do.call(rbind, lapply(grupos, function(g) {
    linha <- data.frame(cod_uf = substr(g$cod_ibge[1L], 1L, 2L),
                        ano = g$ano[1L], stringsAsFactors = FALSE)
    for (col in variaveis_saida) linha[[col]] <- sum(g[[col]], na.rm = TRUE)
    linha
  }))
}

conferir_somas <- function(municipios, estados_sidra, anos_conferir, tolerancia = 0.01) {
  mun <- somar_municipios(municipios[municipios$ano %in% anos_conferir, , drop = FALSE])
  est <- estados_sidra[estados_sidra$D3C %in% anos_conferir, , drop = FALSE]
  nomes_uf <- sort(unique(est$D1C))
  if (length(nomes_uf) != 27L) stop("SIDRA não retornou as 27 UFs.", call. = FALSE)
  problemas <- character()
  avisos <- character()
  for (id in names(variaveis)) {
    col <- variaveis[[id]]
    fonte <- est[est$D2C == id, c("D1C", "D3C", "valor"), drop = FALSE]
    names(fonte) <- c("cod_uf", "ano", "total_sidra")
    fonte$cod_uf <- as.character(fonte$cod_uf)
    comparar <- merge(mun[c("cod_uf", "ano", col)], fonte,
                      by = c("cod_uf", "ano"), all = TRUE)
    rel <- abs(comparar[[col]] - comparar$total_sidra) /
      pmax(abs(comparar$total_sidra), 1)
    rel[is.na(rel) & comparar[[col]] == 0 & comparar$total_sidra == 0] <- 0
    if (anyNA(rel) || any(rel > tolerancia)) {
      ruins <- comparar[is.na(rel) | rel > tolerancia, c("cod_uf", "ano"), drop = FALSE]
      problemas <- c(problemas, paste0(col, ": ", paste0(ruins$cod_uf, "/", ruins$ano,
                                                         collapse = ", ")))
    } else if (any(rel > 1e-10)) {
      avisos <- c(avisos, sprintf("%s (máx. %.3f%%)", col, 100 * max(rel)))
    }
  }
  if (length(problemas)) {
    stop("Os totais municipais não fecham com o SIDRA dentro de 1%; possível revisão ou ",
         "download incompleto. Nenhum arquivo foi alterado. Detalhes: ",
         paste(problemas, collapse = "; "),
         ". Para reprocessar a série completa, ajuste forcar_atualizacao após investigar.",
         call. = FALSE)
  }
  if (length(avisos)) message("Pequenas diferenças de agregação dentro da tolerância: ",
                              paste(avisos, collapse = "; "))
  invisible(TRUE)
}

if (forcar_atualizacao) {
  message("Reprocessamento completo ativado; a base será substituída somente após validação de todos os anos.")
} else {
  conferir_somas(base_antiga, estados, anos_antigos)
}

anos_baixar <- if (forcar_atualizacao) anos else setdiff(anos, anos_antigos)
if (!length(anos_baixar)) {
  message("Base já cobre todos os anos planejados (", min(anos), "–", max(anos),
          "); nenhuma alteração necessária.")
} else {
  novos <- vector("list", length(anos_baixar))
  names(novos) <- as.character(anos_baixar)
  for (a in anos_baixar) {
    message("Baixando CEMPRE municipal ", a, "...")
    cache_json <- file.path(pasta_cache, paste0("municipios_", a, ".json"))
    bruto <- baixar_sidra(
      url_sidra("6", names(variaveis), as.character(a)), cache_json,
      validar = function(d) {
        nrow(d) == length(codigos_esperados) * length(variaveis) &&
          identical(sort(unique(d$D1C)), codigos_esperados) &&
          setequal(unique(d$D2C), names(variaveis)) &&
          all(d$D3C == a) &&
          !anyDuplicated(d[c("D1C", "D2C", "D3C")])
      },
      rotulo = paste0("municípios SIDRA/tabela 6449/", a)
    )
    novos[[as.character(a)]] <- montar_ano(bruto, a, codigos_esperados)
  }

  dados_novos <- do.call(rbind, novos)
  conferir_somas(dados_novos, estados, anos_baixar)

  if (forcar_atualizacao) {
    base_final <- dados_novos
  } else {
    base_final <- rbind(base_antiga, dados_novos)
  }
  base_final <- base_final[order(base_final$cod_ibge, base_final$ano), colunas_esperadas]
  rownames(base_final) <- NULL
  if (anyDuplicated(base_final[c("cod_ibge", "ano")])) {
    stop("A base resultante teria chave duplicada; arquivo de produção preservado.",
         call. = FALSE)
  }
  anos_finais <- sort(unique(base_final$ano))
  if (!identical(anos_finais, anos)) {
    stop("Anos finais inesperados. Esperados: ", paste(anos, collapse = ", "),
         "; obtidos: ", paste(anos_finais, collapse = ", "),
         ". Arquivo de produção preservado.", call. = FALSE)
  }
  if (nrow(base_final) != length(codigos_esperados) * length(anos)) {
    stop("Contagem final município-ano inesperada; arquivo de produção preservado.",
         call. = FALSE)
  }

  temporario <- tempfile(pattern = ".cempre-", tmpdir = "data", fileext = ".rds")
  backup <- paste0(temporario, ".backup")
  saveRDS(base_final, temporario)
  validacao <- readRDS(temporario)
  if (!identical(names(validacao), colunas_esperadas) ||
      nrow(validacao) != nrow(base_final) ||
      anyDuplicated(validacao[c("cod_ibge", "ano")])) {
    unlink(temporario)
    stop("A validação do RDS temporário falhou; base original preservada.",
         call. = FALSE)
  }
  if (!file.rename(arquivo_saida, backup)) {
    unlink(temporario)
    stop("Não consegui guardar a base anterior para substituição segura.", call. = FALSE)
  }
  if (!file.rename(temporario, arquivo_saida)) {
    restaurou <- file.rename(backup, arquivo_saida)
    unlink(temporario)
    stop(if (restaurou) "Não consegui instalar o RDS novo; a base anterior foi restaurada."
         else paste("Não consegui instalar o RDS nem restaurar automaticamente; backup em", backup),
         call. = FALSE)
  }
  unlink(backup)
  message(sprintf("Base CEMPRE atualizada: %s linhas; %d municípios; anos %d–%d; %.1f MB.",
                  nrow(base_final), length(codigos_esperados), min(anos_finais),
                  max(anos_finais), file.info(arquivo_saida)$size / 1e6))
}
