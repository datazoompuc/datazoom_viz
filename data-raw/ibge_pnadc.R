################################################################################
##
##  PNADC — Script de geração dos datasets do site Data Zoom Amazônia
##  Fonte: PNAD Contínua Trimestral (IBGE) via pacote datazoom.social
##
##  Datasets gerados (UM script gera as 3 bases, sem base combinada):
##    data/ibge_pnadc_taxas_base.rds       — taxas do mercado de trabalho (base nova)
##    data/ibge_pnadc_atividades_base.rds  — atividades CNAE x setor (base nova)
##    data/ibge_pnadc_ocupacoes_base.rds   — ocupacoes COD x setor (base nova)
##    data/ibge_pnadc_taxas.rds, _atividades.rds, _ocupacoes.rds — bases largas
##      antigas, mantidas enquanto os apps Shiny atuais ainda as leem
##    data/ibge_pnadc_taxas_dic.csv        — dicionario da base larga de taxas
##
##  CHAVES (uma linha por chave):
##    taxas:       nivel x cod_territorio x recorte x categoria_pt x ano x trimestre
##    atividades:  a mesma chave + setor
##    ocupacoes:   a mesma chave + setor
##
##  ── COMO ATUALIZAR ──────────────────────────────────────────────────────────
##
##  !! IMPORTANTE — DEFLATOR:
##  A PNADC revisa retroativamente os deflatores a cada nova divulgação.
##  Por isso, a cada atualização é necessário REBAIXAR TODOS os trimestres
##  (não apenas o mais recente), do contrário as séries históricas ficam
##  inconsistentes. Não reutilize arquivos .rds de runs anteriores.
##
##  Passo a passo:
##
##  1. BAIXAR DADOS (Seção 1 abaixo)
##     - Ajuste `source_path` para uma pasta onde os .rds serão salvos
##     - Execute o bloco "SEÇÃO 1 — DOWNLOAD" para baixar todos os trimestres
##     - Isso pode demorar bastante (vários GB de dados brutos)
##
##  2. GERAR DATASET DEMOGRÁFICO — ibge_pnadc_taxas (Seção 2)
##     - Execute a "SEÇÃO 2 — DATASET DEMOGRÁFICO"
##     - Gera: ibge_pnadc_taxas.rds e ibge_pnadc_taxas_base.rds
##
##  3. GERAR DATASETS CNAE/COD/ATIVIDADES (Seção 3)
##     - Execute a "SEÇÃO 3 — DATASETS CNAE / COD / ATIVIDADES"
##     - Gera: ibge_pnadc_atividades.rds, ibge_pnadc_ocupacoes.rds e as duas _base.rds
##
##  OBS:  Execute as seções 2 e 3 de forma independente — elas redefinem
##  funções com o mesmo nome (describe_brazil etc.) de forma propositada.
##  Rodar o script inteiro de uma vez também funciona.
##
################################################################################

# ── Pacotes ───────────────────────────────────────────────────────────────────

library(tidyverse)
library(haven)
library(tibble)
library(zoo)
library(tidyr)
library(magrittr)
library(datazoom.social)  # instalar do GitHub se não estiver atualizado com devtools::install_github("datazoompuc/datazoom.social")

# ── SEÇÃO 1 — DOWNLOAD ───────────────────────────────────────────────────────
#
#  Ajuste o caminho abaixo para onde os arquivos brutos serão salvos.
#  Execute este bloco UMA VEZ por atualização (demora bastante).
#
#  Sempre baixe TODOS os trimestres disponíveis (não só o novo),
#  pois o deflator é revisado retroativamente a cada divulgação.

source_path <- Sys.getenv("PNADC_SOURCE", "F:/PNADC/load_pnadc DZ")
# pasta de saida (no Actions vem de PNADC_OUT; manualmente continua "data")
out_dir <- Sys.getenv("PNADC_OUT", "data")

# No Actions, cada job baixa os trimestres de UM ano (PNADC_ANO e PNADC_TRIS, ex. "1,2,3"),
# um trimestre por vez para caber na memoria. Manualmente continua baixando tudo.
# ── Robustez do download (item 4 da skill limpeza_bases) ─────────────────────

# 1) rodar da raiz do repositorio
if (!dir.exists("data") || !dir.exists("data-raw")) {
    stop("Rode este script da raiz do repositorio datazoom_viz (setwd(\"caminho/para/datazoom_viz\")).")
}
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(source_path, recursive = TRUE, showWarnings = FALSE)

# 2) o pacote instalado precisa ter a funcao usada
if (!exists("load_pnadc", envir = asNamespace("datazoom.social"))) {
    stop("O pacote datazoom.social instalado nao tem load_pnadc(). Atualize com ",
         "remotes::install_github(\"datazoompuc/datazoom.social\")")
}

