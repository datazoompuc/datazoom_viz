############################################################
#### CEMPRE: base central municipal e estadual
#### Gera data/cempre.rds, uma linha por nível × código × ano.
#### Fonte tratada: datazoom.amazonia::load_cempre(), SIDRA/IBGE.
#### Tabela 6449: 2006–2021; tabela 9418: 2022 em diante.
#### A coluna tabela mantém explícita a quebra metodológica de 2022.
#### Chave: nivel × cod_ibge × ano.
############################################################

# Execute da raiz de datazoom_viz:
#   source("data-raw/cempre.R")

pacotes <- c("datazoom.amazonia", "dplyr", "tidyr", "tibble", "sidrar")
faltando_pacotes <- pacotes[!vapply(pacotes, requireNamespace, logical(1), quietly = TRUE)]
if (length(faltando_pacotes)) {
  stop("Instale as dependências: ", paste(faltando_pacotes, collapse = ", "),
       call. = FALSE)
}

if (!dir.exists("data")) {
  stop("Pasta 'data/' não encontrada em ", getwd(),
       ". Rode o script a partir da raiz do repositório.", call. = FALSE)
}

ns <- asNamespace("datazoom.amazonia")
objetos_necessarios <- c("load_cempre", "dataset_meta", "parse_years",
                         "cempre_closed_tables", "cempre_table_for_year")
faltando <- objetos_necessarios[!vapply(
  objetos_necessarios, exists, logical(1), envir = ns, inherits = FALSE
)]
if (length(faltando)) {
  stop("O datazoom.amazonia instalado não tem: ", paste(faltando, collapse = ", "),
       ". Atualize com remotes::install_github(\"datazoompuc/datazoom.amazonia\").",
       call. = FALSE)
}

# Parâmetros -----------------------------------------------------------------

ano_inicial <- 2006L
ano_final_manual <- NULL # por padrão, usa todos os anos do available_time
forcar_atualizacao <- FALSE # TRUE refaz toda a série mesmo sem revisão detectada
arquivo_saida <- "data/cempre.rds"
tolerancia_soma <- 0.01 # tolera diferenças de agregação de até 1% por UF/variável

variaveis <- c(
  numero_de_empresas_e_outras_organizacoes = "n_empresas_organizacoes",
  pessoal_ocupado_total = "n_ocupados",
  pessoal_ocupado_assalariado = "n_ocupados_assalariados",
  salarios_e_outras_remuneracoes = "salarios_remuneracoes"
)
variaveis_saida <- paste0("cempre_", unname(variaveis))

# Anos e identificação das tabelas vêm do manifest e do roteamento do loader.
anos_fonte <- datazoom.amazonia:::parse_years(
  datazoom.amazonia:::dataset_meta("cempre", "cempre", "available_time")
)
anos_fonte <- sort(unique(as.integer(anos_fonte)))
if (!length(anos_fonte) || anyNA(anos_fonte)) {
  stop("O manifest do datazoom.amazonia não traz anos válidos para CEMPRE.",
       call. = FALSE)
}
ultimo_ano <- if (is.null(ano_final_manual)) max(anos_fonte) else as.integer(ano_final_manual)
anos <- anos_fonte[anos_fonte >= ano_inicial & anos_fonte <= ultimo_ano]
if (!length(anos) || min(anos) != ano_inicial) {
  stop("O manifest do pacote não cobre o início esperado da série (", ano_inicial,
       "). Anos informados: ", paste(anos_fonte, collapse = ", "), call. = FALSE)
}

codigo_aberto <- datazoom.amazonia:::dataset_meta("cempre", "cempre", "sidra_code")
tabela_aberta <- as.integer(strsplit(as.character(codigo_aberto), "/", fixed = TRUE)[[1]][1])
if (is.na(tabela_aberta)) {
  stop("sidra_code inesperado no manifest CEMPRE: ", codigo_aberto, call. = FALSE)
}
tabela_por_ano <- stats::setNames(vapply(anos, function(ano) {
  as.integer(datazoom.amazonia:::cempre_table_for_year(ano, tabela_aberta))
}, integer(1)), as.character(anos))
if (anyNA(tabela_por_ano)) {
  stop("O pacote não identificou a tabela SIDRA de todos os anos: ",
       paste(anos[is.na(tabela_por_ano)], collapse = ", "), call. = FALSE)
}

