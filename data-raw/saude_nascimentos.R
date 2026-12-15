################################################################################
# Saúde - Nascimentos (SINASC / DATASUS), Brasil inteiro
#
# Gera UMA base longa de nascidos vivos, com uma linha por
#   ano x município de residência da mãe x faixa etária da mãe x sexo do bebê
# e os indicadores como colunas lado a lado (contagens). A coluna amazonia_legal
# marca os municípios da Amazônia Legal: os apps filtram.
#
# É também o denominador da base de mortalidade (saude_mortalidade_base.rds):
# mortalidade infantil por mil nascidos vivos e materna por 100 mil.
#
# Saída:
#   data/saude_nascimentos_base.rds   base longa (contagens, sem percentuais)
#
# Fonte: SINASC (Declarações de Nascido Vivo), via
# datazoom.saude::load_births(), arquivos nacionais DNBR<ano>.dbc.
# Lemos os microdados (raw_data = TRUE) e agregamos aqui.
#
# Rodar da raiz do datazoom_viz:
#   setwd("~/datazoom_viz"); source("data-raw/saude_nascimentos.R")
# Requer o datazoom.saude (remotes::install_github("datazoompuc/datazoom.saude")),
# o datazoom.amazonia (marca de Amazônia Legal) e internet (FTP do DATASUS e
# API de localidades do IBGE).
#
# Indicadores: para cada um, a base traz quem tem a característica e quem tem a
# informação ignorada, para o export escolher o denominador (com ou sem ignorados).
# Pré-natal e duração da gestação só a partir de 2000: de 1996 a 1999 o SINASC
# usava outra codificação nesses campos (ver `ano_inicio_codificacao_atual`), e
# essas colunas ficam NA nesses anos.
#
# Seções:
#   1. Setup e parâmetros
#   2. Funções auxiliares
#   3. Referências: anos e municípios
#   4. Download e agregação, ano a ano
#   5. Base longa: municípios e conferências
################################################################################

################################################################################
# 1. SETUP E PARÂMETROS
################################################################################

if (basename(getwd()) != "datazoom_viz" || !dir.exists("data")) {
    stop("Rode o script da raiz do repositório datazoom_viz (setwd() e tente de novo).",
         call. = FALSE)
}

suppressPackageStartupMessages({
    library(datazoom.saude)
    library(dplyr)
    library(purrr)
})

ano_inicial        <- 1996     # primeiro ano do SINASC no FTP
ano_final_manual   <- NULL     # use só para forçar um ano final diferente do manifest
forcar_atualizacao <- FALSE    # TRUE grava mesmo se a base nova perder anos da salva
arquivo_saida      <- "data/saude_nascimentos_base.rds"

# Primeiro ano com a codificação atual de CONSULTAS e GESTACAO. De 1996 a 1998
# esses campos vinham com outros códigos (consultas 1, 4, 8, 9; gestação 1, 2,
# 5, 6, 8, 9) e 1999 mistura as duas codificações.
ano_inicio_codificacao_atual <- 2000

# Faixas etárias da mãe: 10-14, 15-19, ..., 40-44, 45+. Idade abaixo de 10 ou
# acima de 59 (inclui o código 99 dos primeiros anos) conta como ignorada.
limites_faixa_mae <- seq(10, 45, by = 5)
idade_mae_valida  <- c(10, 59)

options(timeout = max(600, getOption("timeout")))   # servidores do DATASUS são lentos

# Cache por ano, só na sessão: se o download cair no meio, rodar de novo retoma
# do ano em que parou. Cada arquivo só é gravado depois da conferência do ano.
pasta_cache <- file.path(tempdir(), "saude_nascimentos")
dir.create(pasta_cache, showWarnings = FALSE)

if (!exists("dataset_meta", envir = asNamespace("datazoom.saude"), inherits = FALSE)) {
    stop("O datazoom.saude instalado não tem o manifest de links. Atualize com ",
         "remotes::install_github(\"datazoompuc/datazoom.saude\").", call. = FALSE)
}

