################################################################################
# Saúde - Mortalidade (SIM / DATASUS), Brasil inteiro
#
# Gera UMA base longa de óbitos, com uma linha por
#   ano x município de residência x causa básica x sexo x faixa etária x fetal
# e os rótulos da CID-10 (subcategoria, categoria, bloco e capítulo) dentro dela.
# A coluna amazonia_legal marca os municípios da Amazônia Legal: os apps filtram.
# Substitui, quando os apps migrarem, dz_munic_saude.rds e saude_mortalidade.rds
# (e os quatro dicionários deles), que guardavam taxas largas só da Amazônia Legal.
#
# Saídas:
#   data/saude_mortalidade_base.rds    base longa (contagens, sem taxas)
#   data/saude_mortalidade_grupos.csv  grupo x cid: os agrupamentos que os apps
#                                      usam (comunicáveis, transporte, malária...).
#                                      Eles se sobrepõem, então não cabem numa
#                                      coluna da base; o export junta por `cid`.
#
# Fonte: SIM (Declarações de Óbito), via datazoom.saude::load_mortality(),
# arquivos DO (óbitos não fetais) e DOFET (óbitos fetais). Rótulos da CID-10:
# tabelas oficiais do DATASUS (global/CID10CSV.zip, versão 2008), mais os
# códigos que a OMS criou depois (COVID-19 e outros), no vetor `cid_extras`.
#
# Por que não usar a agregação do pacote (keep_all = FALSE): ela agrupa por
# município de ocorrência e só por causa, sem sexo nem idade, e transforma as
# causas de 3 caracteres (categorias sem subdivisão, ex.: R99, I10, C61) em
# códigos que não existem (R099, I010, C061). Aqui lemos os microdados
# (raw_data = TRUE) e agregamos por residência.
#
# Rodar da raiz do datazoom_viz:
#   setwd("~/datazoom_viz"); source("data-raw/saude_mortalidade.R")
# Requer o datazoom.saude (remotes::install_github("datazoompuc/datazoom.saude"))
# e internet (FTP do DATASUS e API de localidades do IBGE).
#
# Sem taxas: a taxa por 100 mil precisa da população (data/population.rds, que não
# tem 2023 e começa em 2001) e a mortalidade infantil e materna vão por nascido
# vivo (base de nascimentos). As taxas são calculadas no export, onde houver
# denominador.
#
# Seções:
#   1. Setup e parâmetros
#   2. Funções auxiliares
#   3. Referências: municípios e CID-10
#   4. Download e agregação, ano a ano
#   5. Base longa: rótulos e conferências
#   6. Grupos dos apps
#   7. Conferência com os arquivos DOINF, DOMAT e DOEXT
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
    library(tidyr)
    library(purrr)
    library(readr)
})

ano_inicial          <- 1996     # primeiro ano do SIM com CID-10
ano_final_manual     <- NULL     # use só para forçar um ano final diferente do manifest
forcar_atualizacao   <- FALSE    # TRUE grava mesmo se a base nova perder anos da salva
conferir_subarquivos <- TRUE     # compara com DOINF/DOMAT/DOEXT no último ano (seção 7)
arquivo_saida        <- "data/saude_mortalidade_base.rds"
arquivo_grupos       <- "data/saude_mortalidade_grupos.csv"
url_cid10            <- "http://www2.datasus.gov.br/cid10/V2008/downloads/CID10CSV.zip"  # cópia em global/

# Faixas etárias: <1, 1-4, 5-9, ..., 75-79, 80+ (as quinquenais usadas na
# padronização por idade). Para uma base menor, troque por limites mais largos,
# ex.: c(1, 5, 15, 30, 60).
limites_faixa <- c(1, seq(5, 80, by = 5))

# Cache por ano, só na sessão: se o download cair no meio, rodar de novo retoma
# do ano em que parou. Cada arquivo só é gravado depois da conferência do ano.
options(timeout = max(600, getOption("timeout")))   # servidores do DATASUS são lentos

pasta_cache <- file.path(tempdir(), "saude_mortalidade")
dir.create(pasta_cache, showWarnings = FALSE)

# O script usa funções internas do pacote para ler o manifest.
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

# Anos disponíveis: do available_time do manifest do pacote, com as lacunas.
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

