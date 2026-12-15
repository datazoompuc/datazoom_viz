# Como derivar os JSON de um app web a partir de uma base

## 1. Objetivo e para quem é

Este documento é para quem vai desenhar os dados de um app web novo, ou mexer
nos dados de um que já existe. Ele explica **como decidir** quais arquivos JSON
gerar, em que formato, e em quantos scripts, de forma a não repetir a
multiplicação de `.rds` que existe hoje.

Não é um passo a passo de execução. Como rodar os scripts, conferir o resultado
e publicar está em `RUNBOOK_comex.md`. O receituário de código para derivar
os JSON de uma base longa, com as armadilhas que apareceram na migração do
COMEX, está em `GUIA_base_long.md`. Os três ficam lado a lado em
`data-raw/`: este diz por quê, o guia diz como, o runbook diz o que rodar.

Os exemplos vêm do `web/comex_exp_municipio/`, que é o app mais completo
hoje, mas os princípios valem para qualquer um.

---

## 2. Dois princípios centrais

Quase toda a multiplicação de arquivos vem de desrespeitar um destes dois.

### 2a. Uma base, muitas derivações

O padrão caro é dar a cada visualização o seu próprio arquivo pré-agregado.
Como cada visualização quer um recorte diferente, o número de arquivos cresce
junto com o número de telas, e qualquer correção precisa ser aplicada em todos.

Dois exemplos concretos do estado atual:

- `data/comex_exp_munic_sec.rds` tem 596 linhas por 449 colunas, com municípios
  nas colunas. `data/comex_exp_sec_munic.rds` tem 6.297 por 24, com categorias
  nas colunas. **São o mesmo dado transposto** (as somas batem). Existem dois
  arquivos porque duas telas queriam a tabela virada de jeitos diferentes.
- O mesmo par se repete em SH2 (`comex_exp_munic_sh2.rds` e
  `comex_exp_sh2_munic.rds`).

Com uma base longa, nada disso precisa existir em disco. Virar a tabela é um
`group_by` diferente no momento de gerar o JSON, não um arquivo novo. Quem
decide o formato é quem exporta, e exportar é barato.

**Regra:** o `.rds` guarda o grão, não o recorte. Se dois arquivos contêm a
mesma informação em formatos diferentes, um deles não deveria existir.

### 2b. Enviar o grão, não a resposta

Este corta mais arquivo que o anterior, e é o menos intuitivo.

A tentação é pré-calcular o que a tela mostra. O ranking de municípios para
2025, filtrado por categoria X, ordenado por valor — isso é um resultado, e dá
para gerar um arquivo com ele. O problema é que são 29 anos vezes 22 categorias
SEC vezes duas medidas, e isso já são mais de mil arquivos para uma única tela.

O app não faz isso. Ele recebe `municipality_totals.json`, que é só
município × ano × valor, e **ordena no navegador**. Trocar de ano, de filtro ou
de ordenação não busca nada novo: é um `sort` em memória, instantâneo. O mesmo
dado alimenta o ranking, as tendências, o explorar e a variação, que são quatro
telas diferentes lendo um arquivo só.

**Regra:** se o navegador consegue derivar o resultado a partir do que já
baixou, mande o grão e deixe ele derivar. Só pré-calcule quando a conta for
pesada demais para o cliente ou exigir dados que ele não tem.

---

## 3. Dois recortes que não se confundem

Este é o erro conceitual mais fácil de cometer, e vale deixar explícito:

| | decidido por | pergunta que responde |
|---|---|---|
| **Recorte dos arquivos JSON** | o navegador | o que precisa estar disponível, e quando? |
| **Recorte dos scripts** | dependências e cadência | o que é caro ou chato de rodar junto? |

São eixos independentes. Um script só pode gerar quinze arquivos JSON, e três
scripts podem gerar um arquivo cada. Decidir um não decide o outro.

Juntar os dois é o que produz o pior resultado possível: um script por
visualização, cada um relendo a mesma base e refazendo agregação parecida.

---

## 4. Decidindo o recorte dos arquivos JSON

O critério é o tempo até a primeira tela útil. Tudo que não é necessário para
desenhar a primeira tela deve estar em arquivo separado, carregado só quando o
usuário pedir.