################################################################################
# 2. FUNÇÕES AUXILIARES
################################################################################

# Roda f() até dar certo, com pausa crescente: o FTP do DATASUS corta conexões.
com_tentativas <- function(f, rotulo, tentativas = 4) {
    for (i in seq_len(tentativas)) {
        resultado <- tryCatch(f(), error = function(e) {
            message(rotulo, ": tentativa ", i, " de ", tentativas, " falhou: ",
                    conditionMessage(e))
            NULL
        })
        if (!is.null(resultado)) return(resultado)
        if (i < tentativas) Sys.sleep(15 * i)
    }
    stop(rotulo, ": não deu certo depois de ", tentativas, " tentativas.", call. = FALSE)
}

anos_do_manifest <- function(dataset) {
    anos <- datazoom.saude:::parse_years(
        datazoom.saude:::dataset_meta("datasus", dataset, "available_time")
    )
    if (length(anos) == 0) {
        stop("O manifest do pacote não traz o available_time de ", dataset,
             ". Defina ano_final_manual no topo do script.", call. = FALSE)
    }
    sort(unique(as.integer(anos)))
}

texto <- function(x) trimws(as.character(x))

# Município de residência com 6 dígitos (os primeiros anos vêm com 7).
normalizar_cod6 <- function(x) {
    x <- texto(x)
    x[is.na(x) | x == ""] <- "000000"
    substr(x, 1, 6)
}

recodificar_sexo <- function(x) {
    x <- texto(x)
    dplyr::case_when(
        x %in% c("1", "M") ~ "masculino",
        x %in% c("2", "F") ~ "feminino",
        TRUE               ~ "ignorado"
    )
}

rotulos_faixa_mae <- c(
    paste0(head(limites_faixa_mae, -1), "-", tail(limites_faixa_mae, -1) - 1),
    paste0(tail(limites_faixa_mae, 1), "+")
)
faixa_da_mae <- function(idademae) {
    idade <- suppressWarnings(as.integer(texto(idademae)))
    idade[!is.na(idade) & (idade < idade_mae_valida[1] | idade > idade_mae_valida[2])] <- NA
    faixa <- as.character(cut(idade, breaks = c(limites_faixa_mae, Inf),
                              right = FALSE, labels = rotulos_faixa_mae))
    dplyr::coalesce(faixa, "ignorada")
}

# Microdados de um ano -> contagens por município x faixa da mãe x sexo.
agregar <- function(d, ano) {
    necessarias <- c("codmunres", "idademae", "sexo", "peso", "parto", "gestacao", "consultas")
    faltam <- setdiff(necessarias, names(d))
    if (nrow(d) == 0 || length(faltam) > 0) {
        stop(ano, ": arquivo vazio ou sem as colunas ", paste(faltam, collapse = ", "),
             ". O formato do SINASC mudou?", call. = FALSE)
    }

    peso     <- suppressWarnings(as.integer(texto(d$peso)))
    peso_ok  <- !is.na(peso) & peso > 0 & peso < 9999       # 9999 = ignorado nos primeiros anos
    parto    <- texto(d$parto)
    gestacao <- texto(d$gestacao)
    consulta <- texto(d$consultas)

    # Na codificação atual: gestação 1-4 = menos de 37 semanas; consultas 4 = 7 ou mais.
    codificacao_atual <- ano >= ano_inicio_codificacao_atual
    if (codificacao_atual) {
        fora_gest <- mean(!is.na(gestacao) & !gestacao %in% c(as.character(1:6), "9"))
        fora_cons <- mean(!is.na(consulta) & !consulta %in% c(as.character(1:4), "9"))
        if (fora_gest > 0.005 || fora_cons > 0.005) {
            stop(ano, ": códigos fora da codificação atual em GESTACAO (",
                 round(100 * fora_gest, 1), "%) ou CONSULTAS (", round(100 * fora_cons, 1),
                 "%). A codificação mudou?", call. = FALSE)
        }
    }
    na_se_antiga <- function(x) if (codificacao_atual) x else NA

    tibble::tibble(
        cod6              = normalizar_cod6(d$codmunres),
        faixa_etaria_mae  = faixa_da_mae(d$idademae),
        sexo              = recodificar_sexo(d$sexo),
        baixo_peso        = peso_ok & peso < 2500,
        peso_ignorado     = !peso_ok,
        cesareos          = parto %in% "2",
        parto_ignorado    = !parto %in% c("1", "2"),
        prematuros        = na_se_antiga(gestacao %in% as.character(1:4)),
        gestacao_ignorada = na_se_antiga(!gestacao %in% as.character(1:6)),
        prenatal_7mais    = na_se_antiga(consulta %in% "4"),
        prenatal_ignorado = na_se_antiga(!consulta %in% as.character(1:4))
    ) %>%
        group_by(cod6, faixa_etaria_mae, sexo) %>%
        summarise(
            nascidos_vivos = dplyr::n(),
            across(baixo_peso:prenatal_ignorado, ~ as.integer(sum(.x))),
            .groups = "drop"
        ) %>%
        mutate(ano = as.integer(ano), nascidos_vivos = as.integer(nascidos_vivos), .before = 1)
}