# Código CID como publicado: 4 caracteres (subcategoria, ex.: I219) ou 3
# (categoria sem subdivisão, ex.: R99). Um 4º caractere que não é dígito
# (preenchimento "X" ou "-" de alguns anos) é descartado.
normalizar_cid <- function(x) {
    x <- toupper(gsub("[^A-Za-z0-9]", "", as.character(x)))
    sem_subdivisao <- nchar(x) == 4 & !grepl("[0-9]$", x)
    x[sem_subdivisao] <- substr(x[sem_subdivisao], 1, 3)
    x
}

# Município de residência com 6 dígitos (o DATASUS não usa o dígito verificador).
# Vazio vira "000000" (residência ignorada).
normalizar_cod6 <- function(x) {
    x <- trimws(as.character(x))
    x[is.na(x) | x == ""] <- "000000"
    substr(x, 1, 6)
}

recodificar_sexo <- function(x) {
    x <- trimws(as.character(x))
    dplyr::case_when(
        x %in% c("1", "M") ~ "masculino",
        x %in% c("2", "F") ~ "feminino",
        TRUE               ~ "ignorado"
    )
}

# IDADE do SIM: 1º dígito é a unidade, os outros dois a quantidade.
#   0 minuto, 1 hora, 2 dia, 3 mês, 4 ano, 5 ano (+100), 9 ignorada; vazio = ignorada.
# Atenção: o dicionário do datazoom.saude diz que 0 é "idade ignorada", mas nos
# dados (2000-2024) a unidade 0 vem com 001, 005, 010, 030: são minutos. Tratar
# como ignorada tirava ~2.500 óbitos por ano dos menores de 1 ano; com minutos,
# o total de <1 ano bate com o arquivo DOINF do DATASUS.
rotulos_faixa <- c(
    paste0("<", limites_faixa[1]),
    paste0(head(limites_faixa, -1), "-", tail(limites_faixa, -1) - 1),
    paste0(tail(limites_faixa, 1), "+")
)
faixa_de_idade <- function(idade) {
    idade   <- trimws(as.character(idade))
    unidade <- substr(idade, 1, 1)
    valor   <- suppressWarnings(as.integer(substr(idade, 2, 3)))
    anos <- dplyr::case_when(
        unidade %in% c("0", "1", "2", "3") ~ 0L,
        unidade == "4"                ~ valor,
        unidade == "5"                ~ 100L + valor,
        TRUE                          ~ NA_integer_
    )
    faixa <- as.character(cut(anos, breaks = c(-Inf, limites_faixa, Inf),
                              right = FALSE, labels = rotulos_faixa))
    dplyr::coalesce(faixa, "ignorada")
}

# Microdados de um arquivo -> contagem por município x cid x sexo x faixa.
agregar <- function(d, fetal, rotulo) {
    necessarias <- c("codmunres", "causabas", "sexo", if (!fetal) "idade")
    faltam <- setdiff(necessarias, names(d))
    if (nrow(d) == 0 || length(faltam) > 0) {
        stop(rotulo, ": arquivo vazio ou sem as colunas ", paste(faltam, collapse = ", "),
             ". O formato do SIM mudou?", call. = FALSE)
    }
    out <- tibble::tibble(
        cod6         = normalizar_cod6(d$codmunres),
        cid          = normalizar_cid(d$causabas),
        sexo         = recodificar_sexo(d$sexo),
        faixa_etaria = if (fetal) "nao_se_aplica" else faixa_de_idade(d$idade)
    )
    sem_causa <- sum(is.na(out$cid) | !nchar(out$cid) %in% 3:4)
    if (sem_causa > 0) {
        stop(rotulo, ": ", sem_causa, " óbitos sem causa básica válida.", call. = FALSE)
    }
    if (!fetal) {
        pct_ign <- mean(out$faixa_etaria == "ignorada")
        if (pct_ign > 0.05) {
            message(rotulo, ": ", round(100 * pct_ign, 1),
                    "% dos óbitos com idade ignorada (o formato da IDADE mudou?)")
        }
    }
    out %>%
        count(cod6, cid, sexo, faixa_etaria, name = "obitos") %>%
        mutate(fetal = fetal, obitos = as.integer(obitos))
}

# Código CID (3 ou 4 caracteres) -> número, para comparar faixas sem depender
# do locale: letra * 1000 + dígitos (categoria de 3 caracteres vira x0).
cid_numero <- function(x, fim = FALSE) {
    x4 <- ifelse(nchar(x) == 3, paste0(x, if (fim) "9" else "0"), x)
    match(substr(x4, 1, 1), LETTERS) * 1000 + as.integer(substr(x4, 2, 4))
}

