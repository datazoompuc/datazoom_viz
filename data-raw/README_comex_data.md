# Dados da COMEX (`data/`)

O script `data-raw/comex.R` gera a base central da COMEX, num único arquivo, sem tabelas auxiliares.
Fonte: Comex Stat / MDIC, exportações por município (`datazoom.amazonia::load_br_trade(dataset = "export_mun")`), restrito à Amazônia Legal. Valores em US$ FOB **nominais** (sem deflator) e quantidade em kg líquido.

## Como atualizar

Na raiz do repositório:

```r
setwd("~/datazoom_viz")
source("data-raw/comex.R")
```

O script possui checagem automática integrada: antes de iniciar o reprocessamento de todos os anos, ele baixa a amostra do ano mais recente via `datazoom.amazonia::load_br_trade(dataset = "export_mun", time_period = ano_final)` e compara o último mês e ano disponíveis com os registrados na base local `data/comex_exp_munic_base.rds`. Se os dados forem iguais (sem novos meses ou anos na fonte oficial), o script encerra imediatamente com status 0 sem baixar a série histórica novamente. Havendo dado novo ou caso a base local não exista, o processamento completo de todos os anos prossegue normalmente.

Além da execução manual, a verificação e a atualização rodam automaticamente nos dias 7, 9, 12 e 15 de cada mês, às 09:00 UTC (06:00 BRT), no GitHub Actions (o MDIC publica os dados consolidados do mês por volta do dia 6 a 7) (`.github/workflows/atualiza-comex.yml`, "Atualiza COMEX"). O robô roda este script e, se a base mudou, roda também `web/_export/export_comex_exp_municipio.R` e **abre um PR** com a base e os JSON do app (`web/comex_exp_municipio/data/`), para revisão antes do merge; se o MDIC não publicou mês novo, ele não faz nada. O robô avisa no Slack quando abre o PR e também quando a rodada agendada falha (nesse caso abre uma issue). O merge do PR dispara o `deploy-pages.yml`, que atualiza o app.

Para rodar o robô na mão: aba Actions → "Atualiza COMEX" → Run workflow (a partir da `main`). A opção `forcar` refaz tudo mesmo sem mês novo e `abrir_pr` abre o PR. Fora do Actions, a variável de ambiente `COMEX_FORCAR=true` tem o mesmo efeito de forçar.

