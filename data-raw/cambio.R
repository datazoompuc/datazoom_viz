############################################################
#### CÂMBIO: dólar de venda (PTAX de fechamento), média anual
#### Gera, em ./data/, a base longa cambio_anual.rds.
####
#### Fonte: Banco Central do Brasil, SGS série 1 ("Taxa de câmbio - Livre -
#### Dólar americano (venda)"), via a API pública do SGS. A média anual é
#### calculada aqui.
####
#### O QUE A SÉRIE 1 É, exatamente: a PTAX de venda, cotação de FECHAMENTO do
#### dia. Os dois nomes descrevem o mesmo número, e por um tempo a
#### documentação daqui tratava "PTAX" e "fechamento" como coisas diferentes.
#### Conferido contra o próprio BCB em 2026-12-08, no serviço PTAX do Olinda
#### (`CotacaoDolarDia`): 04/12 dá cotacaoVenda 5,69340 e a série 1 dá 5,6934;
#### 07/12 dá 5,67060 contra 5,6706. A PTAX de cada janela é média de consultas
#### a dealers; a do dia é a da última janela, por volta das 13h.
####
#### Para que serve: o PIB municipal do IBGE vem em R$ mil correntes e a
#### exportação do Comex Stat em US$ FOB. Qualquer razão entre os dois precisa
#### de câmbio, não de deflator: com numerador e denominador no mesmo ano e na
#### mesma moeda, a inflação se cancela na divisão. Ver
#### web/_export/GUIA_base_long.md §4, "moeda, antes de deflator".
####
#### Por que puxar o diário e agregar aqui, em vez de pegar uma média anual
#### pronta (Banco Mundial, IPEA): decisão do Antonio na issue #270, para
#### manter dentro do repositório tudo o que o app usa.
####
#### Para atualizar: rodar o script inteiro a partir da raiz do repositório.
#### Ele confere a fonte antes de baixar tudo e sai sem gravar se não houver
#### novidade (ver forcar_atualizacao abaixo).
####
#### Seções:
####   1. Parâmetros
####   2. Download com tentativas e cache
####   3. Checagem de atualização
####   4. Média anual
####   5. Conferências e gravação
############################################################

library(dplyr)
library(jsonlite)
# curl para ler o STATUS da resposta, que o fromJSON esconde. Ver busca_sgs.
if (!requireNamespace("curl", quietly = TRUE)) {
  stop("o pacote curl é necessário: install.packages(\"curl\")")
}

stopifnot(basename(getwd()) == "datazoom_viz")

## 1. Parâmetros ###########################################

# Primeiro ano da base de COMEX, que é quem consome isto. Puxar antes disso
# seria baixar dado que nenhuma tela alcança.
ano_inicial <- 1997

# TRUE refaz tudo mesmo sem novidade na fonte (depois de mudar o tratamento,
# por exemplo).
forcar_atualizacao <- FALSE

SERIE_SGS <- 1  # dólar de venda. A de compra é a 10813; venda é a convenção
                # para converter um valor em reais para dólares.
ARQ_SAIDA <- "data/cambio_anual.rds"

# A API recusa (HTTP 406) um intervalo maior que dez anos numa série diária,
# então o download é em blocos. Conferido em 2026-12-04: 1997-2006 devolve
# 2.509 dias, 2007-2016 devolve 2.514.
ANOS_POR_BLOCO <- 10

ano_hoje <- as.integer(format(Sys.Date(), "%Y"))

url_sgs <- function(de, ate) {
  sprintf(paste0("https://api.bcb.gov.br/dados/serie/bcdata.sgs.%d/dados",
                 "?formato=json&dataInicial=01/01/%d&dataFinal=31/12/%d"),
          SERIE_SGS, de, ate)
}

## 2. Download com tentativas e cache ######################

pasta_cache <- file.path(tempdir(), "cambio_blocos")
dir.create(pasta_cache, showWarnings = FALSE)