# 3) repete cada consulta com pausa crescente: o FTP do IBGE as vezes recusa ou corta a conexao
com_tentativas <- function(expr_fun, tentativas = 4, pausa = 30) {
    for (i in seq_len(tentativas)) {
        ok <- tryCatch({ expr_fun(); TRUE }, error = function(e) {
            message("  tentativa ", i, " falhou: ", conditionMessage(e))
            FALSE
        })
        if (ok) return(invisible(TRUE))
        if (i < tentativas) Sys.sleep(pausa * i)
    }
    stop("O download falhou depois de ", tentativas, " tentativas.")
}

# 4) cada trimestre baixado e conferido; se a conferencia falhar, o arquivo e apagado
#    (nada de arquivo pela metade no cache) e o download e repetido
baixa_trimestre <- function(ano, tri) {
    arquivo <- file.path(source_path, sprintf("pnadc_%d_%d.rds", ano, tri))
    com_tentativas(function() {
        load_pnadc(save_to = source_path, ano, quarters = tri, raw_data = FALSE, panel = "none")
        if (!file.exists(arquivo)) stop("arquivo nao foi gerado: ", basename(arquivo))
        d <- readr::read_rds(arquivo)
        ok <- nrow(d) > 0 && all(d$Ano == ano) && all(d$Trimestre == tri)
        if (!ok) { file.remove(arquivo); stop("arquivo vazio ou de outro trimestre: ", basename(arquivo)) }
    })
}

# No Actions, cada job baixa os trimestres de UM ano (PNADC_ANO e PNADC_TRIS, ex. "1,2,3"),
# um trimestre por vez para caber na memoria. Manualmente continua baixando tudo.
if (nzchar(Sys.getenv("PNADC_ANO"))) {
    for (tri in as.integer(strsplit(Sys.getenv("PNADC_TRIS"), ",")[[1]])) {
        baixa_trimestre(as.integer(Sys.getenv("PNADC_ANO")), tri)
    }
} else {
    com_tentativas(function() {
        load_pnadc(save_to = source_path, 2012:as.integer(format(Sys.Date(), "%Y")),
                   raw_data = FALSE, panel = "none")
    }, pausa = 60)
}

# Lê a lista de arquivos baixados
files <- list.files(source_path, pattern = "*.rds", full.names = TRUE)


# ── BASES NOVAS (formato dos apps em JavaScript) ─────────────────────────────
#
#  Alem das bases largas antigas (ibge_pnadc_taxas.rds, _atividades.rds e
#  _ocupacoes.rds, que os apps Shiny atuais ainda leem), o script grava as
#  3 bases novas, com o nome terminado em _base:
#
#    ibge_pnadc_taxas_base.rds       chave: nivel x cod_territorio x recorte x categoria_pt x ano x trimestre
#    ibge_pnadc_atividades_base.rds  chave: a mesma + setor   (recorte "todos" ou "atividade_cnae")
#    ibge_pnadc_ocupacoes_base.rds   chave: a mesma + setor   (recorte "todos" ou "ocupacao_cod")
#
#  Uma linha por chave, rotulos PT/EN dentro da propria base (sem dicionario CSV)
#  e os indicadores em colunas (37 indicadores; em linhas seriam ~10 milhoes de
#  linhas so nas atividades). Detalhes em data-raw/README_pnadc_data.md.

indicadores_pnadc <- c(
    "pia", "ocupado", "desocupado", "formal", "informal", "fora_forca_trab",
    "forca_trab", "idade_de_trabalhar", "pea", "desempregado", "desalentado",
    "nem_nem", "empregado_sc", "empregado_cc", "conta_propria",
    "conta_propria_contrib", "conta_propria_nao_contrib", "empregador",
    "militar_estatutario", "home_office", "rendimento_habitual_real",
    "taxa_participacao", "taxa_ocupacao", "taxa_desemprego",
    "taxa_informalidade", "taxa_desalento", "taxa_nem_nem",
    "prop_empregado_sc", "prop_empregado_cc", "prop_conta_propria",
    "prop_conta_propria_contrib", "prop_conta_propria_nao_contrib",
    "prop_empregador", "prop_militar_estatutario", "prop_home_office",
    "rendimento_medio", "massa_salarial"
)

# territorios: nome como aparece em `group` -> nivel, codigo e rotulos PT/EN
ufs_pnadc <- tibble::tribble(
    ~sigla, ~cod_uf, ~nome,
    "RO", "11", "Rondônia", "AC", "12", "Acre", "AM", "13", "Amazonas",
    "RR", "14", "Roraima", "PA", "15", "Pará", "AP", "16", "Amapá",
    "TO", "17", "Tocantins", "MA", "21", "Maranhão", "PI", "22", "Piauí",
    "CE", "23", "Ceará", "RN", "24", "Rio Grande do Norte", "PB", "25", "Paraíba",
    "PE", "26", "Pernambuco", "AL", "27", "Alagoas", "SE", "28", "Sergipe",
    "BA", "29", "Bahia", "MG", "31", "Minas Gerais", "ES", "32", "Espírito Santo",
    "RJ", "33", "Rio de Janeiro", "SP", "35", "São Paulo", "PR", "41", "Paraná",
    "SC", "42", "Santa Catarina", "RS", "43", "Rio Grande do Sul",
    "MS", "50", "Mato Grosso do Sul", "MT", "51", "Mato Grosso",
    "GO", "52", "Goiás", "DF", "53", "Distrito Federal"
)

