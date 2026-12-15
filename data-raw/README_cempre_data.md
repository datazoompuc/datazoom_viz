# Dados do CEMPRE (`data/cempre_municipality_dza.rds`)

O script `data-raw/cempre_municipality.R` gera o número de empresas e outras organizações, o pessoal ocupado total e assalariado e os salários e outras remunerações de cada município do Brasil, em todos os anos que o IBGE publica (2006 em diante).
Fonte: IBGE, Estatísticas do Cadastro Central de Empresas (CEMPRE), via `datazoom.amazonia::load_cempre()`.

## Como atualizar

Na raiz do repositório:

```r
setwd("~/datazoom_viz")
source("data-raw/cempre_municipality.R")
```

O script compara os anos do manifest do `datazoom.amazonia` (`available_time` de `cempre`, hoje `2006-2024`) com os da base salva. Se forem os mesmos, para sem baixar nada. Senão, refaz a base inteira: uma consulta por UF e por ano, o que leva vários minutos. Para refazer mesmo sem ano novo (uma revisão do IBGE, por exemplo), use `forcar_atualizacao <- TRUE` no topo do script.

O script para com erro, sem gravar nada, se:

- o download de um ano vier sem mais de 2 municípios de alguma UF (consulta que falhou; cada ano é tentado 3 vezes);
- a base nova tiver menos anos que a salva (só passa com `forcar_atualizacao`);
- faltar um ano, houver chave repetida ou valor negativo;
- o `load_cempre()` devolver colunas com outros nomes (o IBGE reescreveu um rótulo).

Os anos já baixados ficam numa pasta temporária: se o script parar no meio, basta rodar de novo na mesma sessão do R.

Requer o `datazoom.amazonia` com o PR #386, "Update cempre", que lê a tabela 9418.

Depois de atualizar, regerar o mapa: `web/_export/RUNBOOK_cempre.md`.

## Arquivo gerado

`cempre_municipality_dza.rds`, uma linha por município × ano (grade completa: 5.570 municípios em todos os anos).

| Coluna | O que é |
|---|---|
| `cod_ibge` | Código IBGE do município (7 dígitos), em texto. |
| `ano` | Ano de referência. |
| `cempre_n_empresas_organizacoes` | Número de empresas e outras organizações com unidade local no município. |
| `cempre_n_ocupados` | Pessoal ocupado total em 31 de dezembro: assalariados mais sócios e proprietários. |
| `cempre_n_ocupados_assalariados` | Pessoal ocupado assalariado em 31 de dezembro. |
| `cempre_salarios_remuneracoes` | Salários e outras remunerações pagos no ano, em **R$ mil** correntes. |
| `tabela_sidra` | Tabela do SIDRA de onde vem o ano: `6449` (2006-2021) ou `9418` (2022 em diante). |

## Sobre os dados

- **Só o setor formal.** O CEMPRE cobre empresas e outras organizações ativas com CNPJ, inclusive órgãos públicos e entidades sem fins lucrativos. Não inclui MEI nem trabalho informal.
- **Quebra de série em 2022.** No CEMPRE 2022 o IBGE mudou as fontes (eSocial) e a forma de incorporar os CNPJ da Receita Federal (Nota técnica 01/2024). O número de empresas no Brasil vai de 5,75 milhões em 2021 para 9,43 milhões em 2022 sem que a economia tenha mudado nessa proporção. Os anos de `tabela_sidra` diferentes não devem ser comparados entre si.
- **Por que há NA (poucos, todos antes de 2013).**
  - *Município que ainda não existia.* Seis municípios foram instalados depois de 2006 e não têm dado nos primeiros anos: Nazária (PI, até 2008), Balneário Rincão (SC) e Paraíso das Águas (MS, até 2011), Mojuí dos Campos (PA), Pescaria Brava (SC) e Pinto Bandeira (RS, até 2012). Na Amazônia Legal, só Mojuí dos Campos, desmembrado de Santarém.
  - *Valor omitido pelo IBGE.* Em municípios com pouquíssimas empresas, o IBGE não publica o valor que identificaria uma delas ("X" no SIDRA), e o pacote o transforma em NA. São cerca de 15 linhas, quase sempre o pessoal assalariado ou os salários.

  O script lista os dois casos no fim de cada execução.
- **Saltos em municípios pequenos.** De um ano para o outro, o pessoal ocupado de um município pequeno às vezes cai ou sobe várias vezes (Anori, AM: 514 em 2007, 62 em 2008, 607 em 2009). Já estava assim na base anterior, que vinha do mesmo pacote. Uma causa possível é a prefeitura, quase sempre o maior empregador, faltar na declaração de um ano. Vale conferir no SIDRA antes de tirar conclusão sobre um município pequeno.
