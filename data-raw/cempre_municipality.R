############################################################
#### CEMPRE: empresas e emprego formal por município (IBGE / SIDRA)
#### Gera, em ./data/, a base cempre_municipality_dza.rds: número de empresas e
#### outras organizações, pessoal ocupado total e assalariado, e salários e
#### outras remunerações de cada município do Brasil, em todos os anos que o
#### IBGE publica (2006 em diante).
####
#### Fonte: IBGE, Estatísticas do Cadastro Central de Empresas (CEMPRE), via
#### datazoom.amazonia::load_cempre(). O pacote lê duas tabelas do SIDRA:
####   6449  2006-2021 (série encerrada pelo IBGE)
####   9418  2022 em diante
#### AS DUAS NÃO SÃO COMPARÁVEIS. No CEMPRE 2022 o IBGE mudou as fontes (eSocial)
#### e a forma de incorporar os CNPJ da Receita Federal, com quebra de série (Nota
#### técnica 01/2024): o número de empresas no Brasil vai de 5,75 milhões (2021)
#### a 9,43 milhões (2022). A coluna tabela_sidra diz de que série vem cada linha.
####
#### O que o CEMPRE mede: empresas e outras organizações FORMAIS ativas (com CNPJ),
#### inclusive órgãos públicos e entidades sem fins lucrativos; não inclui MEI nem
#### trabalho informal. Pessoal ocupado é o de 31 de dezembro (assalariados mais
#### sócios e proprietários). Salários são o total pago no ano, em R$ MIL.
####
#### O que mudou em relação ao script anterior (dez/2026, Issue #271):
####   - a base é refeita inteira, em vez de baixar só o ano seguinte ao último e
####     colar no fim: nenhum ano fica para trás e uma revisão do IBGE entra;
####   - os anos vêm do manifest do pacote (2006-2024 hoje), não de max(ano) + 1;
####   - checagens antes de gravar, e a lista de onde e por que há NA;
####   - sem devtools::install_github() a cada execução.
####
#### Por que há NA em alguns municípios e anos (são poucos, todos antes de 2013):
####   - o município ainda não existia: 6 foram instalados depois de 2006, entre
####     eles Mojuí dos Campos (PA, 2013, desmembrado de Santarém);
####   - o IBGE omitiu o valor ("X" no SIDRA) para não identificar empresas, em
####     municípios com pouquíssimas delas. O pacote transforma o "X" em NA.
#### O script lista os dois casos no fim, para conferência.
####
#### Checagem de atualização (antes do download, que é o lento): compara os anos
#### do manifest com os da base salva. Se forem os mesmos, o script para sem
#### baixar nada. Para refazer mesmo assim (por exemplo, se o IBGE revisar um ano
#### já publicado), use forcar_atualizacao <- TRUE.
####
#### Para atualizar: rodar o script inteiro a partir da raiz do repositório.
####   setwd("~/datazoom_viz"); source("data-raw/cempre_municipality.R")
#### Depois, regerar o mapa: ver web/_export/RUNBOOK_cempre.md.
####
#### Requer o datazoom.amazonia com o PR #386, "Update cempre" (tabela 9418):
####   remotes::install_github("datazoompuc/datazoom.amazonia")
####
#### Seções:
####   1. Checagem: o IBGE publicou algo novo?
####   2. Download municipal (só se houver novidade)
####   3. Checagens, diagnóstico dos NA e gravação
############################################################

library(datazoom.amazonia)
library(dplyr)

# Parâmetros
ano_inicial        <- 2006     # primeiro ano da tabela 6449
ano_final_manual   <- NULL     # use só para forçar um ano final diferente do manifest
forcar_atualizacao <- FALSE    # TRUE refaz a base mesmo sem ano novo
arquivo_saida      <- "data/cempre_municipality_dza.rds"

# Os caminhos são relativos à raiz do repositório (datazoom_viz).
if (!dir.exists("data")) {
  stop("Pasta 'data/' não encontrada em ", getwd(),
       ". Rode setwd() para a raiz do repositório e tente de novo.")
}

# Sem o PR #386 (Update cempre), load_cempre() só conhece a tabela 6449 e para
# em 2021. A checagem usa uma função interna que o PR criou.
if (!exists("cempre_table_for_year",
            envir = asNamespace("datazoom.amazonia"), inherits = FALSE)) {
  stop("O datazoom.amazonia instalado é anterior ao PR #386 (Update cempre): ",
       "load_cempre() não sabe baixar 2022 em diante (tabela 9418). Atualize com ",
       "remotes::install_github(\"datazoompuc/datazoom.amazonia\").",
       call. = FALSE)
}