No app de COMEX hoje:

| | tamanho | quando carrega |
|---|---|---|
| carga inicial | 0,9 MB | sempre |
| sob demanda | 11,2 MB | só se o usuário abrir aquela visualização |

São **93% do payload adiado**. Quem abre o app, olha o ranking e fecha baixou
0,9 MB em vez de 12 MB. O que fica para depois:

- SH2 (281 KB + 594 KB + 33 KB) — só se trocar a agregação de produto
- `product_ranking.json` (1,7 MB) — só se filtrar por produto SH4
- país (225 KB + 1,8 MB + 31 KB) — só se abrir a orientação Países
- o mapa (6,4 MB, quase tudo fronteira de estado) — só se abrir o Mapa

A proporção melhorou quando país entrou: a dimensão nova acrescentou 2 MB ao
total sem tocar num byte da carga inicial. É assim que tem que ser.

Do lado do dado, isso exige que o recorte seja previsível: um arquivo por
unidade que o usuário pode pedir. Do lado do app, cada um desses tem uma função
`ensure*Loaded()` que busca na primeira vez e guarda daí em diante.

**Regra prática:** se mais da metade dos usuários não vai usar aquele dado, ele
não deve estar na carga inicial.

---

## 5. Os quatro formatos, e quando usar cada um

### 5a. Série simples

Array de objetos, um por observação:

```json
[{"municipio": "Belém - PA", "ano": 1997, "valor": 20008803}, ...]
```

Usado em `municipality_totals.json` (740 KB) e `region_totals.json`. Legível,
trivial de gerar com `jsonlite::write_json(..., dataframe = "rows")`, e
suficiente quando o volume é pequeno. É o default: só saia dele quando houver
motivo.

### 5b. Cross-product esparso

Quando o dado é o cruzamento de várias dimensões, a grade cheia é quase toda
zero e repetir o nome das dimensões em cada célula domina o arquivo.

Densidade real no COMEX:

| grade | células possíveis | preenchidas | densidade |
|---|---|---|---|
| município × categoria SEC × ano | 297.000 | 18.978 | 6,4% |
| município × categoria SH2 × ano | 1.309.500 | 31.060 | 2,4% |
| município × país × ano | 3.199.500 | 86.763 | 2,7% |

O formato usado em `municipality_composition_*.json` é:

```json
{
  "municipios": ["Abaetetuba - PA", "Abel Figueiredo - PA", ...],
  "produtos":   ["Animais vivos...", "Produtos minerais", ...],
  "cells":      [[29, 0, 1997, 150164], ...]
}
```

Dois arrays de lookup e uma lista de células `[índice_município,
índice_produto, ano, valor]`, **descartando os zeros**. O nome de cada
município aparece uma vez, não uma vez por célula.

O ganho medido, para SH2: **595 KB contra 16,8 MB** da mesma informação como
objeto aninhado em grade cheia. Vinte e oito vezes menor.

Foi esta técnica que tornou viável acrescentar país. A 2,7% de densidade a
grade cheia seria inviável; esparsa, são 1,8 MB carregados sob demanda.

**Regra:** densidade abaixo de uns 30%, use esparso.

#### Três dimensões, e por que o nível importa mais que o formato

`municipality_sh2_pais.json` cruza **três** dimensões (município × SH2 × país ×
ano) para o filtro de país do Ranking. A célula tem seis posições em vez de
cinco:

```json
{
  "municipios": [...], "produtos": [...], "paises": [...], "secoes": [...],
  "sec_de_produto": [12, 3, ...],
  "cells": [[29, 0, 41, 1997, 150164, 2300000], ...]
}
```

Duas decisões valem mais que o formato:

**O nível da dimensão fina decide o tamanho**, não a esparsidade. As três
versões possíveis do mesmo cruzamento:

| grade | células | comprimido |
|---|---|---|
| município × SEC × país × ano | 133 mil | 1,3 MB |
| município × SH2 × país × ano | 173 mil | 1,6 MB |
| município × SH4 × país × ano | 302 mil | 2,9 MB |

SH4 ficou de fora por isso, e o app desabilita a opção SH4 enquanto houver país
escolhido, em vez de trocar de nível calado.