# TRUE se o cid cai em alguma das faixas ("A00-B99, G00-G04, D649").
em_faixas <- function(cid, faixas) {
    partes <- trimws(strsplit(faixas, ",")[[1]])
    n <- cid_numero(cid)
    Reduce(`|`, lapply(partes, function(p) {
        lim <- strsplit(p, "-")[[1]]
        n >= cid_numero(lim[1]) & n <= cid_numero(lim[length(lim)], fim = TRUE)
    }), FALSE)
}

################################################################################
# 3. REFERÊNCIAS: MUNICÍPIOS E CID-10
################################################################################

# --- Anos ---------------------------------------------------------------------

anos_do    <- anos_do_manifest("datasus_sim_do")
anos_dofet <- anos_do_manifest("datasus_sim_dofet")
ultimo_ano <- if (is.null(ano_final_manual)) max(anos_do) else ano_final_manual
anos <- anos_do[anos_do >= ano_inicial & anos_do <= ultimo_ano]

# O DOFET às vezes sai antes do DO (manifest: DOFET até 2025, DO até 2024). A
# base usa os anos do DO, para que todo ano tenha óbitos fetais e não fetais.
if (length(setdiff(anos, anos_dofet)) > 0) {
    stop("Anos sem arquivo DOFET no manifest: ",
         paste(setdiff(anos, anos_dofet), collapse = ", "), call. = FALSE)
}
message("Anos: ", min(anos), "-", max(anos), " (", length(anos), " anos)")

# --- Municípios -----------------------------------------------------------------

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
# Estados inteiros dentro da Amazônia Legal (o Maranhão é só em parte).
ufs_amazonia_inteira <- c("11", "12", "13", "14", "15", "16", "17", "51")

# Nomes com acento: API de localidades do IBGE (o pacote só tem nomes em ASCII).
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
    # municípios criados depois da tabela do pacote: decide pela UF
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

# Residência ignorada: o DATASUS usa UF + "0000" (UF conhecida) ou "000000".
# Ficam na base, para que a soma por UF feche com o total do SIM.
ignorados <- tibble::tibble(
    cod6           = c(paste0(names(ufs), "0000"), "000000"),
    cod_municipio  = c(paste0(names(ufs), "00000"), "0000000"),
    municipio      = "Ignorado",
    uf             = c(unname(ufs), "Ignorada"),
    amazonia_legal = c(names(ufs) %in% ufs_amazonia_inteira, FALSE)
)
municipios <- bind_rows(municipios, ignorados)

# --- CID-10 ---------------------------------------------------------------------

# Tabela oficial do DATASUS (versão 2008, não muda), guardada em global/ porque o
# servidor www2.datasus.gov.br falha com frequência. Origem: `url_cid10`.
pasta_cid <- file.path(tempdir(), "cid10")
utils::unzip("global/CID10CSV.zip", exdir = pasta_cid)
ler_cid <- function(arquivo) {
    readr::read_delim(file.path(pasta_cid, arquivo), delim = ";",
                      locale = readr::locale(encoding = "latin1"),
                      col_types = readr::cols(.default = "c"), progress = FALSE,
                      name_repair = "unique_quiet") %>%
        select(-dplyr::starts_with("..."))
}

# Códigos que a OMS criou depois da tabela de 2008 do DATASUS.
cid_extras <- c(
    "C86"  = "Outros tipos especificados de linfoma de células T/NK",
    "C860" = "Linfoma extranodal de células T/NK, tipo nasal",
    "U07"  = "Uso emergencial de U07",
    "U070" = "Transtorno relacionado ao uso de vaporizador eletrônico",
    "U071" = "COVID-19, vírus identificado",
    "U072" = "COVID-19, vírus não identificado",
    "U08"  = "Histórico pessoal de COVID-19",
    "U089" = "Histórico pessoal de COVID-19, não especificado",
    "U09"  = "Condição pós-COVID-19",
    "U099" = "Condição pós-COVID-19, não especificada",
    "U10"  = "Síndrome inflamatória multissistêmica associada à COVID-19",
    "U109" = "Síndrome inflamatória multissistêmica associada à COVID-19, não especificada",
    "U049" = "Síndrome respiratória aguda grave, não especificada"
)
rotulo_cid <- c(
    setNames(ler_cid("CID-10-CATEGORIAS.CSV")$DESCRICAO, ler_cid("CID-10-CATEGORIAS.CSV")$CAT),
    setNames(ler_cid("CID-10-SUBCATEGORIAS.CSV")$DESCRICAO, ler_cid("CID-10-SUBCATEGORIAS.CSV")$SUBCAT)
)
rotulo_cid <- c(rotulo_cid, cid_extras[setdiff(names(cid_extras), names(rotulo_cid))])