territorios_pnadc <- dplyr::bind_rows(
    tibble::tribble(
        ~group, ~nivel, ~cod_territorio, ~territorio_pt, ~territorio_en,
        "Brasil", "brasil", "BR", "Brasil", "Brazil",
        "Norte", "regiao", "norte", "Norte", "North",
        "Nordeste", "regiao", "nordeste", "Nordeste", "Northeast",
        "Centro-Oeste", "regiao", "centro_oeste", "Centro-Oeste", "Center-West",
        "Sudeste", "regiao", "sudeste", "Sudeste", "Southeast",
        "Sul", "regiao", "sul", "Sul", "South",
        "Amazônia Legal", "amazonia_legal", "amazonia_legal",
        "Amazônia Legal", "Legal Amazon",
        "Fora da Amazônia Legal", "amazonia_legal", "fora_amazonia_legal",
        "Fora da Amazônia Legal", "Outside the Legal Amazon"
    ) %>% dplyr::mutate(cod_uf = NA_character_, amazonia_legal = NA),
    ufs_pnadc %>%
        dplyr::transmute(
            group = sigla, nivel = "uf", cod_territorio = sigla,
            territorio_pt = nome, territorio_en = nome, cod_uf = cod_uf,
            amazonia_legal = cod_uf %in% c("11", "12", "13", "14", "15", "16", "17", "21", "51")
        )
)

# rotulos em ingles das categorias (composicao demografica, atividades e ocupacoes)
rotulos_en_pnadc <- tibble::tibble(
  pt = c(
    "Todos",
    "Homem",
    "Mulher",
    "Sem instrução",
    "Administração pública, defesa e seguridade social",
    "Alimentos, bebidas e fumo",
    "Artes, cultura, esportes e recreação",
    "Atividades profissionais, científicas e técnicas",
    "Automóveis e equipamentos de transporte",
    "Comércio",
    "Construção",
    "Educação",
    "Eletrônicos, máquinas e equipamentos",
    "Estadia e turismo",
    "Madeira, celulose e papel",
    "Móveis",
    "Organizações religiosas, sindicais e patronais",
    "Outros",
    "Pecuária e criação de animais",
    "Pesca, caça e aquicultura",
    "Produtos de metal, minerais não-metálicos e metalurgia",
    "Químicos, farmacêuticos, borracha e plástico",
    "Saúde e assistência social",
    "Segurança e edifícios",
    "Serviços de alimentação",
    "Serviços de informação e comunicação",
    "Serviços domésticos",
    "Serviços financeiros e de seguros",
    "Serviços jurídicos",
    "Serviços pessoais (cabelereiros, lavanderias, etc.)",
    "Terceirização de mão-de-obra",
    "Transporte e correio",
    "Têxtil, vestuário, couro e calçados",
    "Administradores e especialista em gestão",
    "Ambulantes",
    "Apoio administrativo",
    "Artesões e artes gráficas",
    "Atendimento direto ao público",
    "Cientistas e engenheiros",
    "Coletores de lixo",
    "Dirigentes e gerentes",
    "Domésticos",
    "Escriturários",
    "Extrativistas florestais",
    "Montadores e condutores de veículos",
    "Operários da construção, metalurgia e indústria",
    "Operários de processamento e instalações",
    "Pecuaristas e criadores de animais",
    "Profissionais da saúde",
    "Profissionais de segurança",
    "Profissionais do ensino",
    "Profissionais em alimentação",
    "Serviços de TI e comunicação",
    "Serviços e cuidados pessoais",
    "Serviços financeiros e administrativos",
    "Trabalhadores no governo",
    "Técnicos de eletricidade e eletrônica",
    "Vendedores"
  ),
  en = c(
    "All",
    "Male",
    "Female",
    "No schooling",
    "Public administration, defense and social security",
    "Food, beverages and tobacco",
    "Arts, culture, sports and recreation",
    "Professional, scientific and technical activities",
    "Motor vehicles and transport equipment",
    "Trade",
    "Construction",
    "Education",
    "Electronics, machinery and equipment",
    "Accommodation and tourism",
    "Wood, pulp and paper",
    "Furniture",
    "Religious, labor and employer organizations",
    "Others",
    "Livestock and animal breeding",
    "Fishing, hunting and aquaculture",
    "Metal products, non-metallic minerals and metallurgy",
    "Chemicals, pharmaceuticals, rubber and plastics",
    "Health and social assistance",
    "Security and buildings",
    "Food services",
    "Information and communication services",
    "Domestic services",
    "Financial and insurance services",
    "Legal services",
    "Personal services (hairdressers, laundries, etc.)",
    "Labor outsourcing",
    "Transport and postal services",
    "Textiles, clothing, leather and footwear",
    "Administrators and management specialists",
    "Street vendors",
    "Administrative support",
    "Craftspeople and graphic arts",
    "Customer service workers",
    "Scientists and engineers",
    "Waste collectors",
    "Directors and managers",
    "Domestic workers",
    "Clerks",
    "Forest extractivists",
    "Assemblers and vehicle drivers",
    "Construction, metallurgy and industry workers",
    "Processing and plant operators",
    "Livestock farmers and breeders",
    "Health professionals",
    "Security professionals",
    "Teaching professionals",
    "Food professionals",
    "IT and communication services",
    "Personal services and care",
    "Financial and administrative services",
    "Government workers",
    "Electrical and electronics technicians",
    "Sales workers"
  )
)
stopifnot(length(rotulos_en_pnadc$pt) == length(rotulos_en_pnadc$en))