# A API do SGS cai e devolve HTML de erro de vez em quando. Repetir com pausa
# crescente, e só guardar no cache depois de conferir que veio JSON com as
# colunas esperadas: cachear lixo é pior que não cachear.
com_tentativas <- function(f, o_que, tentativas = 4) {
  for (i in seq_len(tentativas)) {
    r <- try(f(), silent = TRUE)
    if (!inherits(r, "try-error")) return(r)
    if (i == tentativas) stop(sprintf("%s falhou em %d tentativas: %s",
                                      o_que, tentativas, as.character(r)))
    message(sprintf(" - %s falhou (tentativa %d), repetindo em %ds",
                    o_que, i, 2^i))
    Sys.sleep(2^i)
  }
}

# INTERVALO VAZIO NÃO É FALHA, e a API não ajuda a distinguir: ela devolve
# HTTP 404, com um JSON de erro no corpo, tanto para "não existe pregão nesse
# intervalo" quanto para série inexistente. Isso importa nos primeiros dias de
# janeiro: o ano virou, a primeira PTAX do ano ainda não saiu, e pedir
# 01/01 a 31/12 do ano corrente devolve 404. Com o fromJSON direto, o 404
# virava erro de parse, passava pelas quatro tentativas (30 s de pausas) e
# derrubava o script — todo ano, até a primeira cotação. Conferido em
# 2026-12-08: 2030 devolve 404 e 2026 devolve 200.
#
# Por isso a busca passa pelo curl, que dá o status, e o 404 vira NULL para
# quem chamou decidir se ali o vazio é aceitável.
# Uma camada fina só para a chamada HTTP: é a costura por onde o teste de
# data-raw/testa_cambio.R troca a fonte por uma série sintética e exercita
# janeiro, bloco truncado e erro de servidor sem tocar na rede.
#
# O `if (!exists(...))` é o que faz a costura funcionar: o teste carrega este
# script dentro de um ambiente onde `busca_http` já existe, e sem a guarda a
# definição daqui apagaria o dublê. Rodando normalmente, nada define isto
# antes, e a função abaixo é a que vale.
if (!exists("busca_http", inherits = FALSE)) {
  busca_http <- function(url) curl::curl_fetch_memory(url)
}

busca_sgs <- function(de, ate) {
  r <- busca_http(url_sgs(de, ate))
  if (r$status_code == 404) return(NULL)
  if (r$status_code != 200) {
    stop(sprintf("SGS devolveu HTTP %d", r$status_code))
  }
  bruto <- fromJSON(rawToChar(r$content))
  if (!is.data.frame(bruto) || !all(c("data", "valor") %in% names(bruto))) {
    stop("resposta sem as colunas data/valor")
  }
  bruto %>%
    transmute(data = as.Date(data, format = "%d/%m/%Y"),
              cambio = as.numeric(valor))
}

VAZIO <- tibble(data = as.Date(character(0)), cambio = numeric(0))

baixa_bloco <- function(de, ate, usar_cache = TRUE, vazio_ok = FALSE) {
  arq <- file.path(pasta_cache, sprintf("%d_%d.rds", de, ate))
  if (usar_cache && file.exists(arq)) return(readRDS(arq))
  d <- com_tentativas(function() busca_sgs(de, ate), sprintf("SGS %d-%d", de, ate))
  if (is.null(d)) {
    if (!vazio_ok) {
      stop(sprintf("SGS %d-%d devolveu intervalo vazio (HTTP 404)", de, ate))
    }
    return(VAZIO)
  }
  if (anyNA(d$data) || anyNA(d$cambio)) {
    stop(sprintf("SGS %d-%d devolveu data ou valor ilegível", de, ate))
  }
  if (usar_cache) saveRDS(d, arq)
  d
}

## 3. Checagem de atualização ##############################

# O endereço é fixo e o conteúdo cresce, então ninguém além deste script
# percebe que há dia novo: a checagem é obrigatória (ver a skill
# limpeza_bases, "link fixo, conteúdo muda"). Baixar só o ano corrente é
# barato e já responde.
salva <- if (file.exists(ARQ_SAIDA)) readRDS(ARQ_SAIDA) else NULL