O servidor do MDIC não envia o certificado intermediário (SERPRO). Windows e Mac completam a cadeia sozinhos; o Linux do GitHub Actions não. Por isso o `comex.R` testa a conexão uma vez e, se falhar por certificado, usa a cadeia que vem no `datazoom.amazonia` (`inst/extdata/tls/balanca-serpro-chain.pem`, PR #363). A verificação de certificado continua ligada.

O último ano vem do `available_time` do manifest do `datazoom.amazonia` (`ano_inicial` é o único parâmetro; use `ano_final_manual` para forçar outro).

O servidor do MDIC (balanca.mdic.gov.br) costuma derrubar conexões em arquivos grandes. Por isso os downloads usam o curl do sistema, que retoma de onde caiu e repete em caso de erro, e o script tenta cada ano até 5 vezes. Os anos já baixados ficam guardados, então, se o script parar em algum ano, basta rodar de novo na mesma sessão do R.

O script para sem gravar se uma grafia errada que ele corrige (ver "Rótulos corrigidos" abaixo) não aparecer mais nos nomes do MDIC. Isso quer dizer que a fonte foi consertada: apague a entrada correspondente de `CORRECOES_ROTULO` (e de `NOMES_ANTIGOS` no `app.js` só se não houver mais link publicado com a grafia velha) e rode de novo.

O script precisa do `datazoom.amazonia` com o PR "Comex resolver migration" (#354), já no master: o ano final e a URL dos arquivos de nomes do MDIC (linha `comex_dic` do manifest) são lidos com funções internas do pacote (`:::`).

## Arquivo gerado

`comex_exp_munic_base.rds` é a **base central**, em formato longo, com uma linha por ano × SH4 × município × país de destino. Os nomes de município, país e produto já vêm juntados, então não há arquivos auxiliares.

| Coluna | O que é |
|---|---|
| `ano` | Ano da exportação. |
| `cod_sh4`, `cod_sh2` | Códigos do produto (posição SH4 e capítulo SH2, com zeros à esquerda). |
| `cod_municipio`, `uf` | Município (código IBGE) e UF de origem. |
| `municipio` | Nome do município com acento e a UF no fim (ex.: "Abadiânia - GO"), do `UF_MUN.csv` do MDIC. |
| `cod_pais` | Código SISCOMEX do país de destino (3 dígitos). |
| `valor_fob` | Valor exportado, US$ FOB nominais. |
| `kg_liquido` | Quantidade, em kg líquido. |
| `n_meses`, `ano_parcial` | Meses publicados no ano; `ano_parcial` é `TRUE` quando há menos de 12. |
| `pais_pt`, `pais_en` | Nome do país de destino em português e em inglês (`PAIS.csv` do MDIC). |
| `sh4_pt`, `sh4_en` | Nome da posição (SH4) em português e em inglês. |
| `sh2_pt`, `sh2_en` | Nome do capítulo (SH2) em português e em inglês. |
| `sec_pt`, `sec_en` | Nome da seção em português e em inglês. |

Os nomes de produto vêm do `NCM_SH.csv`, os de país do `PAIS.csv` e os de município do `UF_MUN.csv`, todos do mesmo servidor do MDIC (a URL vem do manifest do pacote, trocando só o nome do arquivo). O script confere, antes de salvar, que não há chave duplicada, que os totais de `valor_fob` e `kg_liquido` são iguais aos do dado bruto e que nenhum nome ficou vazio.

## Sobre os dados

- **Sem deflator.** Decisão de out/2026: valor nominal e quantidade (kg). A quantidade serve de base para calcular valor real depois.
- **Ano parcial.** O ano mais recente pode ter menos de 12 meses (em 2026, só parte do ano). `n_meses` e `ano_parcial` marcam isso. Nas séries, o último ponto cai por esse motivo.
- **País de destino.** A base não soma sobre países: para obter o total por município e produto, some `valor_fob` e `kg_liquido` agrupando por `ano`, `cod_sh4`, `cod_municipio` e `uf`.
- **O município é o da SEDE do exportador, não o da produção.** O MDIC atribui a exportação ao domicílio fiscal da empresa exportadora, "independente da UF onde tenham sido produzidas/extraídas as mercadorias exportadas" ([FAQ do MDIC](https://www.gov.br/mdic/pt-br/assuntos/comercio-exterior/estatisticas/perguntas-frequentes-faq)). Município e produção só coincidem quando o exportador é o próprio produtor. O MDIC avisa que isso concentra a estatística em municípios com porto, e na prática também nos de sede de trading.

  Isso vira ruído visível em qualquer indicador que compare a exportação com a economia local. Dividindo pelo PIB municipal, Tupirama (TO) dá 571% em 2023 e 29 municípios passam de 100% (a mediana é 8%). Parte disso é real, porque exportação é valor bruto e PIB é valor adicionado; parte é a sede do exportador.
- **Os totais por UF não batem com os do módulo "Dados Gerais" do MDIC**, e isso é esperado: lá a atribuição é ao estado PRODUTOR, aqui é à sede do exportador. O próprio MDIC diz que os dois módulos têm metodologias distintas e não devem ser comparados ([FAQ, item 10](https://www.gov.br/mdic/pt-br/assuntos/comercio-exterior/estatisticas/perguntas-frequentes-faq/12-por-que-a)).
- **Rótulos corrigidos.** O MDIC publica erros de digitação em nomes de seção e de capítulo. Em `sec_pt`: "indútrias" (capítulos 16 a 24) e "dossociação" (capítulo 15). Em `sec_en`: "clevage" (capítulo 15), "Lives animals" (1 a 5), "textiles articles" (50 a 63), "wlaking-sticks" e "floweres" (64 a 67), "accessoires" (84 e 85) e "Part and accessories" (90 a 92). Em `sh2_pt`: "Minerios" (capítulo 26). Em `sh2_en`: "Lnitted" (capítulo 60). O script corrige antes das checagens (`CORRECOES_ROTULO` em `comex.R`). Nada mais é alterado nos nomes da fonte.
- **Município só existe até SH4.** O MDIC não publica o detalhe municipal abaixo disso, para preservar o sigilo da pessoa jurídica.

## Arquivos em `data/`

Sobra **um arquivo**: `data/comex_exp_munic_base.rds`, a base central longa gerada por
este script. Todos os `comex_exp_*` antigos (bases largas, matrizes transpostas, % mundial
e os dicionários CSV), o `comex_exp_munic_sh4_sel.rds` do mapa e o `comex_munic_raw.rds`
foram removidos.

Toda a geração de JSON e GeoJSON da visualização web (`web/comex_exp_municipio/`) sai
dessa base, por `web/_export/export_comex_exp_municipio.R`. O mapa deixou de ter script
próprio: era `export_comex_mapa.R`, hoje faz parte do mesmo export.

Os apps Shiny que liam os arquivos removidos continuam no repositório e **vão quebrar se
forem redeployados**, porque o `config/app_manifest.csv` ainda resolve as dependências
pelos nomes antigos. Estão listados nas Pendências.

## Pendências

Os oito apps Shiny do COMEX foram **removidos** em nov/2026, junto com os
`scripts/` e as entradas em `config/`. Três viraram o app estático em
`web/comex_exp_municipio/` (a série temporal original, o ranking de produtos
SH4 e o mapa, hoje a vista Mapa) e cinco saíram da página do site.

Eles continuam publicados no shinyapps.io até alguém encerrar por lá, e as
páginas dos cinco continuam no repositório do site.

- `data/paises_traducao.csv` ficou órfão: era lido pelo `app_rk_comex_exp_paises.R`, que foi removido, e nenhum script de `data-raw/` o gera. Pode sair numa limpeza.