faixa_de_anos <- function(x) {
  x <- sort(unique(as.integer(x)))
  if (!length(x)) return("nenhum")
  grupos <- cumsum(c(1L, as.integer(diff(x) != 1L)))
  partes <- tapply(x, grupos, function(g) {
    if (length(g) == 1L) as.character(g) else paste0(g[1], "–", g[length(g)])
  })
  paste(partes, collapse = ", ")
}

message("CEMPRE: anos do manifest ", faixa_de_anos(anos), ".")
message("Tabelas por ano: ", paste0(anos, "→", tabela_por_ano, collapse = "; "), ".")

# Geografia e nomes ---------------------------------------------------------

nome_proprio <- function(x) {
  vapply(strsplit(as.character(x), " ", fixed = TRUE), function(p) {
    maiuscula <- !(tolower(p) %in% c("de", "da", "do", "das", "dos", "e"))
    p[maiuscula] <- paste0(toupper(substr(p[maiuscula], 1, 1)), substring(p[maiuscula], 2))
    paste(p, collapse = " ")
  }, character(1))
}

geo <- datazoom.amazonia::municipalities
campos_geo <- c("code_muni", "name_muni", "code_state", "abbrev_state",
                "name_state", "legal_amazon", "municipality_mapbiomas")
if (!all(campos_geo %in% names(geo))) {
  stop("datazoom.amazonia::municipalities mudou de esquema; campos necessários: ",
       paste(campos_geo, collapse = ", "), call. = FALSE)
}

ufs_amazonia_legal <- c("AC", "AM", "AP", "MA", "MT", "PA", "RO", "RR", "TO")
ufs_amazonia_inteira <- setdiff(ufs_amazonia_legal, c("MA", "TO"))
ufs_amazonia_parcial <- intersect(ufs_amazonia_legal, c("MA", "TO"))

metadados_estados <- geo |>
  dplyr::distinct(code_state, abbrev_state, name_state) |>
  dplyr::transmute(
    cod_ibge = as.character(code_state),
    nome = paste0(name_state, " - ", abbrev_state),
    uf = as.character(abbrev_state),
    amazonia_legal = as.integer(abbrev_state %in% ufs_amazonia_legal)
  )
if (nrow(metadados_estados) != 27L || anyDuplicated(metadados_estados$cod_ibge)) {
  stop("Metadados municipais do pacote não identificam exatamente 27 UFs.", call. = FALSE)
}

metadados_municipios <- geo |>
  dplyr::transmute(
    cod_ibge = as.character(code_muni),
    nome_base = dplyr::coalesce(as.character(municipality_mapbiomas),
                                nome_proprio(name_muni)),
    uf = as.character(abbrev_state),
    amazonia_legal = as.integer(legal_amazon)
  ) |>
  dplyr::mutate(nome = paste0(nome_base, " - ", uf)) |>
  dplyr::select(-nome_base)
if (anyNA(metadados_municipios$cod_ibge) ||
    anyDuplicated(metadados_municipios$cod_ibge)) {
  stop("Códigos municipais ausentes ou duplicados nos metadados do pacote.", call. = FALSE)
}

# Funções de consulta, normalização e conferência ---------------------------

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
  stop(rotulo, ": falhou após ", tentativas, " tentativas.", call. = FALSE)
}