################################################################################
# 3. REFERÊNCIAS: ANOS E MUNICÍPIOS
################################################################################

anos_fonte <- anos_do_manifest("datasus_sinasc")
ultimo_ano <- if (is.null(ano_final_manual)) max(anos_fonte) else ano_final_manual
anos <- anos_fonte[anos_fonte >= ano_inicial & anos_fonte <= ultimo_ano]
message("Anos: ", min(anos), "-", max(anos), " (", length(anos), " anos)")

ufs <- c(
    "11" = "Rondônia", "12" = "Acre", "13" = "Amazonas", "14" = "Roraima",
    "15" = "Pará", "16" = "Amapá", "17" = "Tocantins", "21" = "Maranhão",
    "22" = "Piauí", "23" = "Ceará", "24" = "Rio Grande do Norte", "25" = "Paraíba",
    "26" = "Pernambuco", "27" = "Alagoas", "28" = "Sergipe", "29" = "Bahia",
    "31" = "Minas Gerais", "32" = "Espírito Santo", "33" = "Rio de Janeiro",
    "35" = "São Paulo", "41" = "Paraná", "42" = "Santa Catarina",
    "43" = "Rio Grande do Sul", "50" = "Mato Grosso do Sul", "51" = "Mato Grosso",
    "52" = "Goiás", "53" = "Distrito Federal"
)
ufs_amazonia_inteira <- c("11", "12", "13", "14", "15", "16", "17", "51")

ibge_mun <- com_tentativas(
    function() jsonlite::fromJSON("https://servicodados.ibge.gov.br/api/v1/localidades/municipios"),
    "API do IBGE"
)
amazonia <- datazoom.amazonia::municipalities %>%
    transmute(cod_municipio = as.character(code_muni), amazonia_legal = legal_amazon == 1)

municipios <- tibble::tibble(
    cod_municipio = as.character(ibge_mun$id),
    municipio     = ibge_mun$nome
) %>%
    mutate(cod6 = substr(cod_municipio, 1, 6),
           uf   = unname(ufs[substr(cod_municipio, 1, 2)])) %>%
    left_join(amazonia, by = "cod_municipio") %>%
    mutate(amazonia_legal = dplyr::coalesce(
        amazonia_legal,
        dplyr::if_else(substr(cod_municipio, 1, 2) %in% ufs_amazonia_inteira, TRUE, NA)
    ))

stopifnot(!anyDuplicated(municipios$cod6), !anyNA(municipios$uf))
if (anyNA(municipios$amazonia_legal)) {
    stop("Municípios sem marca de Amazônia Legal: ",
         paste(municipios$cod_municipio[is.na(municipios$amazonia_legal)], collapse = ", "),
         call. = FALSE)
}