capitulos <- ler_cid("CID-10-CAPITULOS.CSV") %>%
    transmute(
        # o capítulo III vem com dois espaços antes do traço
        capitulo    = sub("^Cap\\S* ([IVXL]+)\\s+-.*$", "\\1", DESCRICAO),
        capitulo_pt = sub("^Cap\\S* [IVXL]+\\s+-\\s*", "", DESCRICAO),
        ini = cid_numero(CATINIC), fim = cid_numero(CATFIM, fim = TRUE)
    )
capitulo_en <- c(
    "I" = "Certain infectious and parasitic diseases", "II" = "Neoplasms",
    "III" = "Diseases of the blood and blood-forming organs and certain disorders involving the immune mechanism",
    "IV" = "Endocrine, nutritional and metabolic diseases",
    "V" = "Mental and behavioural disorders", "VI" = "Diseases of the nervous system",
    "VII" = "Diseases of the eye and adnexa", "VIII" = "Diseases of the ear and mastoid process",
    "IX" = "Diseases of the circulatory system", "X" = "Diseases of the respiratory system",
    "XI" = "Diseases of the digestive system", "XII" = "Diseases of the skin and subcutaneous tissue",
    "XIII" = "Diseases of the musculoskeletal system and connective tissue",
    "XIV" = "Diseases of the genitourinary system", "XV" = "Pregnancy, childbirth and the puerperium",
    "XVI" = "Certain conditions originating in the perinatal period",
    "XVII" = "Congenital malformations, deformations and chromosomal abnormalities",
    "XVIII" = "Symptoms, signs and abnormal clinical and laboratory findings, not elsewhere classified",
    "XIX" = "Injury, poisoning and certain other consequences of external causes",
    "XX" = "External causes of morbidity and mortality",
    "XXI" = "Factors influencing health status and contact with health services",
    "XXII" = "Codes for special purposes"
)
capitulos$capitulo_en <- unname(capitulo_en[capitulos$capitulo])
stopifnot(nrow(capitulos) == 22, !anyNA(capitulos$capitulo_en))

# A tabela de grupos do DATASUS é aninhada (V01-X59 contém V01-V99, que contém
# V01-V09). O bloco de cada categoria é o MAIS ESTREITO que a contém, o que dá
# uma partição: nenhuma categoria cai em dois blocos.
blocos <- ler_cid("CID-10-GRUPOS.CSV") %>%
    select(CATINIC, CATFIM, DESCRICAO) %>%
    bind_rows(tibble::tibble(CATINIC = "U00", CATFIM = "U49",
                             DESCRICAO = "Designação provisória de novas doenças de etiologia incerta ou uso emergencial")) %>%
    transmute(bloco = paste0(CATINIC, "-", CATFIM), bloco_pt = DESCRICAO,
              ini = cid_numero(CATINIC), fim = cid_numero(CATFIM, fim = TRUE),
              largura = fim - ini)

# Tabela de rótulos para os códigos que aparecem nos dados (montada na seção 5).
rotular_cids <- function(cids) {
    tab <- tibble::tibble(cid = cids, cid3 = substr(cids, 1, 3)) %>%
        mutate(cid_pt = unname(rotulo_cid[cid]), cid3_pt = unname(rotulo_cid[cid3]),
               n3 = cid_numero(cid3))
    # subcategoria que não está na tabela (criada depois de 2008): usa a categoria
    sem_sub <- is.na(tab$cid_pt) & !is.na(tab$cid3_pt)
    if (any(sem_sub)) {
        message("Subcategorias sem rótulo na tabela de 2008 (usando o da categoria): ",
                paste(tab$cid[sem_sub], collapse = ", "))
        tab$cid_pt[sem_sub] <- paste0(tab$cid3_pt[sem_sub], " (", tab$cid[sem_sub], ")")
    }
    pega <- function(ref, n, col, mais_estreito = FALSE) {
        vapply(n, function(x) {
            r <- ref[ref$ini <= x & ref$fim >= x, ]
            if (nrow(r) == 0) return(NA_character_)
            if (mais_estreito) r <- r[which.min(r$largura), ]
            r[[col]][1]
        }, character(1))
    }
    tab %>%
        mutate(
            bloco       = pega(blocos, n3, "bloco", TRUE),
            bloco_pt    = pega(blocos, n3, "bloco_pt", TRUE),
            capitulo    = pega(capitulos, n3, "capitulo"),
            capitulo_pt = pega(capitulos, n3, "capitulo_pt"),
            capitulo_en = pega(capitulos, n3, "capitulo_en")
        ) %>%
        select(-n3)
}