padronizar <- function(d, nivel, ano) {
  campos <- c("ano", "geo_id", names(variaveis))
  faltam <- setdiff(campos, names(d))
  if (length(faltam)) {
    stop("load_cempre() mudou de esquema; faltam: ", paste(faltam, collapse = ", "),
         call. = FALSE)
  }
  if (!nrow(d)) stop("Resposta CEMPRE vazia para ", nivel, ", ", ano, ".", call. = FALSE)

  nivel_base <- c(state = "estado", municipality = "municipio")[[nivel]]
  if (is.null(nivel_base)) stop("Nível geográfico inesperado: ", nivel, call. = FALSE)
  saida <- tibble::tibble(
    nivel = nivel_base,
    cod_ibge = as.character(d$geo_id),
    ano = as.integer(d$ano),
    tabela = unname(tabela_por_ano[as.character(as.integer(d$ano))])
  )
  for (v in names(variaveis)) {
    saida[[paste0("cempre_", variaveis[[v]])]] <- as.numeric(d[[v]])
  }
  if (anyNA(saida$cod_ibge) || any(!nzchar(saida$cod_ibge)) ||
      anyNA(saida$ano) || any(saida$ano != ano) || anyNA(saida$tabela)) {
    stop("Resposta CEMPRE tem código/ano/tabela ausente ou ano inesperado (", ano, ").",
         call. = FALSE)
  }
  if (anyDuplicated(saida[c("nivel", "cod_ibge", "ano")])) {
    stop("load_cempre() retornou chave duplicada para ", nivel, ", ", ano, ".",
         call. = FALSE)
  }
  if (nivel == "state" && any(!grepl("^[0-9]{2}$", saida$cod_ibge))) {
    stop("Código estadual fora do padrão de dois dígitos em ", ano, ".", call. = FALSE)
  }
  if (nivel == "municipality" && any(!grepl("^[0-9]{7}$", saida$cod_ibge))) {
    stop("Código municipal fora do padrão IBGE de sete dígitos em ", ano, ".",
         call. = FALSE)
  }
  saida$registro_com_valor <- rowSums(!is.na(saida[variaveis_saida])) > 0L
  saida
}

enriquecer_geografia <- function(d) {
  if (all(d$nivel == "estado")) {
    out <- dplyr::left_join(d, metadados_estados, by = "cod_ibge")
  } else {
    out <- d |>
      dplyr::mutate(cod_uf = substr(cod_ibge, 1, 2)) |>
      dplyr::left_join(metadados_municipios, by = "cod_ibge") |>
      dplyr::left_join(
        metadados_estados |>
          dplyr::transmute(cod_uf = cod_ibge, uf_pacote = uf),
        by = "cod_uf"
      ) |>
      dplyr::mutate(
        uf = dplyr::coalesce(uf, uf_pacote),
        amazonia_legal = dplyr::coalesce(
          amazonia_legal,
          dplyr::case_when(
            uf %in% ufs_amazonia_inteira ~ 1L,
            uf %in% ufs_amazonia_parcial ~ NA_integer_,
            !is.na(uf) ~ 0L,
            TRUE ~ NA_integer_
          )
        )
      ) |>
      dplyr::select(-cod_uf, -uf_pacote)
  }
  if (nrow(out) != nrow(d)) {
    stop("O join geográfico alterou a quantidade de registros.", call. = FALSE)
  }
  sem_nome <- unique(out$cod_ibge[is.na(out$nome) | !nzchar(out$nome)])
  if (length(sem_nome)) {
    message("Códigos sem nome nos metadados (mantidos na base): ",
            paste(sem_nome, collapse = ", "), ".")
  }
  out
}

comparar_com_salva <- function(novo, salvo) {
  if (is.null(salvo)) return(list(iguais = FALSE, resumo = "a base central ainda não existe"))
  salvo <- dplyr::filter(salvo, nivel == "estado")
  colunas <- c("nivel", "cod_ibge", "ano", "tabela", variaveis_saida)
  if (!all(colunas %in% names(salvo))) {
    return(list(iguais = FALSE, resumo = "a base salva não tem o esquema atual"))
  }
  chaves <- c("nivel", "cod_ibge", "ano")
  juntas <- dplyr::full_join(
    dplyr::select(novo, dplyr::all_of(colunas)),
    dplyr::select(salvo, dplyr::all_of(colunas)),
    by = chaves, suffix = c("_novo", "_salvo")
  )
  igual_valor <- function(a, b) (is.na(a) & is.na(b)) | (!is.na(a) & !is.na(b) & a == b)
  diferente <- vapply(seq_len(nrow(juntas)), function(i) {
    any(!vapply(c("tabela", variaveis_saida), function(v) {
      igual_valor(juntas[[paste0(v, "_novo")]][i], juntas[[paste0(v, "_salvo")]][i])
    }, logical(1)))
  }, logical(1))
  anos_revisados <- sort(unique(juntas$ano[diferente & !is.na(juntas$ano)]))
  anos_novos <- setdiff(unique(novo$ano), unique(salvo$ano))
  anos_sumidos <- setdiff(unique(salvo$ano), unique(novo$ano))
  resumo <- paste0("base salva: ", faixa_de_anos(salvo$ano),
                   " | SIDRA: ", faixa_de_anos(novo$ano),
                   " | anos novos: ", faixa_de_anos(anos_novos),
                   " | anos ausentes no SIDRA: ", faixa_de_anos(anos_sumidos),
                   " | anos com diferença: ", faixa_de_anos(anos_revisados))
  list(iguais = !any(diferente), resumo = resumo)
}