traduz_categoria_pnadc <- function(x) {
    en <- rotulos_en_pnadc$en[match(enc2utf8(x), enc2utf8(rotulos_en_pnadc$pt))]
    # faixas de idade e de estudo seguem um padrao
    en <- ifelse(grepl("^Entre ", x), gsub("^Entre ([0-9]+) e ([0-9]+) anos$", "\\1 to \\2 years", x), en)
    en <- ifelse(grepl("^[0-9]+ anos ou mais$", x), gsub("^([0-9]+) anos ou mais$", "\\1 years or older", x), en)
    en <- ifelse(grepl("^[0-9]+ a [0-9]+ anos de estudo$", x),
                 gsub("^([0-9]+) a ([0-9]+) anos de estudo$", "\\1 to \\2 years of schooling", x), en)
    en <- ifelse(grepl("^[0-9]+ ou mais anos de estudo$", x),
                 gsub("^([0-9]+) ou mais anos de estudo$", "\\1 or more years of schooling", x), en)
    en
}

setores_pnadc <- tibble::tribble(
    ~setor, ~setor_pt, ~setor_en,
    "todos", "Todos", "All",
    "formal", "Formal", "Formal",
    "informal", "Informal", "Informal",
    "publico", "Público", "Public",
    "privado", "Privado", "Private"
)

# Transforma a base larga (uma das 3) na base nova. tipo: "taxas", "atividades" ou "ocupacoes"
monta_base_pnadc <- function(dat, tipo) {
    stopifnot(tipo %in% c("taxas", "atividades", "ocupacoes"))
    dat <- dplyr::ungroup(dat)

    # recorte: que tipo de categoria a linha descreve
    if (tipo == "taxas") {
        dat <- dat %>%
            mutate(recorte = case_when(
                !is.na(sexo) ~ "sexo",
                !is.na(faixa_idade) ~ "faixa_idade",
                !is.na(faixa_educ) ~ "faixa_educ",
                TRUE ~ "todos"
            ))
    } else {
        extra <- if (tipo == "atividades") "atividade_cnae" else "ocupacao_cod"
        dat <- dat %>% mutate(recorte = ifelse(id == "All", "todos", extra))
    }

    dat <- dat %>%
        rename(ano = Ano, trimestre = Trimestre, categoria_pt = composicao_demografica) %>%
        mutate(ano = as.integer(ano), trimestre = as.integer(trimestre)) %>%
        left_join(territorios_pnadc, by = "group") %>%
        mutate(categoria_en = traduz_categoria_pnadc(categoria_pt))

    chave <- c("nivel", "cod_territorio", "recorte", "categoria_pt", "ano", "trimestre")
    dimensoes <- c("nivel", "cod_territorio", "territorio_pt", "territorio_en",
                   "cod_uf", "amazonia_legal", "recorte", "categoria_pt", "categoria_en")

    if (tipo != "taxas") {
        dat <- dat %>% left_join(setores_pnadc, by = "setor")
        chave <- c(chave, "setor")
        dimensoes <- c(dimensoes, "setor", "setor_pt", "setor_en")
        if (anyNA(dat$setor_pt)) stop("Setor sem rotulo em ", tipo)
    }

    dat <- dat %>% select(all_of(c(dimensoes, "ano", "trimestre", indicadores_pnadc)))

    # conferencias: nada disso pode passar em silencio
    if (anyNA(dat$nivel)) {
        stop("Territorio sem correspondencia na tabela de territorios: ",
             paste(unique(setdiff(dat$territorio_pt, NA)), collapse = ", "))
    }
    if (anyNA(dat$categoria_pt) || anyNA(dat$territorio_pt)) stop("Rotulo PT vazio em ", tipo)
    if (anyDuplicated(dat[, chave]) > 0) stop("Chave duplicada na base ", tipo)
    sem_en <- unique(dat$categoria_pt[is.na(dat$categoria_en)])
    if (length(sem_en) > 0) {
        message("Aviso: categoria sem traducao para EN (usa o PT): ", paste(sem_en, collapse = "; "))
        dat$categoria_en <- dplyr::coalesce(dat$categoria_en, dat$categoria_pt)
    }
    n_ufs <- dat %>% filter(nivel == "uf") %>% distinct(cod_territorio) %>% nrow()
    if (n_ufs != 27) stop("Esperava 27 UFs e encontrei ", n_ufs, " em ", tipo)
    if (any(is.infinite(dat$taxa_desemprego))) stop("Taxa de desemprego infinita em ", tipo)

    dat %>% arrange(across(all_of(chave)))
}