if (!is.null(salva) && !forcar_atualizacao) {
  # Sem cache aqui de propósito: o ponto da checagem é ver a fonte agora.
  ano_ref <- ano_hoje
  recente <- baixa_bloco(ano_ref, ano_ref, usar_cache = FALSE, vazio_ok = TRUE)
  if (nrow(recente) == 0) {
    # Começo de janeiro: o ano corrente ainda não tem pregão nenhum, então a
    # novidade, se houver, está no fim de dezembro do ano anterior. Perguntar
    # pelo ano corrente e desistir deixaria passar os últimos dias do ano que
    # acabou de fechar.
    message(sprintf(" - %d ainda não tem pregão; conferindo %d", ano_ref, ano_ref - 1L))
    ano_ref <- ano_hoje - 1L
    recente <- baixa_bloco(ano_ref, ano_ref, usar_cache = FALSE)
  }
  ultimo_dia_fonte <- max(recente$data)
  ultimo_dia_salvo <- salva$ultimo_dia[salva$ano == ano_ref]
  if (length(ultimo_dia_salvo) == 1 && ultimo_dia_salvo >= ultimo_dia_fonte) {
    cat(sprintf("Sem novidade: a base já vai até %s. Nada a fazer.\n",
                format(ultimo_dia_salvo, "%d/%m/%Y")))
    # `save = "no"` porque o README manda rodar por source(): sem isso, num
    # RStudio o quit derruba a sessao podendo ainda perguntar do workspace.
    # Mesmo padrao do data-raw/comex.R.
    quit(save = "no", status = 0)
  }
}

## 4. Média anual ##########################################

blocos <- seq(ano_inicial, ano_hoje, by = ANOS_POR_BLOCO)
diario <- bind_rows(lapply(blocos, function(de) {
  ate <- min(de + ANOS_POR_BLOCO - 1, ano_hoje)
  message(sprintf(" - baixando %d a %d", de, ate))
  # Só o bloco que alcança o ano corrente pode vir vazio, e só em janeiro: em
  # 2027-01-03 os blocos são 1997-2006, 2007-2016, 2017-2026 e 2027-2027, e o
  # último não tem pregão nenhum. Bloco de anos passados vazio é falha.
  baixa_bloco(de, ate, vazio_ok = ate >= ano_hoje)
})) %>%
  distinct(data, .keep_all = TRUE) %>%
  arrange(data)

cambio <- diario %>%
  mutate(ano = as.integer(format(data, "%Y"))) %>%
  filter(ano >= ano_inicial) %>%
  group_by(ano) %>%
  summarise(
    cambio_medio = mean(cambio),
    n_dias = n(),
    primeiro_dia = min(data),
    ultimo_dia = max(data),
    .groups = "drop"
  ) %>%
  # Ano parcial pela DATA, não pela contagem de dias. O ano corrente pode já
  # ter dado em dezembro e ainda assim estar incompleto, e um limiar de
  # "menos de N dias úteis" erra justamente aí. 20/12 é folgado o bastante
  # para feriado e recesso.
  #
  # E parcial é SÓ o ano corrente. Essa amarra é o que fecha um buraco entre
  # as duas conferências lá embaixo: um bloco truncado no meio da série — por
  # exemplo 2007-2016 voltando só até junho de 2010 — deixava 2010 com a data
  # de um ano inacabado, o que ligava `ano_parcial`, e a conferência de "ano
  # completo com poucos pregões" pula justamente os parciais. A média errada
  # de meio ano era gravada sem um pio, marcada como parcial. Ano passado
  # inacabado não existe: é download truncado, e para o script (ver abaixo).
  mutate(ano_parcial = ano == ano_hoje &
           ultimo_dia < as.Date(sprintf("%d-12-20", ano))) %>%
  arrange(ano)

## 5. Conferências e gravação ##############################

# Tudo que não fecha para aqui e não grava.

if (nrow(cambio) == 0) stop("nenhum dado de câmbio")

# O ano corrente fica de fora dos obrigatórios: em janeiro ele legitimamente
# não tem pregão nenhum. Mas isso vale só em janeiro — passado 20/01, não ter
# nenhum dia do ano corrente quer dizer que algo quebrou, não que a fonte está
# em recesso.
esperados <- seq(ano_inicial, ano_hoje - 1L)
faltando <- setdiff(esperados, cambio$ano)
if (length(faltando)) {
  stop("anos sem cotação nenhuma: ", paste(faltando, collapse = ", "))
}