################################################################################
# 4. DOWNLOAD E AGREGAÇÃO, ANO A ANO
# Os microdados de um ano (~1,3 milhão de óbitos) cabem na memória; os 29 anos
# juntos, não. Cada ano é baixado, agregado, conferido e guardado no cache.
################################################################################

processar_ano <- function(ano) {
    cache <- file.path(pasta_cache, paste0("sim_", ano, ".rds"))
    if (file.exists(cache)) return(readRDS(cache))

    geral <- com_tentativas(
        function() load_mortality(dataset = "general", time_period = ano,
                                  states = "all", raw_data = TRUE),
        paste0("SIM DO ", ano)
    )
    fetal <- com_tentativas(
        function() load_mortality(dataset = "fetal", time_period = ano, raw_data = TRUE),
        paste0("SIM DOFET ", ano)
    )

    agregado <- bind_rows(
        agregar(geral, fetal = FALSE, paste0("DO ", ano)),
        agregar(fetal, fetal = TRUE,  paste0("DOFET ", ano))
    ) %>%
        mutate(ano = as.integer(ano), .before = 1)

    # nenhum óbito some na agregação
    if (sum(agregado$obitos) != nrow(geral) + nrow(fetal)) {
        stop(ano, ": a soma agregada (", sum(agregado$obitos), ") difere do número de ",
             "declarações (", nrow(geral) + nrow(fetal), ").", call. = FALSE)
    }
    message(ano, ": ", nrow(geral), " óbitos não fetais, ", nrow(fetal), " fetais, ",
            nrow(agregado), " linhas")
    saveRDS(agregado, cache)
    agregado
}

# Cada ano entra com as colunas de texto já como factor: bind_rows() une os
# níveis, a série inteira (mais de 20 milhões de linhas) ocupa metade da memória
# e o de-para de municípios abaixo atua nos níveis, não em cada linha.
agregado <- purrr::map(anos, function(a) {
    processar_ano(a) %>% mutate(across(c(cod6, cid, sexo, faixa_etaria), factor))
}) %>%
    bind_rows()
total_declaracoes <- sum(agregado$obitos)

################################################################################
# 5. BASE LONGA: RÓTULOS E CONFERÊNCIAS
################################################################################

# --- Municípios ---------------------------------------------------------------
# De-para de códigos antigos do DATASUS que não existem na tabela do IBGE
# (padrão regex -> código de 6 dígitos). Aplicado depois do cache, então mudar
# esta lista não exige baixar de novo.
#   ^3345: de 1996 a 1998 o SIM codificava o município do Rio de Janeiro (330455)
#          por região administrativa (334501-334530). Em 1997, Rio + 3345xx somam
#          50.699 óbitos; em 1999, já sem esses códigos, o Rio sozinho tem 49.979.
#   ^53..: o DF tem um único município, Brasília (530010). Qualquer outro código
#          do DF, menos o de ignorado (530000), é Brasília (mesma regra da base
#          de nascimentos, onde esses códigos aparecem mais).
depara_cod6 <- c("^3345" = "330455", "^53(0[1-9]|[1-9])" = "530010")

# O de-para atua nos níveis do factor (um por código distinto, ~5.600), não nas
# linhas: trocar o nível muda todas as linhas daquele código de uma vez.
niveis <- levels(agregado$cod6)
novos  <- niveis
for (p in names(depara_cod6)) {
    novos[grepl(p, novos)] <- depara_cod6[[p]]
}

