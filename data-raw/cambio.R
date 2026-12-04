############################################################
#### CÂMBIO: dólar comercial de venda (PTAX), média anual
#### Gera, em ./data/, a base longa cambio_anual.rds.
####
#### Fonte: Banco Central do Brasil, SGS série 1 ("Taxa de câmbio - Livre -
#### Dólar americano (venda)"), cotação DIÁRIA de fechamento, via a API
#### pública do SGS. A média anual é calculada aqui.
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

baixa_bloco <- function(de, ate, usar_cache = TRUE) {
  arq <- file.path(pasta_cache, sprintf("%d_%d.rds", de, ate))
  if (usar_cache && file.exists(arq)) return(readRDS(arq))
  d <- com_tentativas(function() {
    bruto <- fromJSON(url_sgs(de, ate))
    if (!is.data.frame(bruto) || !all(c("data", "valor") %in% names(bruto))) {
      stop("resposta sem as colunas data/valor")
    }
    bruto %>%
      transmute(data = as.Date(data, format = "%d/%m/%Y"),
                cambio = as.numeric(valor))
  }, sprintf("SGS %d-%d", de, ate))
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
  recente <- baixa_bloco(ano_hoje, ano_hoje, usar_cache = FALSE)
  ultimo_dia_fonte <- max(recente$data)
  ultimo_dia_salvo <- salva$ultimo_dia[salva$ano == ano_hoje]
  if (length(ultimo_dia_salvo) == 1 && ultimo_dia_salvo >= ultimo_dia_fonte) {
    cat(sprintf("Sem novidade: a base já vai até %s. Nada a fazer.\n",
                format(ultimo_dia_salvo, "%d/%m/%Y")))
    quit(status = 0)
  }
}

## 4. Média anual ##########################################

blocos <- seq(ano_inicial, ano_hoje, by = ANOS_POR_BLOCO)
diario <- bind_rows(lapply(blocos, function(de) {
  ate <- min(de + ANOS_POR_BLOCO - 1, ano_hoje)
  message(sprintf(" - baixando %d a %d", de, ate))
  baixa_bloco(de, ate)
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
  mutate(ano_parcial = ultimo_dia < as.Date(sprintf("%d-12-20", ano))) %>%
  arrange(ano)

## 5. Conferências e gravação ##############################

# Tudo que não fecha para aqui e não grava.

if (nrow(cambio) == 0) stop("nenhum dado de câmbio")

esperados <- seq(ano_inicial, ano_hoje)
faltando <- setdiff(esperados, cambio$ano)
if (length(faltando)) {
  stop("anos sem cotação nenhuma: ", paste(faltando, collapse = ", "))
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

# Ano completo com poucos dias úteis quer dizer download truncado. Um ano
# normal tem entre 245 e 255 pregões.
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