# ================================================================
# FUNÇÕES AUXILIARES (mesmo esquema de data-raw/population.R)
# ================================================================

# Roda f() até dar certo, com uma pausa crescente entre as tentativas: o SIDRA
# às vezes recusa ou corta uma consulta, e uma falha isolada não deve parar tudo.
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

# c(2006:2010, 2012) -> "2006-2010, 2012" (só para as mensagens).
faixa_de_anos <- function(anos) {
  anos <- sort(unique(as.integer(anos)))
  if (length(anos) == 0) return("nenhum")
  grupo <- cumsum(c(1, diff(anos) != 1))
  partes <- tapply(anos, grupo, function(g) {
    if (length(g) == 1) as.character(g) else paste0(g[1], "-", g[length(g)])
  })
  paste(partes, collapse = ", ")
}

# Anos disponíveis na fonte: vêm do manifest do pacote (available_time da linha
# do dataset), que o pacote mantém atualizado.
anos_do_manifest <- function(fonte, dataset) {
  anos <- datazoom.amazonia:::parse_years(
    datazoom.amazonia:::dataset_meta(fonte, dataset, "available_time")
  )
  if (length(anos) == 0) {
    stop("O manifest do pacote não traz o available_time de ", fonte, "/", dataset,
         ". Defina ano_final_manual no topo do script.", call. = FALSE)
  }
  sort(unique(as.integer(anos)))
}

# A tabela do SIDRA de cada ano, pela mesma regra que o load_cempre() usa para
# escolher de onde baixar: os anos de uma tabela encerrada (6449, até 2021) vão
# para ela, os outros para a tabela aberta do manifest (9418).
tabela_do_ano <- function(anos) {
  aberta <- datazoom.amazonia:::sidra_code_parts(
    datazoom.amazonia:::dataset_meta("cempre", "cempre", "sidra_code")
  )$table
  vapply(anos, function(a) {
    as.integer(datazoom.amazonia:::cempre_table_for_year(a, aberta))
  }, integer(1))
}

# Uma variável na saída do load_cempre(), achada pelo começo do nome da coluna.
# Com sectors = FALSE o pacote nomeia as colunas pelo rótulo do IBGE, sem acento
# ("pessoal_ocupado_total"). Se o IBGE reescrever um rótulo, é melhor parar aqui
# com um erro claro do que seguir com uma coluna vazia.
coluna <- function(d, inicio) {
  nome <- grep(paste0("^", inicio), names(d), value = TRUE)
  if (length(nome) != 1) {
    stop("Esperava uma coluna começando por \"", inicio, "\" na saída do ",
         "load_cempre(); veio ", length(nome), ". Colunas: ",
         paste(names(d), collapse = ", "), call. = FALSE)
  }
  as.numeric(d[[nome]])
}

# Saída do load_cempre() -> as colunas da base, com os nomes de sempre (são os
# que web/_export/export_cempre_mapa.R e data-raw/dz_munic.R leem).
padronizar <- function(d) {
  tibble::tibble(
    cod_ibge = as.character(d$geo_id),
    ano      = as.integer(d$ano),
    cempre_n_empresas_organizacoes = coluna(d, "numero_de_empresas"),
    cempre_n_ocupados              = coluna(d, "pessoal_ocupado_total"),
    cempre_n_ocupados_assalariados = coluna(d, "pessoal_ocupado_assalariado"),
    cempre_salarios_remuneracoes   = coluna(d, "salarios_e_outras_remuneracoes")
  )
}

# Todos os municípios do Brasil (5.570), da tabela do pacote.
municipios <- datazoom.amazonia::municipalities %>%
  transmute(cod_ibge = as.character(code_muni), uf = abbrev_state) %>%
  distinct()

# Para de propósito se o download de um ano veio sem municípios demais. É o que
# pega um download incompleto: quando a consulta de uma UF falha de vez, o pacote
# tenta por mesorregião e, se não der, devolve o ano sem aqueles municípios, sem
# erro. Até 2 ausentes por UF são normais: são municípios que ainda não existiam
# (SC tem 2 instalados em 2013, Pescaria Brava e Balneário Rincão).
conferir_cobertura <- function(d, ano, max_ausentes_por_uf = 2) {
  ausentes <- municipios %>%
    filter(!cod_ibge %in% d$cod_ibge) %>%
    count(uf, name = "ausentes") %>%
    filter(ausentes > max_ausentes_por_uf)
  if (nrow(ausentes) > 0) {
    stop("download de ", ano, " incompleto: faltam municípios em ",
         paste0(ausentes$uf, " (", ausentes$ausentes, ")", collapse = ", "),
         call. = FALSE)
  }
  invisible(TRUE)
}

