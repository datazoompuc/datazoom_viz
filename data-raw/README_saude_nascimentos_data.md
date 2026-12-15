# Dados de nascimentos (`data/`)

O script `data-raw/saude_nascimentos.R` gera a base central de nascidos vivos do Sistema de Informações sobre Nascidos Vivos (SINASC/DATASUS), num único arquivo longo, para o Brasil inteiro.
Fonte: declarações de nascido vivo, arquivos nacionais `DNBR<ano>.dbc`, de 1996 até o último ano no manifest do pacote, via `datazoom.saude::load_births(raw_data = TRUE)`. A unidade é o número de nascidos vivos. Não há percentuais na base.

A base também é o denominador da mortalidade (`saude_mortalidade_base.rds`): a mortalidade infantil vai por mil nascidos vivos e a materna por 100 mil.

## Como atualizar

Na raiz do repositório:

```r
setwd("~/datazoom_viz")
source("data-raw/saude_nascimentos.R")
```

- **Anos.** Vêm do `available_time` do manifest do `datazoom.saude` (`datasus_sinasc`), a partir de `ano_inicial` (1996). Para forçar outro ano final, use `ano_final_manual`.
- **Sem checagem de atualização nem workflow.** Cada ano novo do SINASC é um arquivo novo no FTP do DATASUS, e o resolver do pacote atualiza o manifest. Rode o script quando o manifest ganhar um ano.
- **Quando para sem gravar.** O script para nestes casos:
  - um nascimento some na agregação ou nas junções;
  - os códigos de município sem correspondência no IBGE somam mais de 0,01% dos nascimentos;
  - aparecem códigos fora da codificação atual de gestação ou pré-natal a partir de 2000;
  - um indicador passa do total de nascidos;
  - a chave tem duplicata, ou há NA fora das colunas de gestação e pré-natal;
  - falta um ano do manifest, ou algum ano não tem as 27 UFs;
  - a base nova perde anos que a salva tinha (desligue com `forcar_atualizacao <- TRUE`).
- **Tempo.** Cada ano baixa o arquivo nacional do SINASC (cerca de 145 MB nos anos recentes). A carga de nov/2026 teve pico de 3,7 GB de memória. Cada ano agregado fica num cache em `tempdir()`: se o FTP cair, rodar de novo na mesma sessão retoma de onde parou.
- **Requisitos.** O `datazoom.saude` (`remotes::install_github("datazoompuc/datazoom.saude")`), o `datazoom.amazonia` (para a marca de Amazônia Legal) e internet (FTP do DATASUS e API de localidades do IBGE).

## Arquivo gerado

`saude_nascimentos_base.rds` é a **base central**, gravada com compressão xz. Chave: `ano × cod_municipio × faixa_etaria_mae × sexo`.

| Coluna | O que é |
|---|---|
| `ano` | Ano do nascimento (ano do arquivo do SINASC). |
| `cod_municipio` | Código IBGE de 7 dígitos do município de **residência da mãe**. Residência ignorada: `UF00000` com UF conhecida, `0000000` sem UF. |
| `municipio` | Nome com acento (API do IBGE); `Ignorado` para residência ignorada. |
| `uf` | Nome do estado; `Ignorada` quando o código é `0000000`. |
| `amazonia_legal` | `TRUE` para os municípios da Amazônia Legal. Residência ignorada conta como Amazônia Legal só nos estados que estão inteiros nela. |
| `faixa_etaria_mae` | `10-14`, `15-19`, …, `40-44`, `45+`, `ignorada`. Idade abaixo de 10 ou acima de 59 conta como ignorada. |
| `sexo` | Sexo do bebê: `feminino`, `masculino` ou `ignorado`. |
| `nascidos_vivos` | Número de nascidos vivos. |
| `baixo_peso` | Nascidos com menos de 2.500 g. |
| `peso_ignorado` | Peso não informado (vazio, 0 ou 9999). |
| `cesareos` | Nascidos de parto cesáreo. |
| `parto_ignorado` | Tipo de parto não informado. |
| `prematuros` | Nascidos com menos de 37 semanas de gestação. **NA de 1996 a 1999.** |
| `gestacao_ignorada` | Duração da gestação não informada. **NA de 1996 a 1999.** |
| `prenatal_7mais` | Nascidos de mães com 7 ou mais consultas de pré-natal. **NA de 1996 a 1999.** |
| `prenatal_ignorado` | Número de consultas não informado. **NA de 1996 a 1999.** |

## Sobre os dados

- **Contagens, não percentuais.** O percentual de baixo peso, por exemplo, sai no export como `baixo_peso / nascidos_vivos`, ou como `baixo_peso / (nascidos_vivos - peso_ignorado)` se o app quiser excluir os ignorados. Cada indicador traz a sua coluna de ignorados para isso.
- **Gestação e pré-natal só a partir de 2000.** De 1996 a 1998, o SINASC codificava esses campos de outro jeito: consultas com os códigos 1, 4, 8 e 9, e gestação com 1, 2, 5, 6, 8 e 9, inclusive um código 8 que não existe na codificação atual. 1999 mistura as duas. Sem a documentação da codificação antiga, essas colunas ficam NA nesses anos, em vez de uma conversão que não dá para conferir.
- **Quebra em prematuros em 2011.** A Declaração de Nascido Vivo nova, de 2011, mudou a forma de registrar as semanas de gestação. O percentual de prematuros salta de 7,2% em 2010 para 10,2% em 2011 e 12,5% em 2012, uma mudança de método, não de realidade. Não compare prematuros antes e depois de 2011 sem avisar.
- **Gravidez na adolescência.** São as faixas `10-14` e `15-19` da mãe.
- **Residência da mãe, não local do parto.** A base segue a mesma convenção da mortalidade, para que as duas se dividam corretamente.
- **Códigos de município antigos ou inválidos.** As regras são as mesmas da mortalidade. De 1996 a 1998, o DATASUS codificava o Rio de Janeiro por região administrativa (334501-334530), e o script converte esses códigos para o Rio (330455). No DF, que tem um único município, qualquer código diferente de `530000` (ignorado) vira Brasília (530010): em 1998, 581 nascimentos vinham por região administrativa, contra 47.836 já como Brasília. Códigos que não existem no IBGE viram residência ignorada da UF, e o script para se eles passarem de 0,01% dos nascimentos.
- **Sem linhas de zero.** Ausência vale zero.
- **Último ano.** Os anos no FTP são finais, mas o DATASUS pode revisar o mais recente.
- **Tamanho (carga de nov/2026).**
  - 2.085.210 linhas e 84.564.003 nascidos vivos, de 1996 a 2024.
  - 26.873 nascimentos têm residência ignorada.
  - O `.rds` tem 6,9 MB; em memória, a base ocupa 134 MB.
- **Conferência cruzada.** Com a base de mortalidade, a mortalidade infantil dá 25,5 por mil nascidos vivos em 1996 e 12,6 em 2024.

## Pendências

- **Codificação de gestação e pré-natal de 1996 a 1999.** Achar a documentação oficial (estrutura do SINASC daqueles anos) e, se der, converter para a codificação atual.
- **Rótulos em inglês das categorias** (`faixa_etaria_mae`, `sexo`) ficam para o export, que já precisa traduzir os nomes das medidas.