conferir_soma_uf <- function(municipios, estados, ano) {
  soma <- municipios |>
    dplyr::mutate(cod_uf = substr(cod_ibge, 1, 2)) |>
    dplyr::group_by(cod_uf) |>
    dplyr::summarise(dplyr::across(dplyr::all_of(variaveis_saida),
                                   ~ sum(.x, na.rm = TRUE)), .groups = "drop")
  totais <- estados |>
    dplyr::transmute(cod_uf = cod_ibge, dplyr::across(dplyr::all_of(variaveis_saida)))
  comparacao <- dplyr::left_join(totais, soma, by = "cod_uf", suffix = c("_uf", "_mun"))
  if (nrow(comparacao) != 27L || anyNA(comparacao$cod_uf)) {
    stop("Cobertura estadual incompleta na conferência de ", ano, ".", call. = FALSE)
  }
  for (v in variaveis_saida) {
    uf <- comparacao[[paste0(v, "_uf")]]
    mun <- comparacao[[paste0(v, "_mun")]]
    if (anyNA(uf) || anyNA(mun)) {
      stop("Total ausente ao conferir municípios × UF para ", v, " em ", ano, ".",
           call. = FALSE)
    }
    diferenca <- abs(mun - uf) / pmax(abs(uf), 1)
    ruins <- which(diferenca > tolerancia_soma)
    if (length(ruins)) {
      stop("Soma municipal diverge do total da UF em ", ano, " para ", v, ": ",
           paste0(comparacao$cod_uf[ruins], " (", round(100 * diferenca[ruins], 2),
                  "%)", collapse = "; "), ". Nenhum arquivo foi alterado.", call. = FALSE)
    }
  }
  invisible(TRUE)
}

# Cada ano baixado fica em cache apenas depois de passar as validações.
pasta_cache <- file.path(tempdir(), "cempre")
dir.create(pasta_cache, recursive = TRUE, showWarnings = FALSE)

baixar_nivel <- function(nivel, ano, estados_ano = NULL) {
  cache <- file.path(pasta_cache, paste0(nivel, "_", ano, ".rds"))
  com_tentativas(function() {
    usou_cache <- file.exists(cache)
    tryCatch({
      bruto <- if (usou_cache) {
        tryCatch(readRDS(cache), error = function(e) { unlink(cache); NULL })
      } else NULL
      if (is.null(bruto)) {
        bruto <- suppressMessages(datazoom.amazonia::load_cempre(
          dataset = "cempre", raw_data = FALSE, geo_level = nivel,
          time_period = ano, language = "pt"
        ))
      }
      d <- padronizar(bruto, nivel, ano)
      if (nivel == "state" && dplyr::n_distinct(d$cod_ibge) != 27L) {
        stop("vieram ", dplyr::n_distinct(d$cod_ibge), " UFs em vez de 27")
      }
      if (nivel == "municipality") {
        n_municipios <- dplyr::n_distinct(d$cod_ibge)
        if (n_municipios < 5500L) {
          stop("vieram apenas ", n_municipios, " municípios; esperados pelo menos 5.500")
        }
        conferir_soma_uf(d, estados_ano, ano)
      }
      saveRDS(bruto, cache)
      d
    }, error = function(e) {
      if (usou_cache) unlink(cache)
      stop(e)
    })
  }, rotulo = paste("CEMPRE", nivel, ano))
}