# Residência ignorada: UF + "0000" (UF conhecida) ou "000000".
ignorados <- tibble::tibble(
    cod6           = c(paste0(names(ufs), "0000"), "000000"),
    cod_municipio  = c(paste0(names(ufs), "00000"), "0000000"),
    municipio      = "Ignorado",
    uf             = c(unname(ufs), "Ignorada"),
    amazonia_legal = c(names(ufs) %in% ufs_amazonia_inteira, FALSE)
)
municipios <- bind_rows(municipios, ignorados)

################################################################################
# 4. DOWNLOAD E AGREGAÇÃO, ANO A ANO
################################################################################

processar_ano <- function(ano) {
    cache <- file.path(pasta_cache, paste0("sinasc_", ano, ".rds"))
    if (file.exists(cache)) return(readRDS(cache))

    d <- com_tentativas(
        function() load_births(time_period = ano, states = "all", raw_data = TRUE),
        paste0("SINASC ", ano)
    )
    agregado <- agregar(d, ano)

    if (sum(agregado$nascidos_vivos) != nrow(d)) {
        stop(ano, ": a soma agregada (", sum(agregado$nascidos_vivos), ") difere do número ",
             "de declarações (", nrow(d), ").", call. = FALSE)
    }
    message(ano, ": ", nrow(d), " nascidos vivos, ", nrow(agregado), " linhas")
    saveRDS(agregado, cache)
    agregado
}

agregado <- purrr::map(anos, processar_ano) %>% bind_rows()
total_declaracoes <- sum(agregado$nascidos_vivos)

################################################################################
# 5. BASE LONGA: MUNICÍPIOS E CONFERÊNCIAS
################################################################################

# --- Municípios: de-para e códigos inválidos (mesma regra da mortalidade) -------
#   ^3345: de 1996 a 1998 o DATASUS codificava o município do Rio de Janeiro
#          (330455) por região administrativa (334501-334530).
#   ^53..: o DF tem um único município, Brasília (530010). Qualquer outro código
#          do DF, menos o de ignorado (530000), é Brasília: de 1996 a 1998 parte
#          dos registros vinha por região administrativa (5301xx-5318xx; 581
#          nascimentos em 1998, contra 47.836 já como 530010).
depara_cod6 <- c("^3345" = "330455", "^53(0[1-9]|[1-9])" = "530010")

novo_cod6 <- agregado$cod6
for (p in names(depara_cod6)) {
    novo_cod6[grepl(p, novo_cod6)] <- depara_cod6[[p]]
}

# Códigos que continuam fora da tabela do IBGE viram residência ignorada da UF;
# se passarem de 0,01% dos nascimentos, o script para.
invalido <- !novo_cod6 %in% municipios$cod6
if (any(invalido)) {
    resumo <- agregado[invalido, ] %>%
        group_by(cod6) %>%
        summarise(nascidos = sum(nascidos_vivos), anos = paste(range(ano), collapse = "-"),
                  .groups = "drop")
    message("Códigos de município sem correspondência no IBGE (viram residência ignorada):\n",
            paste(utils::capture.output(print(as.data.frame(resumo))), collapse = "\n"))
    if (sum(resumo$nascidos) > 1e-4 * total_declaracoes) {
        stop(nrow(resumo), " códigos de município sem correspondência no IBGE somam ",
             sum(resumo$nascidos), " nascimentos (mais de 0,01%). Acrescente um de-para em ",
             "`depara_cod6`.", call. = FALSE)
    }
    uf2 <- substr(novo_cod6[invalido], 1, 2)
    novo_cod6[invalido] <- ifelse(uf2 %in% names(ufs), paste0(uf2, "0000"), "000000")
}