# Cada ano concluído fica guardado numa pasta temporária: se o script parar no
# meio, rodar de novo na mesma sessão do R retoma de onde parou.
pasta_cache <- file.path(tempdir(), "cempre_municipios")
dir.create(pasta_cache, showWarnings = FALSE)

baixar_ano <- function(ano) {
  arquivo_cache <- file.path(pasta_cache, paste0(ano, ".rds"))
  com_tentativas(function() {
    bruto <- if (file.exists(arquivo_cache)) {
      readRDS(arquivo_cache)
    } else {
      suppressMessages(load_cempre(
        dataset = "cempre", raw_data = FALSE, geo_level = "municipality",
        time_period = ano, language = "pt", sectors = FALSE
      ))
    }
    d <- padronizar(bruto)
    # Se faltar município demais, apaga o cache para a próxima tentativa baixar de novo.
    tryCatch(conferir_cobertura(d, ano),
             error = function(e) { unlink(arquivo_cache); stop(e) })
    saveRDS(bruto, arquivo_cache)
    d
  }, rotulo = paste("CEMPRE municipal,", ano))
}

# Checagens da base final, antes de gravar.
checar_base <- function(base, anos) {
  if (anyDuplicated(base[c("cod_ibge", "ano")])) {
    stop("Há chave duplicada (cod_ibge, ano).", call. = FALSE)
  }
  faltam <- setdiff(anos, base$ano)
  if (length(faltam) > 0) {
    stop("Faltam anos: ", faixa_de_anos(faltam), call. = FALSE)
  }
  variaveis <- grep("^cempre_", names(base), value = TRUE)
  negativos <- vapply(variaveis, function(v) any(base[[v]] < 0, na.rm = TRUE), logical(1))
  if (any(negativos)) {
    stop("Há valor negativo em: ", paste(variaveis[negativos], collapse = ", "),
         call. = FALSE)
  }
  # Assalariado é parte do pessoal ocupado total. Não acontece em 2006-2020
  # (conferido na base anterior); fica como aviso, e não como erro, porque a
  # série nova (2022 em diante) estima os sócios de outra forma.
  incoerentes <- filter(base, cempre_n_ocupados_assalariados > cempre_n_ocupados)
  if (nrow(incoerentes) > 0) {
    warning(nrow(incoerentes), " linha(s) com mais assalariados que pessoal ocupado ",
            "total, ex.: ", incoerentes$cod_ibge[1], " em ", incoerentes$ano[1],
            ". Conferir no SIDRA.", call. = FALSE)
  }
  if (any(is.na(base$tabela_sidra))) {
    stop("Há ano sem tabela do SIDRA associada.", call. = FALSE)
  }
  invisible(TRUE)
}

# Lista onde há NA e por quê, para conferência (não para o script).
#   - linha toda vazia num ano, e com dado depois: município que ainda não existia;
#   - só algumas variáveis vazias: valor omitido pelo IBGE ("X", sigilo).
diagnosticar_na <- function(base) {
  variaveis <- grep("^cempre_", names(base), value = TRUE)
  vazias <- rowSums(is.na(base[variaveis]))

  inexistentes <- base[vazias == length(variaveis), ] %>%
    group_by(cod_ibge) %>%
    summarise(anos = faixa_de_anos(ano), .groups = "drop")
  if (nrow(inexistentes) > 0) {
    message("Municípios sem nenhum dado em alguns anos (ainda não existiam?): ",
            paste0(inexistentes$cod_ibge, " (", inexistentes$anos, ")", collapse = "; "))
  }

  parciais <- base[vazias > 0 & vazias < length(variaveis), ]
  if (nrow(parciais) > 0) {
    message(nrow(parciais), " linha(s) com parte das variáveis vazia (valor ",
            "omitido pelo IBGE, \"X\" no SIDRA), em ", faixa_de_anos(parciais$ano), ": ",
            paste0(parciais$cod_ibge, "/", parciais$ano, collapse = ", "))
  }
  invisible(TRUE)
}


# ================================================================
# 1. CHECAGEM: O IBGE PUBLICOU ALGO NOVO?
# ================================================================

