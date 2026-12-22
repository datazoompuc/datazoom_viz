# Recupera apenas zeros exatos que load_cempre() perdeu na conversão numérica.
# O leitor interno retorna valores numéricos mesmo com raw_data = TRUE.
# Para distinguir "-", "X" e "...", usamos o sidrar já utilizado pelo pacote.
consultar_simbolos_cempre <- function(tabela, ano, ufs) {
  if (!"value_type" %in% names(formals(sidrar::get_sidra))) {
    stop("Atualize sidrar para uma versão com value_type = \"character\".", call. = FALSE)
  }
  sidrar::get_sidra(
    x = tabela, variable = c(2585, 707, 708, 662), period = as.character(ano),
    geo = "City", geo.filter = list(State = ufs),
    classific = "c12762", category = list("117897"), value_type = "character"
  )
}

reconciliar_zeros_cempre <- function(base, consultar) {
  ids <- c(cempre_n_empresas_organizacoes = "2585", cempre_n_ocupados = "707",
           cempre_n_ocupados_assalariados = "708", cempre_salarios_remuneracoes = "662")
  colunas <- c("nivel", "cod_ibge", "ano", "tabela", "registro_com_valor", names(ids))
  if (!all(colunas %in% names(base)) || anyDuplicated(base[c("nivel", "cod_ibge", "ano")])) {
    stop("Esquema ou chaves inválidas para conferir a simbologia CEMPRE.", call. = FALSE)
  }
  faltas <- base |>
    dplyr::filter(nivel == "municipio") |>
    tidyr::pivot_longer(dplyr::all_of(names(ids)), names_to = "indicador", values_to = "valor") |>
    dplyr::filter(is.na(valor)) |>
    dplyr::mutate(id = unname(ids[indicador]))
  if (!nrow(faltas)) return(list(base = base, corrigidos = 0L))

  corrigidos <- list()
  grupos <- dplyr::distinct(faltas, tabela, ano)
  for (i in seq_len(nrow(grupos))) {
    tabela_atual <- grupos$tabela[i]
    ano_atual <- grupos$ano[i]
    alvo <- dplyr::filter(faltas, tabela == tabela_atual, ano == ano_atual)
    bruto <- consultar(tabela_atual, ano_atual, sort(unique(substr(alvo$cod_ibge, 1, 2))))
    campos <- c("Município (Código)", "Ano (Código)", "Variável (Código)", "Valor")
    if (!all(campos %in% names(bruto))) {
      stop("Resposta SIDRA sem as colunas esperadas para conferir símbolos.", call. = FALSE)
    }
    bruto <- tibble::tibble(
      cod_ibge = as.character(bruto[[campos[1]]]),
      ano = as.integer(bruto[[campos[2]]]),
      id = as.character(bruto[[campos[3]]]),
      original = trimws(as.character(bruto[[campos[4]]]))
    )
    chave <- c("cod_ibge", "ano", "id")
    if (anyDuplicated(bruto[chave])) stop("Chaves SIDRA duplicadas.", call. = FALSE)
    bruto$localizado <- TRUE
    conferido <- dplyr::left_join(alvo, bruto, by = chave)
    if (anyNA(conferido$localizado)) {
      stop("Há células sem correspondência na consulta SIDRA de ", ano_atual, ".", call. = FALSE)
    }
    desconhecidos <- unique(conferido$original[
      !is.na(conferido$original) & !conferido$original %in% c("-", "X", "x", "...", "..")
    ])
    if (length(desconhecidos)) {
      stop("O SIDRA retornou valores diferentes para células NA em ", ano_atual,
           ". Revise a atualização da base antes de gravar.", call. = FALSE)
    }
    corrigidos[[i]] <- dplyr::filter(conferido, original == "-")
  }
  corrigidos <- dplyr::bind_rows(corrigidos)
  if (nrow(corrigidos)) {
    for (indicador_atual in names(ids)) {
      alvo <- dplyr::filter(corrigidos, indicador == indicador_atual)
      if (!nrow(alvo)) next
      pos <- match(paste(alvo$cod_ibge, alvo$ano), paste(base$cod_ibge, base$ano))
      if (anyNA(pos) || any(!is.na(base[[indicador_atual]][pos]))) {
        stop("Falha ao associar zeros confirmados à base.", call. = FALSE)
      }
      base[[indicador_atual]][pos] <- 0
      base$registro_com_valor[pos] <- TRUE
    }
  }
  list(base = base, corrigidos = nrow(corrigidos))
}
