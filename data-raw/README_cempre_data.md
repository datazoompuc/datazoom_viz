# Base municipal do CEMPRE

A base contém os quatro indicadores agregados do Cadastro Central de Empresas
(CEMPRE) por município e ano, obtidos diretamente da API do SIDRA/IBGE. Nesta
versão, a cobertura é 2006–2021 e corresponde à série histórica da tabela 6449,
classificação CNAE 2.0 = Total (código 117897).

## Como atualizar

Na raiz do repositório:

```sh
Rscript data-raw/cempre_municipality.R
```

O script lê os anos disponíveis no manifest de `datazoom.amazonia` e usa
`ano_final_manual <- 2021` para incluir o último ano da tabela 6449, confirmado
no SIDRA. O manifest instalado pode parar em 2020. O script não acompanha
automaticamente as tabelas 2022–2024, que pertencem a uma série metodologicamente
distinta.

Antes de baixar dados municipais, o script consulta os totais estaduais de todos
os anos da tabela e confere a soma municipal da base salva, com tolerância de
1%. Uma divergência maior, uma falha de conexão após três tentativas, códigos
inesperados, anos ausentes, duplicatas ou resposta incompleta interrompem a
execução sem substituir o RDS. As respostas validadas ficam em cache em
`tempdir()` durante a sessão. Por padrão, baixa só os anos faltantes; ajuste
`forcar_atualizacao <- TRUE` para reprocessar a série inteira.

Essa conferência estadual é uma barreira contra UFs/anos faltantes e diferenças
grandes. Ela não detecta toda revisão municipal pequena que se compense dentro
de uma UF; para substituir os valores de todos os anos pelos valores atuais do
SIDRA, use a atualização forçada depois de revisar a cobertura.

O pacote `datazoom.amazonia` precisa fornecer `dataset_meta()` e
`parse_years()`. A coleta de dados é feita na API pública do SIDRA, para não
depender do limite de anos do `load_cempre()` instalado.

## Arquivo gerado

Arquivo: `data/cempre_municipality_dza.rds`.

Chave: `cod_ibge × ano`; uma linha por município e ano. O esquema largo é
mantido por compatibilidade com consumidores existentes, inclusive scripts de
Shiny e o mapa web.

| Coluna | O que é |
|---|---|
| `cod_ibge` | Código IBGE municipal de sete dígitos, armazenado como texto |
| `ano` | Ano de referência |
| `cempre_n_empresas_organizacoes` | SIDRA 2585: empresas e outras organizações |
| `cempre_n_ocupados` | SIDRA 707: pessoal ocupado total |
| `cempre_n_ocupados_assalariados` | SIDRA 708: pessoal ocupado assalariado |
| `cempre_salarios_remuneracoes` | SIDRA 662: salários e outras remunerações, em mil R$ |

## Sobre os dados

- A fonte é a API do SIDRA/IBGE: tabela 6449, total de todas as atividades
  CNAE 2.0 (117897), nível municipal.
- A tabela antiga cobre 2006–2021. O valor de salários permanece na unidade
  publicada (mil R$) nesta base; o exportador do mapa converte para R$.
- Valores ausentes da fonte permanecem como `NA`; zeros válidos permanecem zero.
  O script não preenche nem remove observações.
- O SIDRA retorna códigos municipais que não existiam em determinados anos com
  células não disponíveis. Isso não deve ser interpretado como valor zero.
- Os valores são nominais; esta base não aplica deflator.
- O IBGE informa quebra metodológica em 2022. Os dados de 2022–2024 ficam fora
  desta série e não devem ser anexados como continuidade comparável. Ver a
  [Nota técnica 01/2024 do IBGE](https://www.ibge.gov.br/biblioteca/visualizacao/livros/liv102096.pdf).
- O mapa lê esta base central por meio de
  `web/_export/export_cempre_mapa.R`. O script de exportação fica em
  `web/_export/`; o JavaScript não lê o RDS.

## Pendências

- Atualizar o manifest de CEMPRE em `datazoom.amazonia` para refletir 2021 na
  tabela 6449.
- Planejar separadamente como armazenar e mostrar a série 2022–2024 após a
  quebra metodológica.