anos_fonte <- anos_do_manifest("cempre", "cempre")
ultimo_ano <- if (is.null(ano_final_manual)) max(anos_fonte) else ano_final_manual

# O CEMPRE de um ano sai por volta de junho, um ano e meio depois (o de 2024 saiu
# em 2026). Mais de três anos sem ano novo é sinal de que o IBGE encerrou a
# tabela 9418 ou de que o manifest do pacote ficou para trás.
ano_corrente <- as.integer(format(Sys.Date(), "%Y"))
if (ano_corrente - ultimo_ano > 3) {
  warning("O manifest do pacote não tem CEMPRE novo desde ", ultimo_ano,
          ". Conferir se o IBGE passou a publicar em outra tabela ou se o ",
          "available_time do pacote está desatualizado.", call. = FALSE)
}

anos <- anos_fonte[anos_fonte >= ano_inicial & anos_fonte <= ultimo_ano]
message("CEMPRE: anos ", faixa_de_anos(anos),
        " (available_time do manifest: ", faixa_de_anos(anos_fonte), ")")

base_salva <- if (file.exists(arquivo_saida)) readRDS(arquivo_saida) else NULL
anos_salvos <- if (is.null(base_salva)) integer(0) else unique(as.integer(base_salva$ano))
message("Base salva: ", faixa_de_anos(anos_salvos),
        " | anos novos: ", faixa_de_anos(setdiff(anos, anos_salvos)))

# Uma base nova com menos anos que a salva quase sempre é falha, não decisão.
sumiram <- setdiff(anos_salvos, anos)
if (length(sumiram) > 0 && !forcar_atualizacao) {
  stop("A nova base perderia anos que a salva tem (", faixa_de_anos(sumiram),
       "). Se for de propósito, rode com forcar_atualizacao <- TRUE.", call. = FALSE)
}

# A base do script anterior não tinha a coluna tabela_sidra: ela é refeita uma
# vez, mesmo que os anos já batam.
mesmo_formato <- !is.null(base_salva) && "tabela_sidra" %in% names(base_salva)

if (mesmo_formato && setequal(anos_salvos, anos) && !forcar_atualizacao) {
  message("Nenhum ano novo no manifest: ", arquivo_saida, " continua atualizado. ",
          "Nada foi baixado.")
} else {

  # ==============================================================
  # 2. DOWNLOAD MUNICIPAL
  # ==============================================================
  # Uma consulta por UF e por ano (27 x número de anos): leva vários minutos.
  baixado <- bind_rows(lapply(anos, function(a) {
    message("Municípios, ", a, "...")
    baixar_ano(a)
  }))

  # ==============================================================
  # 3. CHECAGENS, DIAGNÓSTICO DOS NA E GRAVAÇÃO
  # ==============================================================
  # Grade completa município x ano, como na base anterior: o município que não
  # veio num ano (porque não existia) fica com NA, em vez de sumir da base.
  # A tabela é a mesma para todos os municípios de um ano: calcula por ano e
  # distribui pelas linhas (o vetor nomeado funciona como um dicionário).
  tabela_por_ano <- setNames(tabela_do_ano(anos), anos)

  base <- tidyr::expand_grid(cod_ibge = municipios$cod_ibge, ano = anos) %>%
    left_join(baixado, by = c("cod_ibge", "ano")) %>%
    mutate(tabela_sidra = unname(tabela_por_ano[as.character(ano)])) %>%
    arrange(cod_ibge, ano)

  # Código que veio do IBGE e não está na tabela do pacote (município criado
  # depois dela): fica de fora da grade, então avisa.
  fora <- setdiff(baixado$cod_ibge, municipios$cod_ibge)
  if (length(fora) > 0) {
    warning("Municípios do CEMPRE que não estão em datazoom.amazonia::municipalities ",
            "(ficaram de fora): ", paste(fora, collapse = ", "), call. = FALSE)
  }

  checar_base(base, anos)
  diagnosticar_na(base)

  series <- vapply(split(anos, tabela_por_ano), faixa_de_anos, character(1))
  message("Séries do SIDRA: ", paste0("tabela ", names(series), " (", series, ")",
                                      collapse = "; "),
          if (length(series) > 1) ". Não compare anos de séries diferentes." else ".")

  saveRDS(base, arquivo_saida)
  message("Base salva em ", arquivo_saida, ": ", nrow(base), " linhas, anos ",
          faixa_de_anos(base$ano), ".")
}