trocado <- novo_cod6 != agregado$cod6
if (any(trocado)) {
    agregado$cod6 <- novo_cod6
    destino <- agregado$cod6 %in% unique(novo_cod6[trocado])
    agregado <- bind_rows(
        agregado[!destino, ],
        agregado[destino, ] %>%
            group_by(ano, cod6, faixa_etaria_mae, sexo) %>%
            # sum() mantém NA nos anos sem codificação atual, como deve ser
            summarise(across(nascidos_vivos:prenatal_ignorado, ~ as.integer(sum(.x))),
                      .groups = "drop")
    )
}
stopifnot(all(agregado$cod6 %in% municipios$cod6))

# --- Base -----------------------------------------------------------------------
medidas <- c("nascidos_vivos", "baixo_peso", "peso_ignorado", "cesareos", "parto_ignorado",
             "prematuros", "gestacao_ignorada", "prenatal_7mais", "prenatal_ignorado")

base <- agregado %>%
    inner_join(municipios, by = "cod6") %>%
    transmute(
        ano, cod_municipio, municipio, uf, amazonia_legal,
        faixa_etaria_mae = factor(faixa_etaria_mae, levels = c(rotulos_faixa_mae, "ignorada")),
        sexo = factor(sexo, levels = c("feminino", "masculino", "ignorado")),
        across(all_of(medidas))
    ) %>%
    mutate(across(c(cod_municipio, municipio, uf), as.factor)) %>%
    arrange(ano, cod_municipio, faixa_etaria_mae, sexo)

# --- Conferências: nada é gravado se alguma falhar -------------------------------
ufs_por_ano <- base %>%
    filter(uf != "Ignorada") %>%
    group_by(ano) %>%
    summarise(n = n_distinct(uf), .groups = "drop")

antigos  <- base$ano <  ano_inicio_codificacao_atual
so_atual <- c("prematuros", "gestacao_ignorada", "prenatal_7mais", "prenatal_ignorado")

stopifnot(
    "algum nascimento se perdeu nas junções" = sum(base$nascidos_vivos) == total_declaracoes,
    "há NA fora das colunas de gestação e pré-natal" = !anyNA(base[setdiff(names(base), so_atual)]),
    "gestação/pré-natal com NA a partir de 2000" = !anyNA(base[!antigos, so_atual]),
    "gestação/pré-natal preenchidos antes de 2000" = all(is.na(base[antigos, so_atual])),
    "chave duplicada" = !vctrs::vec_duplicate_any(
        base[c("ano", "cod_municipio", "faixa_etaria_mae", "sexo")]),
    "indicador maior que o total de nascidos" = all(
        sapply(setdiff(medidas, "nascidos_vivos"),
               function(m) all(base[[m]] <= base$nascidos_vivos, na.rm = TRUE))),
    "falta algum ano do manifest" = setequal(unique(base$ano), anos),
    "algum ano sem as 27 UFs" = all(ufs_por_ano$n == 27)
)

if (file.exists(arquivo_saida) && !forcar_atualizacao) {
    anos_salvos <- unique(readRDS(arquivo_saida)$ano)
    perdidos <- setdiff(anos_salvos, base$ano)
    if (length(perdidos) > 0) {
        stop("A base nova perde anos que a salva tinha: ", paste(perdidos, collapse = ", "),
             ". Use forcar_atualizacao <- TRUE se for intencional.", call. = FALSE)
    }
}

saveRDS(base, arquivo_saida, compress = "xz")

fmt <- function(x) format(x, big.mark = ".", decimal.mark = ",")
cat("\nBASE -> linhas:", fmt(nrow(base)),
    "| anos:", min(base$ano), "a", max(base$ano),
    "| municípios:", n_distinct(base$cod_municipio),
    "| nascidos vivos:", fmt(sum(base$nascidos_vivos)), "\n")
cat("Nascidos com residência ignorada:", fmt(sum(base$nascidos_vivos[base$municipio == "Ignorado"])), "\n")
cat("Só Amazônia Legal -> linhas:", fmt(sum(base$amazonia_legal)), "\n")
cat("Memória (MB):", round(as.numeric(utils::object.size(base)) / 1e6),
    "| arquivo .rds (MB):", round(file.size(arquivo_saida) / 1e6, 1), "\n")