checar_base <- function(base, anos, codigos_municipais) {
  chave <- c("nivel", "cod_ibge", "ano")
  if (anyDuplicated(base[chave])) stop("Chave nivel × cod_ibge × ano duplicada.", call. = FALSE)
  if (!setequal(unique(base$ano), anos)) {
    stop("A base não contém exatamente os anos planejados do manifest.", call. = FALSE)
  }
  if (anyNA(base$cod_ibge) || anyNA(base$ano) || anyNA(base$tabela)) {
    stop("Há código, ano ou tabela ausente na base.", call. = FALSE)
  }
  tabela_esperada <- unname(tabela_por_ano[as.character(base$ano)])
  if (!identical(as.integer(base$tabela), as.integer(tabela_esperada))) {
    stop("A coluna tabela diverge do roteamento de load_cempre().", call. = FALSE)
  }
  contagem <- dplyr::count(base, nivel, ano)
  estados <- dplyr::filter(contagem, nivel == "estado")
  municipios <- dplyr::filter(contagem, nivel == "municipio")
  if (nrow(estados) != length(anos) || any(estados$n != 27L)) {
    stop("Algum ano não tem exatamente 27 UFs.", call. = FALSE)
  }
  if (nrow(municipios) != length(anos) || any(municipios$n != length(codigos_municipais))) {
    stop("Cobertura município-ano incompleta na base central.", call. = FALSE)
  }
  if (any(!grepl("^[0-9]{2}$", base$cod_ibge[base$nivel == "estado"])) ||
      any(!grepl("^[0-9]{7}$", base$cod_ibge[base$nivel == "municipio"]))) {
    stop("Há códigos fora do padrão esperado de UF ou município.", call. = FALSE)
  }
  if (anyNA(base$uf)) stop("Há registros sem sigla da UF.", call. = FALSE)
  if (anyNA(base$registro_com_valor)) stop("Há flags de registro ausentes.", call. = FALSE)
  invisible(TRUE)
}

gravar_com_rollback <- function(base, anos, codigos_municipais) {
  temporario <- tempfile(pattern = ".cempre-", tmpdir = "data", fileext = ".rds")
  backup <- tempfile(pattern = ".cempre-backup-", tmpdir = "data", fileext = ".rds")
  on.exit(if (file.exists(temporario)) unlink(temporario), add = TRUE)
  saveRDS(base, temporario)
  validada <- readRDS(temporario)
  checar_base(validada, anos, codigos_municipais)
  if (file.exists(arquivo_saida) && !file.rename(arquivo_saida, backup)) {
    stop("Não consegui guardar a base anterior; o arquivo de produção foi preservado.",
         call. = FALSE)
  }
  if (!file.rename(temporario, arquivo_saida)) {
    restaurou <- !file.exists(backup) || file.rename(backup, arquivo_saida)
    stop(if (restaurou) "Não consegui instalar a base nova; a anterior foi restaurada."
         else paste("Falha ao instalar a base; backup preservado em", backup),
         call. = FALSE)
  }
  if (file.exists(backup)) unlink(backup)
}

source("data-raw/cempre_simbologia.R", local = TRUE)
conferir_zeros <- function(base) {
  resultado <- reconciliar_zeros_cempre(base, function(tabela, ano, ufs) {
    com_tentativas(function() consultar_simbolos_cempre(tabela, ano, ufs),
                   paste("Símbolos CEMPRE", tabela, ano))
  })
  message("Zeros exatos recuperados do SIDRA: ", resultado$corrigidos, ".")
  resultado
}
zeros_conferidos <- FALSE

# 1. Consulta estadual para detectar ano novo ou revisão de valor -------------

message("Consultando totais estaduais de todos os anos antes do download municipal...")
estados_brutos <- dplyr::bind_rows(lapply(anos, function(a) baixar_nivel("state", a)))
estados <- enriquecer_geografia(estados_brutos) |>
  dplyr::arrange(cod_ibge, ano) |>
  dplyr::select(nivel, cod_ibge, nome, uf, amazonia_legal, ano, tabela,
                dplyr::all_of(variaveis_saida), registro_com_valor)

base_salva <- if (file.exists(arquivo_saida)) readRDS(arquivo_saida) else NULL
if (!is.null(base_salva)) {
  colunas_necessarias <- c("nivel", "cod_ibge", "nome", "uf", "amazonia_legal",
                           "ano", "tabela", variaveis_saida, "registro_com_valor")
  if (!all(colunas_necessarias %in% names(base_salva))) {
    stop("A base central existente tem esquema inesperado. Ela não será sobrescrita.",
         call. = FALSE)
  }
  if (anyDuplicated(base_salva[c("nivel", "cod_ibge", "ano")])) {
    stop("A base central existente tem chave duplicada. Ela não será sobrescrita.",
         call. = FALSE)
  }
  anos_salvos <- sort(unique(as.integer(base_salva$ano)))
  codigos_salvos <- sort(unique(base_salva$cod_ibge[base_salva$nivel == "municipio"]))
  checar_base(base_salva, anos_salvos, codigos_salvos)
}