**Um arquivo serve dois níveis.** SEC não ganhou arquivo próprio: cada SH2 cai
em exatamente uma seção, então o mapeamento viaja junto em `sec_de_produto` e o
navegador soma SH2 para formar SEC. Uma fonte da verdade, 1,3 MB a menos. O
export confere a relação muitos-para-um e **para** se ela deixar de valer — se
um SH2 caísse em duas seções a soma contaria em dobro, e caladamente.

A armadilha das seis posições: toda função que lê célula tem que saber quantas
ela tem. No app isso virou `posMedidaCruz()` ao lado de `posMedida()`, e nada
fora do carregador toca nas células cruas — ver a seção 6.

### 5c. Metadados

`dictionary.json` carrega o que descreve o conjunto, não os dados: hoje o
primeiro e o último ano. O app lê isso para montar o slider e os textos.

É onde entram naturalmente as flags de dado parcial (se existe ano incompleto e
até que mês). A alternativa de carregar esse metadado como colunas repetidas na
própria base funciona e tem a vantagem de nunca sair de sincronia com os dados;
o custo é repetir um escalar em centenas de milhares de linhas. Qualquer um dos
dois serve, desde que seja um só.

**Regra:** metadado em um lugar só, e nunca duplicado em cada arquivo.

### 5d. Geometria

GeoJSON, sempre em arquivo próprio. Geometria é grande (6,4 MB dos 10,4 MB do
app, sendo 4,4 MB só de fronteira estadual), praticamente não muda entre
atualizações, e é a única coisa que exige `sf` para gerar. Misturar geometria
com dado de atributo é o pior dos dois mundos: regenera o que não mudou e
obriga quem só quer atualizar números a ter a pilha geoespacial instalada.

---

## 6. Várias medidas na mesma base

A base do COMEX já traz duas medidas lado a lado, `valor_fob` (US$ nominais) e
`kg_liquido`. Valor deflacionado ficou de fora por decisão de out/2026, com a
quantidade servindo de base para calcular valor real depois — ou seja, uma
terceira medida é esperada.

Isso muda o desenho da base, e vale decidir agora em vez de depois.

**O que não fazer:** uma tabela por medida. Elas têm exatamente as mesmas
dimensões e o mesmo grão. Separar significa triplicar o número de arquivos,
triplicar o custo de qualquer correção de dimensão, e criar a possibilidade de
as três saírem de sincronia.

**O que fazer:** medidas como colunas lado a lado na mesma linha.

```
ano | cod_municipio | uf | cod_sh4 | cod_sh2 | cod_sec | cod_pais | valor_fob | kg_liquido | valor_real
```

Acrescentar uma quarta medida depois vira uma coluna a mais, não um arquivo a
mais, e nada do que já existe muda.

Duas consequências práticas:

- **Medida derivada não precisa ser armazenada.** Valor unitário (US$/kg) é
  `valor_fob / kg_liquido`, e sai de graça no export ou no próprio navegador.
  Só armazene o que não dá para recalcular. Deflator é o caso oposto: depende
  de um índice externo, então precisa vir pronto da base.
- **Deflator pede metadado.** Valor real só significa alguma coisa se estiver
  claro qual índice foi usado e qual é o ano-base. Isso é metadado de conjunto,
  então vai em `dictionary.json` (ver 5c) e aparece na legenda do gráfico. Um
  eixo que diz só "US$" quando os valores são de 2025 constantes está errado.

Do lado do app, acrescentar medida é barato porque o código já separa "qual
coluna estou lendo" de "como eu desenho". Foi assim que a escala logarítmica e
a indexação entraram no Explorar sem tocar no resto.

### Medida normalizada é uma terceira categoria

Valor e quilo vêm da mesma linha da mesma base: onde existe um, existe o
outro. Medida *normalizada* por um denominador externo (per capita, % do PIB,
% das exportações mundiais) não é só mais uma coluna, e tratá-la como se fosse
é o erro a evitar. Ela tem três propriedades que as outras não têm:

