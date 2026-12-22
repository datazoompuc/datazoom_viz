# Base municipal e estadual do CEMPRE

A base central data/cempre.rds reúne os indicadores do Cadastro Central de Empresas (CEMPRE) por município e estado. Os dados vêm de datazoom.amazonia::load_cempre(), fonte tratada que consulta o SIDRA/IBGE.

O manifest atual do pacote informa anos de 2006 a 2024. O IBGE publica esses anos em duas tabelas:

- **Tabela 6449, 2006–2021:** série encerrada em 2021.
- **Tabela 9418, 2022–2024:** série iniciada após quebra metodológica.

As duas séries ficam na base, identificadas pela coluna tabela. Os valores de 2021 e 2022 não devem ser tratados como uma variação temporal comparável. O mapa exibe 2006–2024 e marca a quebra em 2022; o app avisa quando uma comparação atravessa essa mudança. A [Nota Técnica 01/2024 do IBGE](https://www.ibge.gov.br/biblioteca/visualizacao/livros/liv102096.pdf) descreve a mudança de fontes e a incorporação de novos registros. A ampliação do universo em 2022 afeta a comparação com 2021.

Como ilustração, o IBGE divulgou cerca de [5,7 milhões em 2021](https://agenciadenoticias.ibge.gov.br/media/com_mediaibge/arquivos/dcc67d437f0926c1d7a99627f82be6f1.pdf) e [9,4 milhões em 2022](https://www.ibge.gov.br/biblioteca/visualizacao/livros/liv102093.pdf) de empresas e outras organizações. A diferença entre esses totais não mede crescimento anual comparável.

## Como atualizar

Instale a versão atual de datazoom.amazonia:

    remotes::install_github("datazoompuc/datazoom.amazonia")

Na raiz do repositório, execute:

    Rscript data-raw/cempre.R

O script lê available_time do manifest do pacote, sem assumir que os anos são contínuos. Antes do download municipal, consulta os totais estaduais de todos os anos e compara cada código-ano-variável com a base salva. Assim, detecta anos novos e revisões que alteram os totais estaduais. Revisões municipais que preservem esses totais exigem uma atualização forçada.

Cada consulta pode ser repetida até três vezes em falhas de conexão. As respostas validadas do loader ficam em cache temporário durante a sessão. O script pode construir data/cempre.rds do zero. Erros de cobertura, chaves duplicadas, divergência acima de 1% entre somas municipais e totais estaduais ou ausência de anos interrompem a execução sem substituir a base existente. Para refazer toda a série mesmo sem diferenças, altere forcar_atualizacao <- FALSE para TRUE no topo do script.

A versão atual do pacote é necessária: versões antigas podem informar somente 2006–2020 e não roteiam os anos entre as tabelas 6449 e 9418.

## Arquivo gerado

Arquivo: data/cempre.rds.

Chave: nivel × cod_ibge × ano. Há uma linha por estado ou município e ano. A base inclui o campo amazonia_legal para permitir recortes geográficos sem restringir a base central à Amazônia Legal.

| Coluna | O que é |
|---|---|
| nivel | estado ou municipio |
| cod_ibge | Código IBGE em texto: dois dígitos para estado e sete para município |
| nome | Nome territorial com a sigla da UF |
| uf | Sigla da unidade da Federação |
| amazonia_legal | Indicador territorial 0/1; nos municípios vem da tabela geográfica do pacote |
| ano | Ano de referência informado pelo IBGE |
| tabela | Tabela SIDRA de origem: 6449 ou 9418 |
| cempre_n_empresas_organizacoes | Número de empresas e outras organizações |
| cempre_n_ocupados | Pessoal ocupado total |
| cempre_n_ocupados_assalariados | Pessoal ocupado assalariado |
| cempre_salarios_remuneracoes | Salários e outras remunerações, em mil reais |
| registro_com_valor | TRUE se ao menos um indicador numérico está disponível após a conferência |

A base mantém todas as combinações dos municípios dos metadados do pacote com os anos do manifest. Se nenhum indicador numérico for retornado, registro_com_valor fica FALSE. Ausências parciais também são preservadas. A conversão numérica do loader pode perder a distinção entre símbolos do SIDRA, conforme o diagnóstico abaixo.

## Diagnóstico das ausências

Na comparação das 176 células inicialmente NA com a [API SIDRA, tabela 6449](https://apisidra.ibge.gov.br/values/t/6449/n6/1200328,1200435,1504752,2100105,2104651,2105658,2107209,2109759,2111672,2206720,2801108,2806909,4212650,4217154,4220000,4314548,5006275,5006358/p/2006,2007,2008,2009,2010,2011,2012/v/2585,707,708,662/c12762/117897?formato=json), foram encontrados 144 símbolos `...`, 22 símbolos `X` e 10 símbolos `-`. Pelas [convenções do IBGE](https://www.ibge.gov.br/biblioteca/visualizacao/livros/liv101677.pdf), `...` indica dado indisponível, `X` indica sigilo e `-` indica zero exato.

O loader interno não preserva os símbolos, mesmo com raw_data = TRUE. Por isso, data-raw/cempre_simbologia.R usa o sidrar, leitor utilizado pelo próprio pacote, com value_type = "character" somente nos anos e UFs com ausências. Apenas `-` vira zero. Os demais símbolos continuam NA. A base atual contém 10 zeros recuperados e 166 células NA. A consulta complementar usa tentativas de conexão e valida as chaves antes da gravação.

As 144 células indisponíveis correspondem a 36 linhas com os quatro indicadores ausentes. Os municípios são Mojuí dos Campos (1504752, 2006–2012), Nazária (2206720, 2006–2008), Pescaria Brava (4212650, 2006–2012), Balneário Rincão (4220000, 2006–2011), Pinto Bandeira (4314548, 2006–2012) e Paraíso das Águas (5006275, 2006–2011). Há mais 14 linhas com ausência parcial. A ausência é compatível com a instalação posterior desses municípios, mas o símbolo sozinho não comprova a causa de cada caso.

Há também variação em valores publicados, como o pessoal ocupado de Anori (AM), com 514 em 2007, 62 em 2008 e 607 em 2009. A causa dessa oscilação não foi verificada.

## Sobre os dados e consumidores

- Os quatro indicadores são agregados do CEMPRE para a CNAE 2.0 total, conforme o tratamento de load_cempre().
- Salários e remunerações permanecem em mil reais como publicados; o exportador do mapa converte para reais para manter o contrato atual do app.
- A base central preserva os valores nominais em mil reais. O mapa oferece valores nominais e valores corrigidos pelo INPC, em reais do último ano completo disponível.
- A tabela 6449 termina em 2021. A série da tabela 9418 começa em 2022; a mudança de nível de 2021 para 2022 reflete uma quebra metodológica, não crescimento anual comparável.
- O exportador inclui a identificação da tabela, rótulos sobre o escopo formal e um aviso visual da quebra. Ele não liga os segmentos da série através de 2022 na linha temporal.
- Medidas por população usam a população municipal disponível. Quando falta um ano inteiro entre dois anos publicados, o exportador estima a população pela média geométrica dos vizinhos. A estimativa de 2023 é identificada no mapa e nos atributos. Ausências restantes são preservadas.
- data/cempre_municipality_dza.rds é uma projeção municipal da base central no esquema legado de seis colunas. O script data-raw/cempre_municipality.R a atualiza após a execução do construtor central. É lida por apps/app_map_dz_munic_cempre.R, data-raw/dz_munic.R e data-raw/map_dz_munic_prodes_data.R. Esses consumidores ainda precisam considerar a quebra de série ao incorporar os novos anos.

## Pendências

- Migrar os consumidores antigos antes de descontinuar a base cempre_municipality_dza.rds.
- A atualização do pacote datazoom.amazonia e do manifest é necessária quando o IBGE publicar novos anos ou alterar o roteamento das tabelas.