comparacao <- comparar_com_salva(estados, base_salva)
message("CEMPRE - ", comparacao$resumo)
anos_sumidos <- if (is.null(base_salva)) integer(0) else setdiff(unique(base_salva$ano), anos)
if (length(anos_sumidos) && !forcar_atualizacao) {
  stop("O manifest deixaria de cobrir anos da base salva (", faixa_de_anos(anos_sumidos),
       "). Revise a mudança antes de gravar.", call. = FALSE)
}

if (comparacao$iguais && !forcar_atualizacao) {
  message("Sem ano novo ou revisão nos totais estaduais; ", arquivo_saida,
          " permanece inalterada e o nível municipal não foi baixado.")
} else {
  # 2. Download municipal e painel explícito -------------------------------

  municipios_brutos <- dplyr::bind_rows(lapply(anos, function(a) {
    message("Baixando municípios, ", a, " (tabela ", tabela_por_ano[[as.character(a)]], ")...")
    baixar_nivel("municipality", a, dplyr::filter(estados, ano == a))
  }))

  codigos_municipais <- sort(unique(c(metadados_municipios$cod_ibge,
                                      municipios_brutos$cod_ibge)))
  if (length(codigos_municipais) < 5500L) {
    stop("A estrutura municipal tem menos de 5.500 códigos.", call. = FALSE)
  }
  grade_municipal <- tidyr::expand_grid(cod_ibge = codigos_municipais, ano = anos) |>
    dplyr::mutate(tabela = unname(tabela_por_ano[as.character(ano)]))
  municipios <- dplyr::left_join(
    grade_municipal, municipios_brutos,
    by = c("cod_ibge", "ano", "tabela"), suffix = c("", "_fonte")
  )
  # O grid guarda a chave mesmo quando load_cempre() não devolve nenhum valor
  # numérico para o município-ano; indicadores permanecem NA, sem preencher zero.
  municipios <- municipios |>
    dplyr::mutate(
      nivel = "municipio",
      registro_com_valor = dplyr::if_any(dplyr::all_of(variaveis_saida), ~ !is.na(.x))
    ) |>
    enriquecer_geografia() |>
    dplyr::arrange(cod_ibge, ano) |>
    dplyr::select(nivel, cod_ibge, nome, uf, amazonia_legal, ano, tabela,
                  dplyr::all_of(variaveis_saida), registro_com_valor)

  nomes_ausentes <- unique(municipios$cod_ibge[is.na(municipios$nome)])
  if (length(nomes_ausentes)) {
    message("Códigos sem nome nos metadados (mantidos com NA): ",
            paste(nomes_ausentes, collapse = ", "), ".")
  }

  base <- dplyr::bind_rows(estados, municipios) |>
    dplyr::arrange(nivel, cod_ibge, ano)
  checar_base(base, anos, codigos_municipais)
  base <- conferir_zeros(base)$base
  zeros_conferidos <- TRUE
  checar_base(base, anos, codigos_municipais)

  nas <- vapply(variaveis_saida, function(v) sum(is.na(base[[v]])), integer(1))
  zeros <- vapply(variaveis_saida, function(v) sum(base[[v]] == 0, na.rm = TRUE), integer(1))
  message("Valores NA por indicador: ", paste(names(nas), nas, sep = "=", collapse = "; "))
  message("Valores zero por indicador: ", paste(names(zeros), zeros, sep = "=", collapse = "; "))

  gravar_com_rollback(base, anos, codigos_municipais)
  message("Base salva em ", arquivo_saida, ": ", nrow(base), " linhas, ",
          dplyr::n_distinct(municipios$cod_ibge), " municípios, anos ",
          faixa_de_anos(anos), ".")
}

# Mesmo sem revisão estadual, conferir ausências da base salva.
if (!zeros_conferidos) {
  base_atual <- readRDS(arquivo_saida)
  reconciliada <- conferir_zeros(base_atual)
  if (reconciliada$corrigidos > 0L) {
    codigos <- sort(unique(base_atual$cod_ibge[base_atual$nivel == "municipio"]))
    gravar_com_rollback(reconciliada$base, anos, codigos)
  }
}

# Ao executar o construtor central, atualizar também a projeção legada.
source("data-raw/cempre_municipality.R", local = TRUE)