# Códigos que continuam fora da tabela do IBGE são erros de digitação na fonte
# (na carga de nov/2026: 17 códigos, 86 óbitos em 29 anos, ex.: 358007, 990014).
# Viram residência ignorada da UF (ou "000000" se os 2 primeiros dígitos não
# são UF). Se passarem de 0,01% dos óbitos, o script para: aí é problema real.
invalido <- !novos %in% municipios$cod6
if (any(invalido)) {
    resumo <- agregado %>%
        filter(cod6 %in% niveis[invalido]) %>%
        mutate(cod6 = as.character(cod6)) %>%
        group_by(cod6) %>%
        summarise(obitos = sum(obitos), anos = paste(range(ano), collapse = "-"), .groups = "drop")
    # a lista vai por message(): mensagens de erro do R são cortadas em ~8 mil caracteres
    message("Códigos de município sem correspondência no IBGE (viram residência ignorada):\n",
            paste(utils::capture.output(print(as.data.frame(resumo))), collapse = "\n"))
    if (sum(resumo$obitos) > 1e-4 * total_declaracoes) {
        stop(nrow(resumo), " códigos de município sem correspondência no IBGE somam ",
             sum(resumo$obitos), " óbitos (mais de 0,01%). Acrescente um de-para em ",
             "`depara_cod6`.", call. = FALSE)
    }
    uf2 <- substr(novos[invalido], 1, 2)
    novos[invalido] <- ifelse(uf2 %in% names(ufs), paste0(uf2, "0000"), "000000")
    rm(resumo, uf2)
}

# Níveis repetidos se fundem; as linhas dos códigos de destino são somadas de
# novo, porque podem repetir a chave. O resto da base fica como está.
destinos <- unique(novos[novos != niveis])
if (length(destinos) > 0) {
    levels(agregado$cod6) <- novos
    destino <- agregado$cod6 %in% destinos
    agregado <- bind_rows(
        agregado[!destino, ],
        agregado[destino, ] %>%
            group_by(ano, cod6, cid, sexo, faixa_etaria, fetal) %>%
            summarise(obitos = sum(obitos), .groups = "drop")
    )
    rm(destino)
}
rm(niveis, novos, invalido, destinos); invisible(gc())
stopifnot(all(levels(agregado$cod6) %in% municipios$cod6))

# --- CID-10 ---------------------------------------------------------------------
cids <- rotular_cids(sort(levels(agregado$cid)))
sem_rotulo <- cids %>% filter(if_any(c(cid_pt, cid3_pt, bloco, capitulo), is.na))
if (nrow(sem_rotulo) > 0) {
    stop("Códigos CID sem rótulo, bloco ou capítulo (acrescente em `cid_extras`): ",
         paste(sem_rotulo$cid, collapse = ", "), call. = FALSE)
}

# Junção por índice, para caber na memória: cod6 e cid viram factor, e cada
# coluna de rótulo é um factor montado indexando uma tabela pequena (uma linha
# por município ou por código CID). Um inner_join comum criaria 13 colunas de
# texto com dezenas de milhões de linhas (vários GB); factor ocupa 4 bytes por
# linha e comprime melhor no .rds.
agregado <- agregado %>% mutate(cod6 = factor(cod6), cid = factor(cid))
i_mun   <- as.integer(agregado$cod6)
i_cid   <- as.integer(agregado$cid)
mun_lev <- municipios[match(levels(agregado$cod6), municipios$cod6), ]
cid_lev <- cids[match(levels(agregado$cid), cids$cid), ]
stopifnot(!anyNA(mun_lev$cod_municipio), !anyNA(cid_lev$cid))
indexar <- function(valores, i) factor(valores)[i]

base <- tibble::tibble(
    ano            = agregado$ano,
    cod_municipio  = indexar(mun_lev$cod_municipio, i_mun),
    municipio      = indexar(mun_lev$municipio, i_mun),
    uf             = indexar(mun_lev$uf, i_mun),
    amazonia_legal = mun_lev$amazonia_legal[i_mun],
    cid            = indexar(cid_lev$cid, i_cid),
    cid_pt         = indexar(cid_lev$cid_pt, i_cid),
    cid3           = indexar(cid_lev$cid3, i_cid),
    cid3_pt        = indexar(cid_lev$cid3_pt, i_cid),
    bloco          = indexar(cid_lev$bloco, i_cid),
    bloco_pt       = indexar(cid_lev$bloco_pt, i_cid),
    capitulo       = indexar(cid_lev$capitulo, i_cid),
    capitulo_pt    = indexar(cid_lev$capitulo_pt, i_cid),
    capitulo_en    = indexar(cid_lev$capitulo_en, i_cid),
    sexo           = factor(agregado$sexo),
    faixa_etaria   = factor(agregado$faixa_etaria,
                            levels = c(rotulos_faixa, "ignorada", "nao_se_aplica")),
    fetal          = agregado$fetal,
    obitos         = agregado$obitos
)
rm(agregado, i_mun, i_cid); invisible(gc())

base <- base %>% arrange(ano, cod_municipio, cid, sexo, faixa_etaria, fetal)