- **Cobertura própria.** O denominador vem de outra base, com outro calendário,
  e pode acabar antes ou ter buraco no meio. Uma medida que existe em 1997-2026
  dividida por outra que existe em 2002-2023 dá um indicador 2002-2023. O app
  abre no último ano completo, então um indicador que termina antes nasce vazio
  na primeira tela.
- **Unidade própria, e às vezes moeda própria.** Se numerador e denominador
  estão em moedas diferentes, falta câmbio antes de qualquer discussão sobre
  deflator.
- **Domínio de validade.** Algumas só fazem sentido com uma dimensão fixa. % do
  PIB e per capita dividem por um denominador da própria entidade, então valem
  em qualquer tela que mostre nível por entidade — mas não nas que empilham
  (somar razões não quer dizer nada) nem nas que não mostram valor nenhum
  (ver a tabela adiante). % das exportações mundiais divide pelo mundo *por produto*,
  então só é definido onde o produto está fixo: num ranking de municípios com
  "todos os produtos" não existe denominador. Isso torna o controle assimétrico
  com os outros, o que é aceitável desde que seja decisão consciente.

Na prática: antes de prometer uma medida normalizada, confira o intervalo do
denominador, a unidade, e em quais telas ela é definida. As três armadilhas
estão documentadas com números reais em `GUIA_base_long.md` §4.

#### Como as medidas relativas acabaram sendo construídas no app de COMEX

São duas, "por habitante" e "% do PIB", e quatro decisões que custaram
descoberta.

**Ela não passa pela projeção na origem.** Valor e quilo são projetados nos
dados crus, e todo índice derivado já sai projetado. Dividir ali faria
`buildStateCompositionRows`, `sh4ScopeRows` e `linhasDoCruzamento` somarem
razões de municípios com populações diferentes. Soma de per capita não é per
capita da soma. Então `campoMedida()` devolve o **numerador** em per capita, e
a divisão acontece na exibição, depois da agregação. Efeito colateral bom:
alternar entre valor e per capita não reconstrói índice nenhum — e isso agora
é verdade no código, não só no desenho: `rebuildPorMedida` compara a projeção
corrente com a construída e volta sem fazer nada quando as duas são "valor",
que é o caso de valor, por habitante e % do PIB entre si. Antes ele refazia
tudo, de 17 a 49 ms, para chegar ao mesmo lugar.

**O denominador do escopo não é a soma de quem aparece na lista.** Com um
estado filtrado, o total divide pela população daquele estado inteiro, não pela
soma dos municípios que exportaram. Município que não exportou continua tendo
habitante. Em MT, 2015, são 141 municípios da Amazônia Legal contra os 79 que
exportaram naquele ano: 3.366 por habitante contra 3.952, e nada na tela
denunciaria.

E "o estado inteiro" não é o estado inteiro **da base do app**. Esta foi a
versão caríssima do mesmo erro, achada numa revisão depois de a medida já
estar pronta: a base de COMEX só traz os 450 municípios que exportaram em
algum ano, e somar a população deles dava um denominador menor que o real.
No MT são 115 dos 141, e o indicador saía 4% para cima; no MA, 49 dos 181, e
saía 76% para cima; na região, 22,1 de 26,5 milhões de habitantes em 2015.
Por isso o `denominadores.json` carrega os agregados **já somados no R** sobre
a Amazônia Legal inteira (`amazonia_legal == 1`), região e por UF, em vez de
o navegador somá-los a partir das células. As células continuam cobrindo só
os 450, que são os únicos que o app ranqueia, e é justamente por isso que
somar ali reproduziria o erro.

A lição que fica: um denominador errado não quebra nada na tela. A ordem das
barras continua plausível, só a escala muda, e o rótulo ao lado segue
afirmando com confiança. O teste que acompanhou a medida na época não pegou
porque calculava o valor esperado com a mesma restrição que o código tinha —
teste circular passa sempre. Conferência de denominador tem que sair da base
de origem, não do caminho que o app usa.

**Ano sem denominador é pulado, não zerado.** Numa série temporal um zero
desenha uma queda a zero, que é indistinguível de um colapso real. A série
cobre só os anos com denominador, e o marcador do ano some quando ele não
existe.