# Grava a base nova e confere que ela nao perde trimestres da que ja estava salva
grava_base_pnadc <- function(base, nome, out_dir) {
    caminho <- file.path(out_dir, paste0("ibge_pnadc_", nome, "_base.rds"))
    if (file.exists(caminho)) {
        antiga <- readr::read_rds(caminho) %>% distinct(ano, trimestre)
        nova <- base %>% distinct(ano, trimestre)
        perdidos <- dplyr::anti_join(antiga, nova, by = c("ano", "trimestre"))
        if (nrow(perdidos) > 0) {
            stop("A base nova perderia trimestres que a salva tinha (ex.: ",
                 perdidos$ano[1], "-T", perdidos$trimestre[1], "). Nada foi gravado.")
        }
    }
    base <- dplyr::mutate(base, dplyr::across(where(is.character), enc2utf8))
    readr::write_rds(base, caminho, compress = "gz")
    message(nome, "_base: ", nrow(base), " linhas, ", dplyr::n_distinct(base$ano), " anos, ",
            "ate ", max(base$ano), "-T", max(base$trimestre[base$ano == max(base$ano)]))
}


# ── SEÇÃO 2 — DATASET DEMOGRÁFICO ────────────────────────────────────────────
#
#  Gera ibge_pnadc_taxas.rds.
#  Recortes: Brasil, regiões, Amazônia Legal, UFs × Todos/Sexo/Faixa etária/Escolaridade.

# function that calculates summary statistics by grouping variable

describe_pnad <- function(df) {
    
    # calculando numeros absolutos
    
    df <- df %>%
        rename("peso" = V1028) %>%
        mutate( # so that the ratios make sense
            nem_nem = nem_nem * pia,
            desalentado = desalentado * pia) %>%
        group_by(Ano, Trimestre, .add = TRUE) %>%
        summarise(
            across(
                c("pia", "ocupado", "desocupado", "formal",
                  "informal", "fora_forca_trab", "forca_trab",
                  "idade_de_trabalhar", "pea", "desempregado",
                  "desalentado", "nem_nem", "empregado_sc",
                  "empregado_cc", "conta_propria", "conta_propria_contrib",
                  "conta_propria_nao_contrib", "empregador",
                  "militar_estatutario", "home_office",
                  "rendimento_habitual_real"),
                ~ sum(. * peso, na.rm = TRUE)
            )
        )
        
     # calculando taxas
        
    df <- df %>%
        mutate(
            # pnad trabalho
            taxa_participacao = pea/pia,
            taxa_ocupacao = ocupado/pia,
            taxa_desemprego = desempregado/forca_trab,
            taxa_informalidade = informal/ocupado,
            taxa_desalento = desalentado/pia,
            taxa_nem_nem = nem_nem/pia,
            # pnad insercao
            prop_empregado_sc = empregado_sc/ocupado,
            prop_empregado_cc = empregado_cc/ocupado,
            prop_conta_propria = conta_propria/ocupado,
            prop_conta_propria_contrib = conta_propria_contrib/ocupado,
            prop_conta_propria_nao_contrib = conta_propria_nao_contrib/ocupado,
            prop_empregador = empregador/ocupado,
            prop_militar_estatutario = militar_estatutario/ocupado,
            prop_home_office = home_office/ocupado,
            # renda
            rendimento_medio = rendimento_habitual_real/ocupado,
            massa_salarial = rendimento_habitual_real
        )
    
    return(df)
}

# All of Brazil

describe_brazil <- function(df) {
    df1 <- df %>%
        describe_pnad() %>%
        mutate(
            group = "Brasil",
            composicao_demografica = "Todos"
        )
    
    df2 <- df %>%
        tidyr::drop_na(sexo) %>%
        group_by(sexo) %>%
        describe_pnad() %>%
        mutate(
            group = "Brasil",
            composicao_demografica = sexo
        )
    
    df3 <- df %>%
        tidyr::drop_na(faixa_idade) %>%
        group_by(faixa_idade) %>%
        describe_pnad() %>%
        mutate(
            group = "Brasil",
            composicao_demografica = faixa_idade
        )
    
    df4 <- df %>%
        tidyr::drop_na(faixa_educ) %>%
        group_by(faixa_educ) %>%
        describe_pnad() %>%
        mutate(
            group = "Brasil",
            composicao_demografica = faixa_educ
        )
    
    bind_rows(
        df1, df2, df3, df4
    )
}

# By region