# --- Conferências: nada é gravado se alguma falhar -------------------------------
ufs_por_ano <- base %>%
    filter(uf != "Ignorada") %>%
    group_by(ano) %>%
    summarise(n = n_distinct(uf), .groups = "drop")

stopifnot(
    "algum óbito se perdeu nas junções" = sum(base$obitos) == total_declaracoes,
    "há NA na base"                     = !anyNA(base),
    "chave duplicada"                   = !vctrs::vec_duplicate_any(
        base[c("ano", "cod_municipio", "cid", "sexo", "faixa_etaria", "fetal")]),
    "falta algum ano do manifest"       = setequal(unique(base$ano), anos),
    "algum ano sem as 27 UFs"           = all(ufs_por_ano$n == 27)
)

if (file.exists(arquivo_saida) && !forcar_atualizacao) {
    anos_salvos <- unique(readRDS(arquivo_saida)$ano)
    perdidos <- setdiff(anos_salvos, base$ano)
    if (length(perdidos) > 0) {
        stop("A base nova perde anos que a salva tinha: ", paste(perdidos, collapse = ", "),
             ". Use forcar_atualizacao <- TRUE se for intencional.", call. = FALSE)
    }
}

# xz em vez do gzip padrão: o Brasil de 2022 sozinho dá ~950 mil linhas e 5,6 MB
# em gzip (3,5 MB em xz); a série inteira em gzip passaria do limite de 100 MB
# por arquivo do GitHub. Ler um .rds em xz é um pouco mais lento, só isso.
saveRDS(base, arquivo_saida, compress = "xz")
if (file.size(arquivo_saida) > 95e6) {
    warning("O .rds tem ", round(file.size(arquivo_saida) / 1e6), " MB, perto do limite de ",
            "100 MB do GitHub. Considere faixas etárias mais largas (limites_faixa).",
            call. = FALSE)
}

cat("\nBASE -> linhas:", format(nrow(base), big.mark = ".", decimal.mark = ","),
    "| anos:", min(base$ano), "a", max(base$ano),
    "| municípios:", n_distinct(base$cod_municipio),
    "| códigos CID:", n_distinct(base$cid),
    "| óbitos:", format(sum(base$obitos), big.mark = ".", decimal.mark = ","), "\n")
cat("Óbitos com residência ignorada:", format(sum(base$obitos[base$municipio == "Ignorado"]),
                                               big.mark = ".", decimal.mark = ","), "\n")
cat("Só Amazônia Legal -> linhas:", format(sum(base$amazonia_legal), big.mark = ".", decimal.mark = ","), "\n")
cat("Memória (MB):", round(as.numeric(utils::object.size(base)) / 1e6),
    "| arquivo .rds (MB):", round(file.size(arquivo_saida) / 1e6, 1), "\n")

################################################################################
# 6. GRUPOS DOS APPS
# Agrupamentos que os apps mostram e que NÃO são um nível da CID: se sobrepõem
# (transporte está dentro de acidentes, diabetes dentro de endócrinas). Vão num
# CSV grupo x cid, que o export junta pela coluna `cid`. Faixas por categoria
# (3 caracteres) ou subcategoria (4); "D649" é a subcategoria D64.9.
# Capítulos não entram aqui: já são coluna da base.
# Comunicáveis e não comunicáveis seguem a lista do datazoom.amazonia (t_*),
# corrigida para faixas de categoria.
################################################################################