Quando o denominador **acaba antes** do ano padrão do app, escolher a medida
move o ano para o último que tem dado, com aviso. O PIB do IBGE para em 2023 e
o app abre em 2025, então sem isso o indicador nasceria vazio. Mas ano escrito
na URL, ou arrastado no seletor, é escolha de quem está olhando e não se mexe:
ali a tela explica que não há denominador. Três situações, três comportamentos.

O mesmo vale para o **par de anos da Variação**, e por um motivo mais forte:
o par padrão é a série inteira de COMEX, 1997 a 2026, e 1997 não tem
população nem PIB, então a tela nascia com uma frase e nenhuma linha. O par
anda junto, para 2001 → 2026 e 2002 → 2023.

A frase do "sem denominador" é montada a partir do próprio denominador, e não
de anos escritos na mão. Ela já citou "2023" para qualquer ano, o que estava
errado justamente em 1997, onde o motivo é a série começar depois.

**Moeda vem antes de tudo, e a conversão fica visível.** O PIB do IBGE é em
R$ mil correntes e a exportação em US$ FOB. O `denominadores.json` carrega o
PIB cru e a taxa anual LADO A LADO, em vez do PIB já convertido: quem abre o
arquivo vê os dois ingredientes, a taxa pode aparecer na interface, e trocar de
série cambial não obriga a reexportar o PIB. A taxa sai de `data-raw/cambio.R`,
média anual da PTAX de venda de fechamento, dentro do repositório por decisão de
produto (issue #270).

Onde ela vale, depois de ler cada tela em vez de supor:

| tela | vale? | por quê |
|---|---|---|
| Ranking, Tendências, Explorar, Variação | sim | cada número tem o próprio denominador |
| Composição | **não** | ela empilha estados, e somar valores já divididos soma razões |
| Mapa | **não oferece o controle** | ele colore pela categoria do produto principal, não por um valor, e não lê `state.medida` nem para quilo; o grupo inteiro sai da tela |

**Desabilitar e esconder não são a mesma escolha.** Na Composição os quatro
botões ficam visíveis, dois deles desabilitados, com a razão no aviso e no
`title`: ali a medida existe como ideia e não se aplica àquele desenho, e um
botão que some sem explicação faz procurar o que se viu na tela anterior. No
Mapa o grupo inteiro sai, porque ali a medida não existe nem como ideia — nem
quilo ele lê. Por um tempo o Mapa desabilitou só as duas relativas, e sobraram
dois botões habilitados e inertes, que é pior que não ter grupo.

Esconder tem uma consequência que desabilitar não tem: a medida escolhida fica
**guardada** e volta intacta quando a pessoa sai do Mapa, em vez de cair para
valor. Cair seria perder a escolha dela sem explicação, já que não há controle
na tela para dar uma. Em troca, a faixa de anos volta ao valor absoluto
enquanto o Mapa está aberto: um número por habitante ali, sem botão que
explique de onde ele vem, não se distingue de erro.

O "% do PIB" passa de 100% em alguns municípios, e isso não é defeito:
exportação é valor bruto e PIB é valor adicionado. Some a isso que o MDIC
atribui a exportação à **sede do exportador**, não ao município de produção, e
a cauda fica povoada de trading em cidade pequena. Em 2023 a mediana é 8% e 29
municípios passam de 100%, com Tupirama (TO) em 571%. A ressalva aparece na
interface sempre que a medida está ativa, e os números estão em
`data-raw/README_comex_data.md`.

A Composição **não** mostra participação, ao contrário do que o nome sugere:
ela empilha valor absoluto. Na orientação Produto o divisor seria constante e o
gráfico seria uma mudança de escala legítima, o que cabe se alguém quiser
separar as duas orientações.

---

## 7. Decidindo o recorte dos scripts

Separe por **dependência** e por **cadência**, nunca por visualização.

- *Dependência*: o script do mapa precisa de `sf`, que puxa GDAL, GEOS e PROJ.
  É de longe a dependência mais chata de instalar e a mais pesada em CI. Tudo
  que não precisa dela fica livre dela.
- *Cadência*: geometria muda quando o IBGE muda limite municipal, ou seja,
  quase nunca. Dado de COMEX muda a cada atualização. Rodar os dois juntos é
  regerar 6,4 MB idênticos a cada vez.

No COMEX, depois da migração para a base longa, isso deu **dois scripts**:

1. **Tudo que sai da base longa** — ranking, composição, tendências, variação,
   explorar. Mesma fonte, mesmas dependências (`dplyr`, `tidyr`, `jsonlite`),
   muda só o `group_by`. Eram dois scripts só porque as fontes eram `.rds`
   diferentes; com a base unificada deixaram de ter razão de ser e viraram um.
2. **Mapa** — precisa de `sf`, lê shapefiles de `global/`, roda raramente.

Não faça um script por visualização. Cada um releria a mesma base e refaria
agregação parecida, que é a mesma multiplicação dos `.rds`, movida um andar
abaixo. Um passo só sobre a base, gerando todos os arquivos derivados dela,
é mais rápido e mantém a lógica de agregação num lugar só.

---

## 8. Checklist para uma visualização nova

Na ordem:

1. **Que grão ela precisa?** Dimensões e medida, no nível mais fino que a tela
   realmente usa.
2. **Já existe JSON nesse grão?** Se sim, acabou: a tela lê o que já está lá.
   Foi assim que ranking, tendências, explorar e variação acabaram
   compartilhando `municipality_totals.json`.
3. **O navegador consegue derivar isso do que já baixou?** Se sim, não gere
   arquivo nenhum (princípio 2b).
4. **Precisa no load inicial ou sob demanda?** Na dúvida, sob demanda.
5. **Qual formato?** Calcule a densidade. Acima de ~30%, série simples; abaixo,
   esparso.
6. **Cabe num script que já existe?** Se as dependências e a cadência forem as
   mesmas, sim. Script novo só quando um dos dois mudar.

---

## 9. Apêndice: o app de COMEX hoje

| visualização | lê | grão | quando |
|---|---|---|---|
| Ranking | `municipality_totals.json` | município × ano | inicial |
| Ranking (filtrado por categoria) | `municipality_composition_{sec,sh2}.json` | município × produto × ano | SEC inicial, SH2 sob demanda |
| Ranking (filtrado por SH4) | `product_ranking.json` | produto × município × ano | sob demanda |
| Ranking (filtrado por país) | `municipality_sh2_pais.json` | município × SH2 × país × ano | sob demanda |
| medidas relativas: "por habitante" e "% do PIB" (todas as telas menos Composição e Mapa) | `denominadores.json` | município × ano para os 450 do app, os agregados já somados sobre a Amazônia Legal inteira (região e por UF), e a taxa de câmbio por ano | sob demanda |
| Composição | `composition_*.json`, `municipality_composition_*.json` | produto × ano | SEC inicial, SH2 sob demanda |
| Tendências | `municipality_totals.json` | município × ano | inicial |
| Variação | `municipality_totals.json` | município × ano | inicial |
| Explorar | `municipality_totals.json` | município × ano | inicial |
| Ranking/Tendências/Variação/Explorar (orientação Países) | `municipality_composition_pais.json`, `composition_pais.json` | município × país × ano | sob demanda |
| Mapa | `map/*.geojson`, `map/map_data.json` | município (geometria) | sob demanda |
| todas | `dictionary.json` | metadado | inicial |

Quatro das nove linhas lêem o mesmo arquivo. Isso não é coincidência: é o
princípio 2b funcionando. Se cada uma tivesse recebido o seu recorte pronto,
seriam quatro arquivos com a mesma informação, e o número cresceria a cada
filtro novo.

A sparkline do topo e o total da região saem de `region_totals.json`, que é o
único arquivo pequeno o bastante para não valer discussão. Ela segue a medida
escolhida, inclusive as relativas, dividindo pelo denominador da região: ela
desenhava sempre o valor em dólar, e o tooltip formatava esse número com a
unidade da medida — em quilo, o total em dólares aparecia como toneladas.

Repare na penúltima linha: quatro telas compartilham **um** par de arquivos para
a orientação Países, porque as quatro querem o mesmo grão. Se cada uma tivesse
ganho o seu recorte, seriam oito arquivos em vez de dois — e a dimensão seguinte
custaria oito de novo.
