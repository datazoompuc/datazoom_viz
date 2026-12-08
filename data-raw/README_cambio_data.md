# Câmbio: dólar comercial de venda, média anual

`data/cambio_anual.rds`, gerado por `data-raw/cambio.R`.

## Fonte

Banco Central do Brasil, **SGS série 1**, "Taxa de câmbio - Livre - Dólar
americano (venda)", pela API pública do SGS. A média anual é calculada aqui,
não vem pronta da fonte.

**O que a série 1 é, exatamente:** a **PTAX de venda, cotação de fechamento**
do dia. Os dois nomes descrevem o mesmo número, e esta documentação já tratou
"PTAX" e "fechamento" como coisas diferentes. Conferido contra o próprio BCB
em 08/12/2026, no serviço PTAX do Olinda (`CotacaoDolarDia`): 04/12 dá
`cotacaoVenda` 5,69340 e a série 1 dá 5,6934; 07/12 dá 5,67060 contra 5,6706.
A PTAX de cada janela do dia é média de consultas a dealers; a do dia é a da
última janela, por volta das 13h. Isso importa porque o texto de
`unidades.cambio` viaja dentro do `denominadores.json` e pode aparecer na
interface.

Unidade: reais por dólar. Cobertura: 1997 em diante, um registro por ano.

**Para que serve.** O PIB municipal do IBGE vem em R$ mil correntes e a
exportação do Comex Stat em US$ FOB. Qualquer razão entre os dois precisa de
câmbio, não de deflator: com numerador e denominador no mesmo ano e na mesma
moeda, a inflação se cancela na divisão. Ver `web/_export/GUIA_base_long.md`
§4, "moeda, antes de deflator".

**Por que o diário agregado aqui**, e não uma média anual pronta do Banco
Mundial ou do IPEA: decisão do Antonio no comentário da issue #270, para manter
dentro do repositório tudo o que o app usa.

## Como atualizar

```r
setwd("<raiz do repositorio>")
source("data-raw/cambio.R")
```

Leva menos de um minuto. O download vem em blocos de dez anos, porque a API
recusa (HTTP 406) intervalos maiores numa série diária, e cada bloco fica em
cache no `tempdir()` para retomar na mesma sessão.

**Tem checagem de atualização, e ela é obrigatória.** O endereço da API é fixo
e o conteúdo cresce, então ninguém além deste script percebe que há pregão
novo. Antes de baixar tudo ele busca só o ano corrente e compara com o último
dia já salvo; se não houver novidade, sai sem gravar.

Nos primeiros dias de janeiro o ano corrente ainda não tem pregão nenhum, e aí
**a checagem recua para o ano anterior**: a novidade, se houver, está no fim de
dezembro do ano que acabou de fechar. Perguntar só pelo ano corrente deixaria
esses últimos dias passarem.

Para refazer mesmo sem novidade, depois de mudar o tratamento, ponha
`forcar_atualizacao <- TRUE` no topo.

**O script para e não grava** se: faltar algum ano entre 1997 e o anterior ao
atual; a média sair `NA`; alguma média cair fora da faixa de 0,5 a 12 reais por
dólar (a faixa existe para pegar unidade trocada ou série errada, não para
julgar política cambial); um ano passado não for de janeiro a dezembro, ou tiver
menos de 200 pregões, que são as duas caras de um download truncado; a fonte não
tiver nenhum pregão do ano corrente depois de 20 de janeiro; ou a base nova
perder algum ano que a salva já tinha — esta última só vale com
`forcar_atualizacao <- FALSE`, porque forçar a atualização é justamente dizer
que a base salva não manda.

**Tem teste, e ele não usa a rede.**

```r
setwd("<raiz do repositorio>")
source("data-raw/testa_cambio.R")   # ou Rscript data-raw/testa_cambio.R
```

São sete cenários, carregando o `cambio.R` num ambiente onde a fonte é uma
série sintética. É o que permite provocar de propósito o que a rede não deixa:
começo de janeiro, bloco truncado no meio da série e erro de servidor. A
costura é o `busca_http`, definido com `if (!exists(...))` justamente para o
teste poder substituí-lo. Ao mexer no script, rode o teste.

## Arquivo gerado

Uma linha por ano.

| Coluna | O que é |
|---|---|
| `ano` | chave |
| `cambio_medio` | média aritmética das PTAX de fechamento diárias do ano, em R$/US$ |
| `n_dias` | pregões que entraram na média |
| `primeiro_dia`, `ultimo_dia` | primeiro e último pregão observado no ano |
| `ano_parcial` | `TRUE` quando o ano ainda não fechou |

`ano_parcial` é decidido pela **data**, não pela contagem de dias: é `TRUE`
quando o último pregão do ano é anterior a 20 de dezembro. O ano corrente pode
já ter cotação em dezembro e ainda assim estar incompleto, e um limiar do tipo
"menos de N pregões" erra justamente aí.

E é `TRUE` **só para o ano corrente**. Ano passado inacabado não existe: é
download truncado, e aí o script para. Essa amarra não é detalhe — sem ela um
ano cortado no meio ganhava a data de um ano inacabado, ligava `ano_parcial`, e
a conferência de pregões ralos pula os parciais. A média de meio ano era
gravada em silêncio. Com 2025 cortado em 30 de junho, por exemplo, a média sai
5,7591 em vez de 5,5855, 3,1% para cima, e esse erro entra direto no "% do
PIB", que divide o PIB em reais por este câmbio.

## Sobre os dados

**É a cotação de venda, não a de compra nem a do meio.** A de compra é a série
10813. Venda é a convenção para converter um valor em reais para dólares. Trocar
a série muda o resultado na terceira casa, não mais.

**Média simples de pregões, sem ponderar por volume.** Um ano com câmbio calmo
e um ano com um pico curto podem ter a mesma média. Para a razão
exportação/PIB isso é aceitável, porque o numerador também é um agregado anual,
mas não use esta base para converter uma operação de uma data específica.

**O ano corrente é parcial e está marcado.** Não é descartado: quem consome
decide. A base de COMEX usa a mesma convenção, com `n_meses` e `ano_parcial`.

**Conferido contra outro publicador.** Comparando com o indicador
`PA.NUS.FCRF` do Banco Mundial (média anual oficial, mesma unidade), nos 29
anos em comum a diferença mediana é de 0,06% e a máxima de 0,36%, em 2002. A
diferença que sobra vem de o Banco Mundial usar uma base diária um pouco
diferente, não de erro de agregação.

**Não serve para deflacionar.** Converter moeda e corrigir inflação são coisas
distintas. Para comparar dólares entre anos distantes ainda falta um deflator,
e aí um índice americano, porque o numerador é dólar.

## Pendências

Não há workflow de atualização automática. Como o câmbio só é consumido junto
com o PIB municipal, que o IBGE publica com dois anos de atraso, rodar o script
quando o PIB sair é suficiente. Se um dia alguma tela passar a mostrar câmbio
do ano corrente, vale um workflow mensal, nos moldes do
`.github/workflows/check-comex-updates.yml`.
