# Dados do INPC (`data/inpc.rds`)

O script `data-raw/inpc.R` baixa o número-índice mensal do INPC (Índice Nacional de Preços ao Consumidor, IBGE), de janeiro de 1995 até o último mês publicado. É o índice usado no repositório para levar salários de anos diferentes a R$ de um mesmo ano.
Fonte: IBGE, tabela 1736 do SIDRA (variável 2289, nível Brasil), lida pela API de agregados do IBGE (`servicodados.ibge.gov.br/api/v3`). O `datazoom.amazonia` não tem função para índice de preços.

## Como atualizar

Na raiz do repositório:

```r
setwd("~/datazoom_viz")
source("data-raw/inpc.R")
```

O script baixa a série inteira (quatro consultas, uma por década) e a compara, mês a mês, com a base salva. Se for idêntica, avisa e para sem tocar no arquivo. Para regravar mesmo assim, use `forcar_atualizacao <- TRUE` no topo do script.

O script para com erro, sem gravar nada, se:

- a variável 2289 da tabela 1736 deixar de ser o número-índice do INPC com base em dez/1993 (o nome é conferido em toda consulta);
- faltar algum mês, vier mês repetido ou número-índice vazio;
- a variação de um mês para o outro sair de -5% a +10% (sinal de leitura errada, não de inflação);
- a nova base tiver menos meses que a salva (só passa com `forcar_atualizacao`).

Avisa, sem parar, se o último mês publicado tiver mais de três meses: o INPC de um mês sai por volta do dia 10 do mês seguinte.

Depois de atualizar o INPC, rodar de novo o export dos apps que o usam (hoje, `web/_export/export_cempre_mapa.R`; ver `web/_export/RUNBOOK_cempre.md`).

## Arquivo gerado

`inpc.rds`, uma linha por mês.

| Coluna | O que é |
|---|---|
| `ano` | Ano. |
| `mes` | Mês (1 a 12). |
| `inpc` | Número-índice do INPC, base dezembro de 1993 = 100. |

## Sobre os dados

- **Por que INPC, e não IPCA.** O INPC é calculado pelo IBGE para corrigir o poder de compra dos salários: mede a inflação das famílias com rendimento de 1 a 5 salários mínimos cuja pessoa de referência é assalariada. É o índice do reajuste do salário mínimo e das negociações salariais. O IPCA (1 a 40 salários mínimos) é o da meta de inflação, e o repositório já o usa para despesas em `data-raw/epe_energia_sistemas_isolados.R`. Para trocar: tabela 1737, variável 2266, mesma base.
- **Como deflacionar um valor anual.** Salário de um ano inteiro (como os do CEMPRE) é pago ao longo dos 12 meses, então o nível de preços daquele ano é a **média** dos 12 números-índices, e não o de dezembro. Para levar o valor do ano `t` a R$ do ano-base `b`:

  ```r
  inpc_anual <- readRDS("data/inpc.rds") %>%
    group_by(ano) %>%
    summarise(meses = n(), inpc_medio = mean(inpc)) %>%
    filter(meses == 12)            # só anos completos
  # valor_real = valor_nominal * inpc_medio[b] / inpc_medio[t]
  ```

- **Ano-base.** A base do índice (dez/1993 = 100) não importa: o fator é uma razão entre dois anos e ela se cancela. O que aparece na tela é o ano-base escolhido no export ("R$ de 2025").
- **Série mais longa.** A tabela 1736 começa em abril de 1979. O script começa em 1995 porque, antes do Plano Real, a série atravessa trocas de moeda e hiperinflação, e nenhum app do repositório usa esses anos.