describe_region <- function(df) {
    df1 <- df %>%
        tidyr::drop_na(regiao) %>%
        group_by(regiao) %>%
        describe_pnad() %>%
        mutate(
            group = regiao,
            composicao_demografica = "Todos"
        )
    
    df2 <- df %>%
        tidyr::drop_na(regiao, sexo) %>%
        group_by(regiao, sexo) %>%
        describe_pnad() %>%
        mutate(
            group = regiao,
            composicao_demografica = sexo
        )
    
    df3 <- df %>%
        tidyr::drop_na(regiao, faixa_idade) %>%
        group_by(regiao, faixa_idade) %>%
        describe_pnad() %>%
        mutate(
            group = regiao,
            composicao_demografica = faixa_idade
        )
    
    df4 <- df %>%
        tidyr::drop_na(regiao, faixa_educ) %>%
        group_by(regiao, faixa_educ) %>%
        describe_pnad() %>%
        mutate(
            group = regiao,
            composicao_demografica = faixa_educ
        )
    
    bind_rows(
        df1, df2, df3, df4
    )
}

# By legal amazon

describe_amazon <- function(df) {
    df <- df %>%
        mutate(legal_amazon = ifelse(UF %in% c(11, 12, 13, 14, 15, 16, 17, 21, 51),
                                     "Amaz\u00f4nia Legal", "Fora da Amaz\u00f4nia Legal"))
    
    df1 <- df %>%
        tidyr::drop_na(legal_amazon) %>%
        group_by(legal_amazon) %>%
    describe_pnad() %>%
        mutate(
            group = legal_amazon,
            composicao_demografica = "Todos"
        )
    
    df2 <- df %>%
        tidyr::drop_na(legal_amazon, sexo) %>%
        group_by(legal_amazon, sexo) %>%
        describe_pnad() %>%
        mutate(
            group = legal_amazon,
            composicao_demografica = sexo
        )
    
    df3 <- df %>%
        tidyr::drop_na(legal_amazon, faixa_idade) %>%
        group_by(legal_amazon, faixa_idade) %>%
        describe_pnad() %>%
        mutate(
            group = legal_amazon,
            composicao_demografica = faixa_idade
        )
    
    df4 <- df %>%
        tidyr::drop_na(legal_amazon, faixa_educ) %>%
        group_by(legal_amazon, faixa_educ) %>%
        describe_pnad() %>%
        mutate(
            group = legal_amazon,
            composicao_demografica = faixa_educ
        )
    
    bind_rows(
        df1, df2, df3, df4
    )
}

# By state

describe_states <- function(df) {
    df <- df %>%
        dplyr::mutate(
            sigla_uf = dplyr::case_match(
                UF,
                11 ~ "RO",
                12 ~ "AC",
                13 ~ "AM",
                14 ~ "RR",
                15 ~ "PA",
                16 ~ "AP",
                17 ~ "TO",
                21 ~ "MA",
                22 ~ "PI",
                23 ~ "CE",
                24 ~ "RN",
                25 ~ "PB",
                26 ~ "PE",
                27 ~ "AL",
                28 ~ "SE",
                29 ~ "BA",
                31 ~ "MG",
                32 ~ "ES",
                33 ~ "RJ",
                35 ~ "SP",
                41 ~ "PR",
                42 ~ "SC",
                43 ~ "RS",
                50 ~ "MS",
                51 ~ "MT",
                52 ~ "GO",
                53 ~ "DF"
            )
        )
    
    df1 <- df %>%
        tidyr::drop_na(sigla_uf) %>%
        group_by(sigla_uf) %>%
    describe_pnad() %>%
        mutate(
            group = sigla_uf,
            composicao_demografica = "Todos"
        )
    
    df2 <- df %>%
        tidyr::drop_na(sigla_uf, sexo) %>%
        group_by(sigla_uf, sexo) %>%
        describe_pnad() %>%
        mutate(
            group = sigla_uf,
            composicao_demografica = sexo
        )
    
    df3 <- df %>%
        tidyr::drop_na(sigla_uf, faixa_idade) %>%
        group_by(sigla_uf, faixa_idade) %>%
        describe_pnad() %>%
        mutate(
            group = sigla_uf,
            composicao_demografica = faixa_idade
        )
    
    df4 <- df %>%
        tidyr::drop_na(sigla_uf, faixa_educ) %>%
        group_by(sigla_uf, faixa_educ) %>%
        describe_pnad() %>%
        mutate(
            group = sigla_uf,
            composicao_demografica = faixa_educ
        )
    
    bind_rows(
        df1, df2, df3, df4
    )
}

# Running all of the above

describe_quarter <- function(df) {
    df1 <- describe_brazil(df)
    df2 <- describe_region(df)
    df3 <- describe_amazon(df)
    df4 <- describe_states(df)
    
    bind_rows(df1, df2, df3, df4)
}

# Big loop to run one of those for each quarter

dat <- purrr::map_dfr(
    files,
    function(file_name) {
        message(file_name)
        readr::read_rds(file_name) %>%
            describe_quarter()
    }
)