grupos <- tibble::tribble(
    ~grupo,              ~grupo_pt,                                   ~grupo_en,                            ~faixas,
    "comunicaveis",      "Doenças comunicáveis",                      "Communicable diseases",              "A00-B99, G00-G04, N70-N73, J00-J06, J10-J18, J20-J22, H65-H66, O00-O99, P00-P96, E00-E02, E40-E46, E50-E64, D50-D53, D649",
    "nao_comunicaveis",  "Doenças não comunicáveis",                  "Non-communicable diseases",          "C00-C97, D00-D48, D55-D648, D65-D89, E03-E07, E10-E16, E20-E34, E65-E88, F01-F99, G06-G98, H00-H61, H68-H93, I00-I99, J30-J98, K00-K92, N00-N64, N75-N98, L00-L98, M00-M99, Q00-Q99",
    "diabetes",          "Diabetes mellitus",                         "Diabetes mellitus",                  "E10-E14",
    "acidentes",         "Acidentes",                                 "Accidents",                          "V01-X59",
    "transporte",        "Acidentes de transporte",                   "Transport accidents",                "V01-V99",
    "pedestre",          "Pedestre em acidente de transporte",        "Pedestrian in transport accident",   "V01-V09",
    "ciclista",          "Ciclista em acidente de transporte",        "Cyclist in transport accident",      "V10-V19",
    "motociclista",      "Motociclista em acidente de transporte",    "Motorcyclist in transport accident", "V20-V29",
    "autoprovocadas",    "Lesões autoprovocadas voluntariamente",     "Intentional self-harm",              "X60-X84",
    "agressoes",         "Agressões",                                 "Assault",                            "X85-Y09",
    "malaria",           "Malária",                                   "Malaria",                            "B50-B54",
    "aids",              "Doença pelo HIV",                           "HIV disease",                        "B20-B24",
    "cancer_mama",       "Neoplasia maligna da mama",                 "Malignant neoplasm of breast",       "C50",
    "cancer_colo_utero", "Neoplasia maligna do colo do útero",        "Malignant neoplasm of cervix uteri", "C53",
    "materna",           "Morte materna (O00-O95, O98-O99)",          "Maternal death (O00-O95, O98-O99)",  "O00-O95, O98-O99",
    "covid",             "COVID-19",                                  "COVID-19",                           "B342, U071, U072"
)
# COVID-19: no Brasil, o SIM codifica a causa básica como B34.2 (infecção por
# coronavírus), por orientação do Ministério da Saúde; U07.1 quase não aparece.
# B34.2 também pega os poucos óbitos por outros coronavírus antes de 2020.

cids_base <- levels(base$cid)
grupos_cid <- grupos %>%
    mutate(cid = purrr::map(faixas, ~ cids_base[em_faixas(cids_base, .x)])) %>%
    select(-faixas) %>%
    tidyr::unnest(cid) %>%
    arrange(grupo, cid)

vazios <- setdiff(grupos$grupo, grupos_cid$grupo)
if (length(vazios) > 0) {
    stop("Grupos sem nenhum código na base: ", paste(vazios, collapse = ", "), call. = FALSE)
}
readr::write_csv(grupos_cid, arquivo_grupos)
cat("Grupos ->", nrow(grupos), "grupos,", nrow(grupos_cid), "linhas em", arquivo_grupos, "\n")

################################################################################
# 7. CONFERÊNCIA COM OS ARQUIVOS DOINF, DOMAT E DOEXT (último ano)
# Esses arquivos são recortes da declaração de óbito que o DATASUS publica à
# parte. A base não os usa: infantil, materna e externa saem dela por idade e
# CID. Aqui só comparamos os totais. Diferença pequena é esperada (definições e
# datas de extração não são idênticas); diferença grande indica erro na idade
# ou na CID. Não impede gravar.
################################################################################

if (conferir_subarquivos) {
    ano_c <- max(anos)
    da_base <- base %>% filter(ano == ano_c, !fetal)
    comparacoes <- list(
        infant          = c("Infantil (<1 ano)", sum(da_base$obitos[da_base$faixa_etaria == "<1"])),
        # o DOMAT não traz O96-O97 (morte materna tardia): compara com o grupo `materna`
        maternal        = c("Materna (O00-O95, O98-O99)",
                            sum(da_base$obitos[as.character(da_base$cid) %in%
                                                   grupos_cid$cid[grupos_cid$grupo == "materna"]])),
        external_causes = c("Causas externas (cap. XX)", sum(da_base$obitos[da_base$capitulo == "XX"]))
    )
    cat("\nConferência", ano_c, "com os arquivos do DATASUS:\n")
    for (ds in names(comparacoes)) {
        arquivo <- tryCatch(
            com_tentativas(function() load_mortality(dataset = ds, time_period = ano_c, raw_data = TRUE),
                           paste(ds, ano_c), tentativas = 2),
            error = function(e) NULL
        )
        rotulo <- comparacoes[[ds]][1]
        n_base <- as.numeric(comparacoes[[ds]][2])
        if (is.null(arquivo)) {
            cat(" ", rotulo, ": não foi possível baixar o arquivo\n")
            next
        }
        dif <- 100 * (n_base - nrow(arquivo)) / nrow(arquivo)
        cat(sprintf("  %-27s base %8s | arquivo %8s | diferença %+.1f%%\n", rotulo,
                    format(n_base, big.mark = ".", decimal.mark = ","), format(nrow(arquivo), big.mark = ".", decimal.mark = ","), dif))
        if (abs(dif) > 5) warning(rotulo, ": diferença de ", round(dif, 1), "% em ", ano_c, call. = FALSE)
    }
}