if (!ano_hoje %in% cambio$ano &&
    Sys.Date() > as.Date(sprintf("%d-01-20", ano_hoje))) {
  stop(sprintf("a fonte não tem nenhum pregão de %d e já é %s; o SGS mudou ou saiu do ar",
               ano_hoje, format(Sys.Date(), "%d/%m")))
}

if (anyNA(cambio$cambio_medio)) stop("média anual com NA")

# O real valeu entre ~1,08 (1997) e ~5,65 (2021) por dólar. A faixa é larga de
# propósito: ela existe para pegar unidade trocada ou série errada, não para
# julgar política cambial.
fora <- cambio %>% filter(cambio_medio < 0.5 | cambio_medio > 12)
if (nrow(fora)) {
  stop("média anual fora da faixa plausível, confira a série do SGS: ",
       paste(sprintf("%d = %.2f", fora$ano, fora$cambio_medio), collapse = ", "))
}

# Ano passado que não vai de janeiro a dezembro é bloco truncado.
#
# Esta é a conferência que o `ano_parcial` amarrado ao ano corrente tornou
# possível: antes, um ano cortado no meio se disfarçava de parcial e escapava
# de tudo. As duas datas, porque o corte pode ser em qualquer ponta. Na base
# de hoje a folga é grande: o ano completo mais curto acaba em 29/12 (2023) e
# o que começa mais tarde começa em 04/01 (1999). A série 1 do SGS começa em
# 1984, bem antes do ano_inicial daqui, então nenhum ano da faixa começa tarde
# por falta de fonte.
cortados <- cambio %>%
  filter(ano != ano_hoje,
         ultimo_dia < as.Date(sprintf("%d-12-20", ano)) |
           primeiro_dia > as.Date(sprintf("%d-01-15", ano)))
if (nrow(cortados)) {
  stop("ano passado incompleto, download truncado: ",
       paste(sprintf("%d (%s a %s, %d pregões)", cortados$ano,
                     format(cortados$primeiro_dia, "%d/%m"),
                     format(cortados$ultimo_dia, "%d/%m"), cortados$n_dias),
             collapse = ", "))
}

# E ano completo com poucos dias úteis, que pega o buraco NO MEIO do ano, onde
# as duas pontas estão no lugar. Um ano normal tem entre 245 e 255 pregões.
ralos <- cambio %>% filter(!ano_parcial, n_dias < 200)
if (nrow(ralos)) {
  stop("ano completo com menos de 200 pregões, provável download truncado: ",
       paste(sprintf("%d = %d dias", ralos$ano, ralos$n_dias), collapse = ", "))
}

# Nunca perder ano que a base salva já tinha.
if (!is.null(salva) && !forcar_atualizacao) {
  perdidos <- setdiff(salva$ano, cambio$ano)
  if (length(perdidos)) {
    stop("a base nova perdeu anos que a salva tinha: ",
         paste(sort(perdidos), collapse = ", "))
  }
}

saveRDS(cambio, ARQ_SAIDA)

cat(sprintf("Gravado %s: %d anos (%d a %d), %d pregões, %.1f KB\n",
            ARQ_SAIDA, nrow(cambio), min(cambio$ano), max(cambio$ano),
            sum(cambio$n_dias), file.size(ARQ_SAIDA) / 1024))
parciais <- cambio %>% filter(ano_parcial)
if (nrow(parciais)) {
  cat(sprintf(" - ano parcial: %s\n",
              paste(sprintf("%d (até %s, %d pregões)", parciais$ano,
                            format(parciais$ultimo_dia, "%d/%m"), parciais$n_dias),
                    collapse = ", ")))
}
cat(sprintf(" - faixa: %.2f (%d) a %.2f (%d)\n",
            min(cambio$cambio_medio), cambio$ano[which.min(cambio$cambio_medio)],
            max(cambio$cambio_medio), cambio$ano[which.max(cambio$cambio_medio)]))