# setting up time variable

dat <- dat %>%
    mutate(Mes = 3*Trimestre - 2) %>%
    mutate(time = lubridate::make_date(Ano, Mes))

dat <- dat %>%
    mutate(prop_informal = taxa_informalidade)

# UTF-8 encoding

dat %<>% mutate(across(where(is.character), enc2utf8))

# saving data file

readr::write_rds(dat, file.path(out_dir, "ibge_pnadc_taxas.rds"), compress = "gz")

# base nova (formato dos apps em JavaScript)
grava_base_pnadc(monta_base_pnadc(dat, "taxas"), "taxas", out_dir)

############################
## Dictionary -- Trabalho ##
############################

temp_param_table <- tibble::tibble(
    var = c("group", "composicao_demografica", "time",
            "taxa_participacao", "taxa_ocupacao",
            "taxa_desemprego", "taxa_informalidade",
            "taxa_desalento", "taxa_nem_nem"),
    x = TRUE,
    y = FALSE,
    color = TRUE,
    label = NA,
    desc = NA,
    var_group = "IBGE - PNAD Cont\u00ednua",
    categoria = "Economia",
    subcategoria = "Mercado de Trabalho"
)

temp_param_table <- temp_param_table %>%
    mutate(
        y = ifelse(
            stringr::str_detect(var, "taxa"), TRUE, FALSE
        ),
        label = dplyr::case_match(
            var,
            "group" ~ "Recorte Regional",
            "composicao_demografica" ~ "Composi\u00e7\u00e3o Demogr\u00e1fica",
            "time" ~ "Ano - Trimestre",
            "taxa_participacao" ~ "Taxa de Participa\u00e7\u00e3o",
            "taxa_ocupacao" ~ "Taxa de Ocupa\u00e7\u00e3o",
            "taxa_desemprego" ~ "Taxa de Desemprego",
            "taxa_informalidade" ~ "Taxa de Informalidade",
            "taxa_desalento" ~ "Taxa de Desalento",
            "taxa_nem_nem" ~ "Taxa de Nem-Nem"
        ),
        desc = label,
        desc = case_match(
            var,
            "taxa_participacao" ~ "Taxa de Participa\u00e7\u00e3o sobre a PIA",
            "taxa_ocupacao" ~ "Taxa de Ocupa\u00e7\u00e3o sobra a PIA",
            "taxa_desemprego" ~ "Taxa de Desemprego sobre a For\u00e7a de Trabalho",
            "taxa_informalidade" ~ "Taxa de Informalidade sobre os Ocupados",
            "taxa_desalento" ~ "Taxa de Desalento sobre a PIA",
            "taxa_nem_nem" ~ "Taxa de Nem-Nem sobre a PIA",
            .default = desc
        )
    )

write.csv(temp_param_table, file = file.path(out_dir, "ibge_pnadc_taxas_dic.csv"), fileEncoding = "UTF-8")


# ── SEÇÃO 3 — DATASETS CNAE / COD / ATIVIDADES ───────────────────────────────
#
#  Gera o arquivo:
#    ibge_pnadc_atividades_ocupacoes.rds — dataset completo (CNAE + COD + setor)
#
#  As funções describe_brazil / describe_region / describe_amazon / describe_states
#  são REDEFINIDAS aqui (versões CNAE/COD). describe_quarter() é reaproveitada
#  e chamará automaticamente as novas versões.
#
#  Para rodar apenas esta seção: execute do aqui até o final do arquivo.

################
## CNAE e COD ##
################

# All of Brazil

describe_brazil <- function(df) {
    df1 <- df %>%
        describe_pnad() %>%
        mutate(
            group = "Brasil",
            composicao_demografica = "Todos",
            id = "All"
        )
    
    df2 <- df %>%
        tidyr::drop_na(cnae_2dig) %>%
        group_by(cnae_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = "Brasil",
            composicao_demografica = cnae_2dig,
            id = "CNAE"
        )
    
    df3 <- df %>%
        tidyr::drop_na(cod_2dig) %>%
        group_by(cod_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = "Brasil",
            composicao_demografica = cod_2dig,
            id = "COD"
        )
    
    bind_rows(
        df1, df2, df3
    )
}

# By region

describe_region <- function(df) {
    df1 <- df %>%
        tidyr::drop_na(regiao) %>%
        group_by(regiao) %>%
        describe_pnad() %>%
        mutate(
            group = regiao,
            composicao_demografica = "Todos",
            id = "All"
        )
    
    df2 <- df %>%
        tidyr::drop_na(regiao, cnae_2dig) %>%
        group_by(regiao, cnae_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = regiao,
            composicao_demografica = cnae_2dig,
            id = "CNAE"
        )
    
    df3 <- df %>%
        tidyr::drop_na(regiao, cod_2dig) %>%
        group_by(regiao, cod_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = regiao,
            composicao_demografica = cod_2dig,
            id = "COD"
        )
    
    bind_rows(
        df1, df2, df3
    )
}

# By legal amazon

describe_amazon <- function(df) {
    df <- df %>%
        mutate(legal_amazon = ifelse(UF %in% c(11, 12, 13, 14, 15, 16, 17, 21, 51),
                                     "Amaz\u00f4nia Legal", "Fora da Amaz\u00f4nia Legal"))
    
    df1 <- df %>%
        tidyr::drop_na(legal_amazon) %>%
        group_by(legal_amazon) %>%
        describe_pnad() %>%
        mutate(
            group = legal_amazon,
            composicao_demografica = "Todos",
            id = "All"
        )
    
    df2 <- df %>%
        tidyr::drop_na(legal_amazon, cnae_2dig) %>%
        group_by(legal_amazon, cnae_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = legal_amazon,
            composicao_demografica = cnae_2dig,
            id = "CNAE"
        )
    
    df3 <- df %>%
        tidyr::drop_na(legal_amazon, cod_2dig) %>%
        group_by(legal_amazon, cod_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = legal_amazon,
            composicao_demografica = cod_2dig,
            id = "COD"
        )
    
    bind_rows(
        df1, df2, df3
    )
}

# By state

describe_states <- function(df) {
    df <- df %>%
        dplyr::mutate(
            sigla_uf = dplyr::case_match(
                UF,
                11 ~ "RO",
                12 ~ "AC",
                13 ~ "AM",
                14 ~ "RR",
                15 ~ "PA",
                16 ~ "AP",
                17 ~ "TO",
                21 ~ "MA",
                22 ~ "PI",
                23 ~ "CE",
                24 ~ "RN",
                25 ~ "PB",
                26 ~ "PE",
                27 ~ "AL",
                28 ~ "SE",
                29 ~ "BA",
                31 ~ "MG",
                32 ~ "ES",
                33 ~ "RJ",
                35 ~ "SP",
                41 ~ "PR",
                42 ~ "SC",
                43 ~ "RS",
                50 ~ "MS",
                51 ~ "MT",
                52 ~ "GO",
                53 ~ "DF"
            )
        )
    
    df1 <- df %>%
        tidyr::drop_na(sigla_uf) %>%
        group_by(sigla_uf) %>%
        describe_pnad() %>%
        mutate(
            group = sigla_uf,
            composicao_demografica = "Todos",
            id = "All"
        )
    
    df2 <- df %>%
        tidyr::drop_na(sigla_uf, cnae_2dig) %>%
        group_by(sigla_uf, cnae_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = sigla_uf,
            composicao_demografica = cnae_2dig,
            id = "CNAE"
        )
    
    df3 <- df %>%
        tidyr::drop_na(sigla_uf, cod_2dig) %>%
        group_by(sigla_uf, cod_2dig) %>%
        describe_pnad() %>%
        mutate(
            group = sigla_uf,
            composicao_demografica = cod_2dig,
            id = "COD"
        )
    
    bind_rows(
        df1, df2, df3
    )
}

# Big loop to run one of those for each quarter

dat <- purrr::map_dfr(
    files,
    function(file_name) {
        message(file_name)
        df <- readr::read_rds(file_name)
        
        # todos
        df1 <- df %>%
            describe_quarter() %>%
            mutate(setor = "todos")
        
        # formal
        df2 <- df %>%
            filter(formal == 1) %>%
            describe_quarter() %>%
            mutate(setor = "formal")
        
        # informal
        df3 <- df %>%
            filter(informal == 1) %>%
            describe_quarter() %>%
            mutate(setor = "informal")
        
        # publico
        df4 <- df %>%
            filter(publico == 1) %>%
            describe_quarter() %>%
            mutate(setor = "publico")
        
        # privado
        df5 <- df %>%
            filter(privado == 1) %>%
            describe_quarter() %>%
            mutate(setor = "privado")
        
        bind_rows(
            df1, df2,df3, df4, df5
        )
            
    }
)

# setting up time variable

dat <- dat %>%
    mutate(Mes = 3*Trimestre - 2) %>%
    mutate(time = lubridate::make_date(Ano, Mes))

# separando a base combinada em duas: atividades (CNAE) e ocupações (COD)
# a linha "All" (total) fica nas duas
dat_atividades <- dat %>%
    filter(id %in% c("All", "CNAE")) %>%
    select(-cod_2dig)

dat_ocupacoes <- dat %>%
    filter(id %in% c("All", "COD")) %>%
    select(-cnae_2dig)

readr::write_rds(dat_atividades, file.path(out_dir, "ibge_pnadc_atividades.rds"), compress = "gz")
readr::write_rds(dat_ocupacoes, file.path(out_dir, "ibge_pnadc_ocupacoes.rds"), compress = "gz")

# bases novas (formato dos apps em JavaScript)
grava_base_pnadc(monta_base_pnadc(dat_atividades, "atividades"), "atividades", out_dir)
grava_base_pnadc(monta_base_pnadc(dat_ocupacoes, "ocupacoes"), "ocupacoes", out_dir)

