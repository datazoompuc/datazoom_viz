#!/usr/bin/env python3
"""Fumaça dos apps estáticos: abre cada combinação de controles num navegador
de verdade e confere que o gráfico ou o mapa saiu.

POR QUE ISTO EXISTE
-------------------
Validar JSON e sintaxe de JS não prova que o app funciona. Um bug real passou
pelas duas: em quantidade, a Composição do COMEX desenhava eixo e legenda e
nenhuma área, porque as somas viravam NaN. Três lições viraram as asserções
daqui, e valem para qualquer app novo que entre na lista.

1. A matriz precisa das DIMENSÕES INTERNAS, não só da vista. O bug morava na
   orientação Estado e nos escopos de município e de UF; a orientação padrão
   era justamente um caminho que funcionava, então testar o padrão dava verde.

2. "Desenhou alguma coisa" não basta. A página tinha eixo, legenda e rótulos;
   faltavam só as áreas. Por isso cada app devolve uma ASSINATURA do que
   pintou (o topo do eixo, as cores do coroplético) e o teste exige que ela
   seja plausível.

3. Controle que não faz nada tem que falhar. Duas combinações diferentes que
   produzem assinatura idêntica são ou um parâmetro ignorado ou um filtro que
   não chegou aos dados. Isto pegou um caso de teste meu que era duplicata
   disfarçada: `compagg=pais` na Composição cai calado em `sec`, porque aquele
   select só tem sec e sh2.

APPS AUSENTES SÃO PULADOS, de propósito: os dois apps vivem em branches
diferentes, e cada uma monta um site com só o seu. Se NENHUM for encontrado o
script falha, senão o passo ficaria verde sem testar nada.

COMO RODAR LOCALMENTE
---------------------
    pip install playwright && python -m playwright install chromium
    python3 web/_export/smoke_web.py web/

O argumento é a raiz a servir (`web/` local, `_site/` no CI). O script sobe o
servidor sozinho: `file://` não serve, o navegador bloqueia a leitura dos JSON.

O QUE UM CASO PODE EXIGIR
-------------------------
Além de `nome` e `query`, que todo caso tem:

    clique              um seletor para clicar depois de carregar
    passos              sequência de ("clique", sel) / ("escolhe", sel, valor)
                        / ("mouse", sel, fx, fy), que leva o mouse ao ponto
                        (fx, fy) da caixa do elemento, em fração da largura e
                        da altura: é o que abre o tooltip do Mapa
    grupo               casos do mesmo grupo não podem ter assinatura igual
    normaliza_extra     parâmetros que o app legitimamente reescreve
    nao_no_titulo       texto que NÃO pode aparecer no título
    aviso_comeca        começo do aviso embaixo dos botões de medida, ou ""
                        para exigir que não haja aviso
    linhas_minimo       quantas linhas o Ranking ou a Variação tem que ter
                        desenhado (o piso de marcas não pega tela vazia ali:
                        legenda e cabeçalhos já somam nove elementos)
    linhas_contem       pedaços de texto que têm que aparecer nas linhas,
                        inclusive na frase de tela vazia
    total_contem        pedaço de texto que tem que aparecer no rótulo de
                        total. Separado de `linhas_contem` porque linha certa
                        com total errado é um estado que já aconteceu
    spark_subcaminhos   quantos trechos o traço da faixa de anos tem; mais de
                        um significa buraco, que é o certo onde falta
                        denominador
    spark_difere_de     nome de um caso anterior cujo traço TEM que ser
                        diferente deste; é o que pega medida que não chega
                        no desenho
    spark_igual_a       o oposto: nome de um caso anterior cujo traço tem
                        que ser IGUAL. Para onde a faixa NÃO deve seguir o
                        recorte, como o Mapa
    spark_nao_reta      True exige que o traço tenha altura variada. Faixa
                        desenhada numa reta é o estado degenerado de
                        maxV == minV: ela existe e não diz nada, e por
                        diferir do traço da região passa por `spark_difere_de`
    spark_reta          True exige o oposto: traço desenhado, com pelo menos
                        dois pontos, todos na mesma altura. Para a seleção que
                        não exportou nada, onde a faixa certa é o zero
    eixo_zero           True quando a série certa é toda zero (conferido por
                        fora): o eixo no piso é a resposta, e a guarda de eixo
                        degenerado não vale para o caso
    nao_vazio           True exige que a tela NÃO declare estado vazio. Sem
                        isto, uma frase de vazio indevida dispensa as provas
                        que a pegariam (piso de marcas, assinatura, eixo), e
                        o Explorar quebrado em qualquer seleção passava 163/163
    cartoes_contem      pedaços de texto que têm que aparecer nos cartões de
                        Tendências, no formato "Nome = valor"
    eixo_cabe           True exige que nenhum rótulo do eixo Y saia do
                        viewBox; o SVG corta o que passa da borda
    links_resolvem      True exige que todo link de mesma origem da página
                        responda 200
    texto_contem        {seletor: [pedaços]}: o texto de TODOS os elementos do
                        seletor (textContent, juntos por " | ") tem que conter
                        cada pedaço. Para o que a sonda não lê: legenda da
                        Variação, opções de um seletor, rótulos do eixo,
                        legenda e tooltip do Mapa
    texto_sem           {seletor: [regex]}: o mesmo texto NÃO pode casar
                        nenhuma das expressões

Cada uma dessas chaves entrou junto com um achado de revisão, e o jeito de
saber que ela vale algo é o mesmo: volte o código ao defeito e confirme que o
caso falha. Caso que não falha com o bug de volta não está testando nada.
"""

import os
import sys
import re
import urllib.request
import urllib.parse
import json
import threading
import functools
import http.server
from pathlib import Path

from playwright.sync_api import sync_playwright, TimeoutError as PlaywrightTimeout


# ---------------------------------------------------------------- utilitários

# Multiplicadores dos sufixos que o fmtAbbrev dos apps produz, para converter
# um rótulo de eixo de volta em número. "t" de tonelada vale 1000 porque o eixo
# de quantidade sobe de quilo para tonelada.
SUFIXOS = {
    "bi": 1e9, "mi": 1e6, "mil": 1e3,
    "mi t": 1e9, "mil t": 1e6, "t": 1e3, "kg": 1,
}

# Piso de magnitude para um eixo. Qualquer total real destes dados passa de
# longe disto; um domínio degenerado (0..1, vindo de NaN) não chega perto. O
# vão enorme entre os dois é o que torna a asserção estável a mudanças de dado.
# Valor esperado exato quebraria a cada atualização, e teste que quebra à toa é
# teste que o time aprende a ignorar.
PISO_EIXO = 1e4


def parse_valor(rotulo):
    """'US$ 8,0 bi' -> 8.0e9. Devolve None se não reconhecer."""
    txt = rotulo.replace("US$", "").replace("R$", "").strip()
    m = re.match(r"^([\d.,]+)\s*(mi t|mil t|bi|mi|mil|t|kg)?$", txt)
    if not m:
        return None
    try:
        return float(m.group(1).replace(".", "").replace(",", ".")) * SUFIXOS.get(m.group(2) or "", 1)
    except ValueError:
        return None


def params_ignorados(pedido, efetiva, normaliza):
    """Parâmetros que foram pedidos e o app não adotou.

    O app reescreve a URL com o estado que de fato assumiu (updateUrl()), então
    comparar pedido com efetivo revela parâmetro ignorado. Um parâmetro ignorado
    transforma o caso num duplicado silencioso de outro: o teste fica verde
    cobrindo menos do que o nome diz."""
    quis = dict(p.split("=", 1) for p in pedido.split("&") if "=" in p)
    tem = dict(p.split("=", 1) for p in efetiva.lstrip("?").split("&") if "=" in p)
    return [f"{k}: pedi {v!r}, ficou {tem.get(k)!r}"
            for k, v in quis.items()
            if v and k not in normaliza and tem.get(k) != v]


# ------------------------------------------------------------- COMEX (gráfico)

SONDA_COMEX = """() => {
  const w = document.querySelector('.chart-wrap');
  if (!w) return { erro: 'sem .chart-wrap' };
  // Conta as duas famílias: Composição, Explorar, Tendências e Mapa desenham
  // em SVG, enquanto Ranking e Variação montam linhas de HTML. Uma sonda só de
  // SVG dava falha falsa nessas duas.
  //
  // `getClientRects().length` descarta o que está em display:none. Sem esse
  // filtro a contagem incluía a moldura dos painéis ESCONDIDOS das outras
  // vistas — a Variação sozinha tem 8 elementos com classe `change-*` no
  // HTML estático — e um Ranking totalmente vazio passava no piso de 3
  // marcas sem ter desenhado nada. Era a própria falha que a lição 2 do
  // cabeçalho deste arquivo manda evitar.
  const visivel = (e) => e.getClientRects().length > 0;
  const svg = [...w.querySelectorAll('svg path, svg rect, svg circle')]
    .filter(e => (e.getAttribute('d') || '').length > 40 || e.tagName !== 'path')
    .filter(visivel).length;
  const html = [...w.querySelectorAll('[class*=rank-], [class*=change-], [class*=bar]')]
    .filter(visivel).length;
  const eixo = [...w.querySelectorAll('svg text')]
    .map(e => ({ t: e.textContent.trim(), y: parseFloat(e.getAttribute('y') || '1e9') }))
    .filter(o => /US\\$|kg|\\bt\\b/.test(o.t))
    .sort((a, b) => a.y - b.y);
  // O Ranking monta linhas de HTML e não tem eixo em SVG, então `topo` fica
  // null e a comparação de assinatura seria pulada justo na vista onde o
  // filtro de país entra. A assinatura dela é o primeiro colocado (nome e
  // valor) mais o total ao lado do título: dois rótulos que mudam quando o
  // filtro chega aos dados e não mudam quando ele só entra na URL.
  //
  // O seletor é preso a #ranking-rows de propósito. A Variação também monta
  // .rank-row, e dar assinatura a ela aqui seria mexer numa vista que este
  // commit não toca.
  const primeira = document.querySelector('#ranking-rows .rank-row');
  const totalEl = document.getElementById('region-total-label');
  // Ranking legitimamente vazio: a combinação de filtros não existe naquele
  // ano (ver mostrarRankingVazio no app.js). Não é "nada desenhado" — é o
  // app dizendo, com todas as letras, que não há o que mostrar.
  // ERA so do Ranking, e por isso o harness reconhecia UMA tela dizendo "nao
  // ha o que mostrar" e tratava as outras tres como defeito. Foi essa
  // assimetria que impediu, desde a terceira revisao, escrever o caso da
  // seleção sem dado do Explorar: a tela dizia a verdade e a `verifica_comex`
  // reprovava por eixo degenerado.
  //
  // So o que esta VISIVEL. A frase de vazio fica no DOM quando se sai da tela
  // (o painel so e escondido), e sem o filtro um percurso Explorar vazio ->
  // Ranking marcava `vazio` com 15 linhas na tela, e as guardas que `vazio`
  // desliga ficavam desligadas para a tela errada.
  const vazio = [...document.querySelectorAll(
    '#ranking-rows .rank-vazio, #change-rows .rank-vazio, '
    + '#trends-grid .rank-vazio, #explore-vazio')].some(visivel);
  return {
    marcas: svg + html,
    topo: eixo.length ? eixo[0].t : null,
    vazio: vazio,
    ranking: primeira
      ? primeira.textContent.trim() + ' | ' + (totalEl ? totalEl.textContent.trim() : '')
      : (vazio ? 'ranking vazio' : null),
    carregando: /Carregando|Loading/.test(w.textContent),
    titulo: (document.getElementById('plot-title') || {}).textContent || '',
    // A linha de aviso embaixo dos botões de medida. Ela é uma só e os
    // avisos disputam o lugar: um deles sempre ligado some com os outros,
    // que foi o que aconteceu com a ressalva do quilo na Composição.
    aviso: (() => {
      const h = document.getElementById('medida-hint');
      return h && h.getClientRects().length ? h.textContent.trim() : '';
    })(),
    // O traço da faixa de anos. Ela desenhava sempre o valor absoluto, em
    // qualquer medida, e o tooltip formatava esse número com a unidade da
    // medida escolhida. Guardar o `d` permite exigir que a medida CHEGUE no
    // desenho, e contar os subcaminhos permite exigir o buraco onde não há
    // denominador.
    spark: document.getElementById('spark-line').getAttribute('d') || '',
    // O grupo de medidas está na tela? O Mapa não usa medida nenhuma e
    // esconde o grupo inteiro; as outras telas mostram, mesmo desabilitando
    // parte dos botões.
    medidaVisivel: (() => {
      const g = document.getElementById('medida-group');
      return !!g && g.getClientRects().length > 0;
    })(),
    // O texto de TODAS as linhas do Ranking e da Variação, não só da
    // primeira. Número pequeno não aparece no topo de um ranking ordenado
    // por tamanho, e era justamente nele que o formato errava: por habitante
    // abaixo de US$ 1 virava "US$ 0", indistinguível de não ter exportado.
    linhas: [...document.querySelectorAll('#ranking-rows .rank-row, #change-rows .change-row, .rank-vazio')]
      .filter(visivel)
      .map(e => e.textContent.replace(/\\s+/g, ' ').trim()).join(' | '),
    // A CONTAGEM de linhas, separada do piso de marcas. O piso não serve
    // aqui: uma Variação sem nenhuma linha ainda tem a legenda e os
    // cabeçalhos das colunas, uns nove elementos `change-*`, e passava
    // folgado. Foi assim que a Variação nascendo vazia nas medidas relativas
    // escapou da fumaça — os dois casos que existiam passavam os anos na mão
    // e contornavam o defeito sem saber.
    nLinhas: document.querySelectorAll(
      '#ranking-rows .rank-row, #change-rows .change-row').length,
    // O rótulo de total, sozinho. Ele estava só dentro de `ranking`, colado
    // na primeira linha, e por isso nenhum caso conseguia falar só dele. O
    // denominador contaminado da #291 errava EXATAMENTE aqui: as linhas
    // saíam certas, cada uma com o seu denominador, e só o total dividia a
    // região inteira pelo mundo de uma seção.
    totalRotulo: (document.getElementById('region-total-label') || {}).textContent || '',
    // Nome e valor de cada cartão de Tendências. O valor do cabeçalho tinha o
    // seu próprio buraco: o ano sem denominador só DESTA entidade chega como
    // null e o `|| 0` escrevia 0,0%. Nada em `marcas`, `ranking` ou `linhas`
    // olha para dentro de um cartão, e foi por isso que passou.
    // Rótulo do eixo Y que sai pela esquerda do viewBox. Ele é ancorado à
    // direita em PAD_L - 8, então `bbox.x < 0` quer dizer que não coube e o
    // SVG vai cortar. Em português o estouro era de 7 unidades, uma lasca da
    // primeira letra; em inglês e em quilo, "174.5 thousand t" perdia o
    // número inteiro e virava "housand t".
    eixoVaza: [...document.querySelectorAll('text.comp-axis-label')]
      .filter(t => t.getAttribute('text-anchor') === 'end' && t.getBBox().x < 0)
      .map(t => t.textContent.trim()).join(' | '),
    // Links de mesma origem, para o teste conferir que resolvem. O link do
    // guia público não era testado por nada: um arquivo renomeado dava 404
    // sem quebrar nenhum caso.
    links: [...document.querySelectorAll('a[href]')]
      .map(a => a.getAttribute('href'))
      .filter(h => h && !/^(https?:|mailto:|#)/.test(h)).join(' | '),
    cartoes: [...document.querySelectorAll('#trends-grid .trend-card')].map(c => {
      const n = c.querySelector('.trend-card-name');
      const v = c.querySelector('[data-role="value"]');
      return (n ? n.textContent.trim() : '?') + ' = ' + (v ? v.textContent.trim() : '?');
    }).join(' | '),
    efetiva: location.search,
  };
}"""


TEXTO_DE = """(sel) => [...document.querySelectorAll(sel)]
  .map(e => (e.textContent || '').replace(/\\s+/g, ' ').trim()).filter(Boolean).join(' | ')"""

# A raiz do site que esta corrida serve. Os casos de ano parcial leem o ano e
# os meses do dictionary.json em vez de fixar "2026" e "9 meses": a base e
# atualizada todo mes, e em janeiro o ano parcial vira outro.
RAIZ = Path("web")


def ano_parcial_comex():
    d = json.loads((RAIZ / "comex_exp_municipio" / "data" / "dictionary.json").read_text(encoding="utf-8"))
    return d["year_final"], d["year_final_completo"], d.get("anos_parciais", {}).get(str(d["year_final"]))


def casos_comex():
    c = []
    for orient in ["municipio", "produto", "pais"]:
        c.append((f"Ranking/{orient}", f"view=ranking&rankorientation={orient}"))

    # Composição é onde o bug estava, então é a parte densa da matriz: as duas
    # orientações, os dois níveis, e os três escopos (região, UF, município).
    #
    # Só sec e sh2: o select de agregação da Composição não tem País, ao
    # contrário dos das outras vistas. Um caso com `compagg=pais` não falharia,
    # cairia calado em sec e testaria sec duas vezes.
    for agg in ["sec", "sh2"]:
        c.append((f"Composicao/produto/{agg}",
                  f"view=composition&comporientation=produto&compagg={agg}"))
    c.append(("Composicao/produto/uf",
              "view=composition&comporientation=produto&compagg=sec&state=PA"))
    c.append(("Composicao/produto/municipio",
              "view=composition&comporientation=produto&compagg=sec&compscope=Parauapebas+-+PA"))
    for agg in ["sec", "sh2"]:
        c.append((f"Composicao/estado/{agg}",
                  f"view=composition&comporientation=estado&compagg={agg}"))
    c.append(("Composicao/estado/uf",
              "view=composition&comporientation=estado&compagg=sec&state=PA"))

    for orient in ["municipio", "produto", "pais"]:
        c.append((f"Tendencias/{orient}", f"view=trends&trendsorientation={orient}"))
        c.append((f"Explorar/{orient}", f"view=explore&exploreorientation={orient}"))
        c.append((f"Variacao/{orient}",
                  f"view=change&changeorientation={orient}&yeara=2000&yearb=2020"))
    c.append(("Mapa", "view=map"))

    # Filtro de país do Ranking (issue #270), o cruzamento município x SH2 x
    # país. Grupo único de propósito: aqui a assinatura tem que diferir ENTRE
    # os casos, não só entre as duas medidas, e é o único jeito de provar que
    # `rankpais` chegou aos dados. params_ignorados pega o parâmetro que o app
    # descartou; não pega o parâmetro inerte, que entra na URL e não filtra
    # nada.
    #
    # Sem `rankcategory` explícito: o app preenche com a primeira categoria do
    # nível, e um valor acentuado na query não voltaria igual na comparação de
    # params_ignorados.
    cruz = [
        ("municipio/sem pais", "rankorientation=municipio"),
        ("municipio/China", "rankorientation=municipio&rankpais=China"),
        ("municipio/EUA", "rankorientation=municipio&rankpais=Estados+Unidos"),
        # Peru, não China: em 2015 a primeira categoria SH2 em ordem alfabética
        # (açúcares, que é a que o app escolhe sozinho) tem dado para o Peru e
        # nenhum para a China. Um caso que renderiza vazio não prova que a
        # consulta funcionou — prova só que não quebrou.
        ("municipio/Peru/sh2", "rankorientation=municipio&rankagglevel=sh2&rankpais=Peru"),
        # E um caso que é vazio DE PROPÓSITO, para o estado de vazio ter cobertura:
        # açúcares para a China, em 2015, não existe.
        ("municipio/China/sh2 (vazio)", "rankorientation=municipio&rankagglevel=sh2&rankpais=China"),
        ("municipio/China/PA", "rankorientation=municipio&rankpais=China&state=PA"),
        ("produto/sem pais", "rankorientation=produto"),
        ("produto/China", "rankorientation=produto&rankpais=China"),
        ("produto/China/PA", "rankorientation=produto&rankpais=China&state=PA"),
        ("produto/China/Parauapebas",
         "rankorientation=produto&rankpais=China&rankscope=Parauapebas+-+PA"),
        # Terceiro cruzamento da issue: ranking de PAÍSES filtrado por produto
        # e município. "Produtos minerais" não tem acento, então volta igual
        # na comparação de params_ignorados.
        ("paises/sem filtro", "rankorientation=pais"),
        ("paises/por SEC", "rankorientation=pais&rankpaisnivel=sec&rankpaiscategoria=Produtos+minerais"),
        ("paises/por SEC/Parauapebas",
         "rankorientation=pais&rankpaisnivel=sec&rankpaiscategoria=Produtos+minerais&rankscope=Parauapebas+-+PA"),
        ("paises/por SH2", "rankorientation=pais&rankpaisnivel=sh2"),
    ]
    # Modo embutido, que a página do site usa. Esconde marca, logo e seletor de
    # idioma, então o risco é esconder demais e sobrar um app sem gráfico.
    c.append(("Ranking embutido", "view=ranking&embed=1"))

    # Cada caso roda nas duas medidas, agrupado para a comparação de assinatura:
    # dólar e quilo não podem produzir o mesmo eixo. Se produzirem, a troca de
    # medida chegou no rótulo e não nos dados.
    casos = [{"nome": f"{nome} [{m}]", "grupo": nome,
              "query": f"lang=pt&year=2015&medida={m}&{q}"}
             for nome, q in c for m in ["valor", "kg"]]
    casos += [{"nome": f"Ranking x pais/{nome} [{m}]", "grupo": "Ranking x pais",
               "query": f"lang=pt&year=2015&medida={m}&view=ranking&{q}"}
              for nome, q in cruz for m in ["valor", "kg"]]

    # Regressão: SH4 e filtro de país não coexistem, e os dois controles se
    # desabilitam um ao outro. Só que desabilitar impede CRIAR a combinação,
    # não CHEGAR nela. Escolher SH4 em Municípios (campo de país desabilitado),
    # trocar para Produtos (onde o nível é outro e o campo libera), escolher um
    # país e voltar deixava as duas coisas ligadas: o app ranqueava o total
    # exportado para o país enquanto o título anunciava o produto SH4.
    #
    # Nenhuma URL descreve esse estado — a leitura da URL nunca o produz —
    # então este caso é todo no caminho, e foi por isso que ele precisou dos
    # `passos`.
    casos.append({
        "nome": "Ranking x pais/SH4 + pais por troca de orientacao",
        "query": "lang=pt&year=2015&medida=valor&view=ranking&rankagglevel=sh4&rankproduct=2201",
        "passos": [("clique", "#ranking-orientation-produto"),
                   ("escolhe", "#ranking-pais-select", "China"),
                   ("clique", "#ranking-orientation-municipio")],
        "nao_no_titulo": "China",
    })
    # Regressão: um `rankpais` que não existe. O valor sobrevive ao initState
    # de propósito (o dicionário de países ainda não chegou para validar), e a
    # tela só sai do "Carregando" se o render for reagendado depois que o
    # dicionário derruba o filtro. Já travou para sempre aqui, sem erro de JS e
    # sem botão de tentar de novo, então a sonda pega pelo campo `carregando`.
    #
    # Caixa errada basta: os nomes vêm do `pais_pt` e a comparação é literal.
    for nome, pais in [("inexistente", "Narnia"), ("caixa errada", "china")]:
        casos.append({
            "nome": f"Ranking x pais/pais {nome}",
            "query": f"lang=pt&year=2015&medida=valor&view=ranking&rankpais={pais}",
            # O app DESCARTA o país (é esse o comportamento certo), então a URL
            # final não traz o que a query pediu. Não é parâmetro ignorado por
            # descuido, é validação.
            "normaliza_extra": {"rankpais"},
        })

    # Medidas relativas (por habitante e % do PIB). Grupo próprio, com a
    # medida fixa na query em vez de multiplicada pelas duas: o que interessa
    # aqui é que cada tela produza algo diferente da outra e do absoluto, não
    # dólar contra quilo.
    #
    # O caso "ranking/absoluto" existe só para o "por habitante" ter com o que
    # diferir: se os dois saírem iguais, o denominador não chegou aos dados.
    relativas = [
        ("ranking/absoluto", "view=ranking&medida=valor"),
        ("ranking/por habitante", "view=ranking&medida=percapita"),
        ("ranking/por habitante/MT", "view=ranking&medida=percapita&state=MT"),
        ("ranking/por habitante/produtos", "view=ranking&medida=percapita&rankorientation=produto"),
        ("tendencias/por habitante", "view=trends&medida=percapita"),
        ("explorar/por habitante", "view=explore&medida=percapita"),
        ("variacao/por habitante", "view=change&medida=percapita&yeara=2015&yearb=2022"),
        ("ranking/% do PIB", "view=ranking&medida=pib"),
        ("ranking/% do PIB/PA", "view=ranking&medida=pib&state=PA"),
        ("ranking/% do PIB/produtos", "view=ranking&medida=pib&rankorientation=produto"),
        ("tendencias/% do PIB", "view=trends&medida=pib"),
        ("explorar/% do PIB", "view=explore&medida=pib"),
        ("variacao/% do PIB", "view=change&medida=pib&yeara=2015&yearb=2020"),
    ]
    for nome, q in relativas:
        casos.append({"nome": f"Relativas/{nome}", "grupo": "Medidas relativas",
                      "query": f"lang=pt&year=2015&{q}"})

    # 2023 não tem população: o IBGE não estimou no ano do Censo. A tela diz
    # isso em vez de desenhar zero, então cai no estado de vazio da sonda.
    casos.append({
        "nome": "Relativas/2023 sem populacao",
        "query": "lang=pt&year=2023&view=ranking&medida=percapita",
    })

    # O PIB do IBGE para em 2023 e o app abre depois disso, então escolher a
    # medida move o ano. `year` já está em `normaliza`, porque o app também o
    # recua para o último ano completo.
    # Sem `year` na query DE PROPOSITO: o pulo vale para o ano PADRÃO do app
    # (o último completo, hoje 2025), não para um ano que alguém escreveu no
    # link. O app reescreve a URL com o ano a que chegou, e `year` já está em
    # `normaliza`.
    casos.append({
        "nome": "Relativas/% do PIB pula o ano padrao",
        "query": "lang=pt&view=ranking&medida=pib",
    })

    # A Composição não define a medida: ela empilha os estados até o total da
    # região, e cada estado seria dividido por um número diferente. O app cai
    # para valor, e por isso `medida` não volta como foi pedida.
    #
    # As DUAS medidas relativas caem, então o aviso não pode nomear uma: ele
    # dizia "Por habitante não vale na Composição" mesmo para quem chegou em
    # % do PIB. Os dois casos abaixo esperam a mesma frase, e é esse o ponto.
    for medida_que_cai in ("percapita", "pib"):
        casos.append({
            "nome": f"Relativas/Composicao cai para valor ({medida_que_cai})",
            "query": f"lang=pt&year=2015&view=composition&medida={medida_que_cai}",
            "normaliza_extra": {"medida"},
            "aviso_comeca": "A medida voltou para Valor",
            # Aqui o grupo FICA na tela, com os dois botões desabilitados e a
            # explicação ao lado. É o contraste com o Mapa, que esconde o grupo.
            "medida_visivel": True,
        })

    # A linha de aviso é uma só, e por um tempo a Composição a ocupou
    # PERMANENTEMENTE com "por habitante não vale aqui", porque a condição era
    # a tela e não a queda. O efeito era perder a ressalva do quilo justo na
    # tela onde ela mais vale: a Composição é sempre categórica, e somar quilos
    # entre produtos diferentes compara peso, não importância econômica.
    casos.append({
        "nome": "Relativas/Composicao em quilo avisa do peso",
        "query": "lang=pt&year=2015&view=composition&medida=kg",
        "aviso_comeca": "Somar quilos",
    })
    casos.append({
        "nome": "Relativas/Composicao em valor nao avisa nada",
        "query": "lang=pt&year=2015&view=composition",
        "aviso_comeca": "",
    })
    # A faixa de anos (a sparkline embaixo do seletor) é o total da região.
    # Ela vinha sempre do valor em dólar, em qualquer medida: em quilo o
    # tooltip escrevia "27,2 mi t" num total em dólares, e em % do PIB
    # escrevia o mesmo total como porcentagem. O desenho também não mudava,
    # e por habitante ele muda de verdade — a população da região cresceu
    # 39% na série, então a subida é bem menos íngreme.
    casos.append({
        "nome": "Sparkline/valor",
        "query": "lang=pt&year=2015&view=ranking",
        "spark_subcaminhos": 1,
    })
    casos.append({
        "nome": "Sparkline/quilo",
        "query": "lang=pt&year=2015&view=ranking&medida=kg",
        "spark_subcaminhos": 1,
        "spark_difere_de": "Sparkline/valor",
    })
    # Dois subcaminhos: 2023 não tem população (ano do Censo), e o buraco
    # quebra o traço em vez de ligar 2022 a 2024 por uma reta que ninguém mediu.
    casos.append({
        "nome": "Sparkline/por habitante",
        "query": "lang=pt&year=2015&view=ranking&medida=percapita",
        "spark_subcaminhos": 2,
        "spark_difere_de": "Sparkline/valor",
    })
    # O PIB acaba em 2023, então aqui faltam anos nas PONTAS, não no meio:
    # um subcaminho só, mais curto.
    casos.append({
        "nome": "Sparkline/% do PIB",
        "query": "lang=pt&year=2015&view=ranking&medida=pib",
        "spark_subcaminhos": 1,
        "spark_difere_de": "Sparkline/por habitante",
    })

    # A Variação nascia morta nas medidas relativas: o par de anos padrão
    # começa em 1997, e 1997 não tem população nem PIB. Agora o par anda para
    # a faixa que tem denominador, e avisa. O fim do par é o último ano
    # COMPLETO (este caso esperava 2026, o ano parcial, até a avaliação de
    # dez/2026; ver "Variacao/abre no ultimo ano completo").
    #
    # `yeara`/`yearb` em normaliza_extra porque é justamente o que muda.
    casos.append({
        "nome": "Relativas/Variacao com par de anos padrao",
        "query": "lang=pt&view=change&medida=percapita",
        "normaliza_extra": {"yeara", "yearb"},
        "linhas_minimo": 400,
        "aviso_comeca": f"A comparação foi para 2001 → {ano_parcial_comex()[1]}",
    })
    casos.append({
        "nome": "Relativas/Variacao em % do PIB com par padrao",
        "query": "lang=pt&view=change&medida=pib",
        "normaliza_extra": {"yeara", "yearb"},
        "linhas_minimo": 100,
        "aviso_comeca": "A comparação foi para 2002 → 2023",
    })
    # Ipiranga do Norte - MT foi instalado em 2005: exportou US$ 4,1 mi em
    # 2004 e o IBGE não tem PIB municipal dele antes de 2005. 2004 tem PIB
    # para todos os outros, então o buraco é só dele, e o cartão escrevia
    # "0,0%" num ano em que a própria linha do cartão não tem ponto.
    casos.append({
        "nome": "Relativas/cartao sem PIB so daquela entidade",
        "query": "lang=pt&view=trends&state=MT&medida=pib&year=2004",
        "cartoes_contem": ["Ipiranga do Norte - MT = —"],
    })

    # Issue #286: o eixo Y da Composição e do Explorar cortava o rótulo. O
    # relato veio em inglês e em quilo, que é o pior caso ("174.5 thousand t",
    # 76,6 unidades para 52 de espaço), mas português com valor também
    # estourava em 7, uma lasca da primeira letra.
    #
    # As quatro combinações estão aqui porque só uma delas é visível a olho
    # nu, e foi por isso que o defeito viveu tanto.
    for lang_eixo, med_eixo in (("en", "kg"), ("en", "valor"),
                                ("pt", "kg"), ("pt", "valor")):
        for view_eixo in ("composition", "explore"):
            casos.append({
                "nome": f"Eixo/{view_eixo} cabe ({lang_eixo} {med_eixo})",
                "query": f"lang={lang_eixo}&view={view_eixo}&medida={med_eixo}"
                         f"&state=MT&year=1997",
                "eixo_cabe": True,
            })

    # O link do guia público não era conferido por nada: renomear o arquivo
    # daria 404 sem quebrar caso nenhum. Nos dois idiomas, porque o href muda
    # com o idioma (guia.html / guia.en.html).
    for lang_link in ("pt", "en"):
        casos.append({
            "nome": f"Guia/o link resolve ({lang_link})",
            "query": f"lang={lang_link}&view=ranking&year=2015",
            "links_resolvem": True,
        })

    # A faixa de anos segue o recorte desde a #286. Ela mostrava sempre o
    # total da região, e `spark_difere_de` é o jeito de exigir que ela mude:
    # cada um destes tem que ter um traço DIFERENTE do caso sem recorte.
    casos.append({
        "nome": "Faixa/regiao sem recorte",
        "query": "lang=pt&view=ranking&medida=valor&year=2023",
    })
    casos.append({
        "nome": "Faixa/segue o estado",
        "query": "lang=pt&view=ranking&medida=valor&year=2023&state=MT",
        "spark_difere_de": "Faixa/regiao sem recorte",
    })
    casos.append({
        "nome": "Faixa/segue a categoria",
        "query": "lang=pt&view=ranking&medida=valor&year=2023"
                 "&rankagglevel=sec&rankcategory=Produtos+do+reino+vegetal",
        "spark_difere_de": "Faixa/regiao sem recorte",
    })
    # O Mapa é a exceção: lá a faixa fica na região em valor absoluto, porque
    # não há controle de medida na tela. Mesmo com um estado filtrado.
    casos.append({
        "nome": "Faixa/o Mapa nao segue",
        "query": "lang=pt&view=map&medida=valor&year=2023&state=MT",
        "spark_igual_a": "Faixa/regiao sem recorte",
    })

    # No Explorar a faixa soma a SELEÇÃO, não o escopo: dois municípios dão
    # US$ 4,3 bi em 2022 e a região dá US$ 64,2 bi, então o traço tem que
    # diferir do caso sem recorte. E o denominador soma os MESMOS dois: por
    # habitante dá US$ 14.003 (conferido no .rds), e dividir pela população
    # da região daria duzentas vezes menos sem nada na tela denunciar.
    casos.append({
        "nome": "Faixa/soma a selecao do Explorar",
        "query": "lang=pt&view=explore&medida=valor&year=2022"
                 "&munis=Sorriso+-+MT%7CSinop+-+MT",
        "spark_difere_de": "Faixa/regiao sem recorte",
    })

    # A faixa zerava no nível SH4 do Ranking, em VALOR e em QUILO, que já
    # estão no ar: escopoDeProduto passou a devolver nivel "sh4" e
    # scopeCompositionRows não conhece esse nível, cai em SEC e compara um
    # código de quatro dígitos com nomes de seção. Com soja filtrada a faixa
    # dizia "US$ 0" e o total ao lado dizia US$ 21,1 bi.
    # `spark_difere_de` sozinho NAO testava este: com o defeito de volta a
    # faixa fica RETA no zero (maxV == minV faz sparkYFor devolver SPARK_H / 2
    # em todo ponto), e reta no zero tambem difere do traco da regiao, entao
    # o caso passava feliz com o bug dentro. E o terceiro caso desta PR em que
    # eu escolhi uma propriedade que o CONSERTO satisfaz sem conferir que o
    # DEFEITO a viola. `spark_nao_reta` e o que o defeito viola.
    casos.append({
        "nome": "Faixa/nivel SH4 nao zera",
        "query": "lang=pt&view=ranking&rankagglevel=sh4&rankproduct=1201"
                 "&medida=valor&year=2023",
        "spark_difere_de": "Faixa/regiao sem recorte",
        "spark_nao_reta": True,
    })
    # O ranking SH4 em quilo mostrava o VALOR com rótulo de tonelada, porque
    # sh4ScopeRows lia sempre a posição do valor na célula. A soja aparecia
    # com "21,1 mi t", que são os dólares; o peso real é 40,2 mi t. E a ordem
    # saía do valor: minério de ferro pesa quatro vezes mais e vinha abaixo.
    casos.append({
        "nome": "SH4/quilo mostra quilo, e na ordem do peso",
        "query": "lang=pt&view=ranking&rankorientation=produto"
                 "&rankprodutolevel=sh4&medida=kg&year=2023",
        "linhas_contem": ["2.Soja, mesmo triturada40,2 mi t"],
    })
    # Seleção sem dado na categoria filtrada vale zero, não a região: o
    # numerador caía para a região e o denominador continuava somando os
    # municípios escolhidos. Sorriso, que não exporta minerais, aparecia com
    # US$ 140,4 mil por habitante, a região dividida pela população dele.
    # "Seleção sem dado na categoria vale zero": Sorriso não exportou
    # "Produtos minerais" em NENHUM ano (conferido no .rds), então a faixa
    # certa é reta no zero. Com o defeito de volta (o `return null` quando a
    # soma fica vazia), ela cai para o recorte COM a categoria e desenha os
    # minerais da Amazônia Legal inteira, que têm forma: `spark_reta` pega.
    #
    # A primeira versão deste caso usava `spark_difere_de` contra "Faixa/regiao
    # sem recorte", escolhida pelo comentário antigo e não pelo defeito
    # rodando, e passou com o defeito dentro: o recorte para onde ele cai é o
    # da categoria, não o da região inteira, e os dois diferem.
    #
    # Este caso ficou pendente desde a terceira revisão por causa da guarda de
    # eixo degenerado do próprio harness, não por falta de defeito: o Explorar
    # não tinha estado vazio nenhum para declarar. Agora tem, e a sonda o
    # reconhece.
    casos.append({
        "nome": "Explorar/selecao sem dado na categoria vale zero",
        "query": "lang=pt&view=explore&medida=valor&year=2023"
                 "&munis=Sorriso+-+MT&exploreagglevel=sec"
                 "&explorecategory=Produtos+minerais",
        "linhas_contem": ["Nada exportado com estes filtros, em nenhum ano"],
        "spark_reta": True,
    })

    # O estado vazio não pode aparecer onde há dado. Os dois padrões: sem
    # eles, trocar a condição do Explorar por `if (true)` passava 163/163.
    casos.append({
        "nome": "Explorar/padrao desenha",
        "query": "lang=pt&view=explore&medida=valor&year=2023",
        "nao_vazio": True,
    })
    # A frase de vazio fica no DOM ao sair da tela. Este percurso é o da
    # revisão: sem o filtro de visibilidade na sonda, o Ranking com 15 linhas
    # contava como vazio.
    casos.append({
        "nome": "Explorar vazio e depois Ranking nao conta como vazio",
        "query": "lang=pt&view=explore&medida=valor&year=2023"
                 "&munis=Sorriso+-+MT&exploreagglevel=sec"
                 "&explorecategory=Produtos+minerais",
        "passos": [("clique", "#view-ranking")],
        "nao_vazio": True,
    })
    casos.append({
        "nome": "Tendencias/padrao desenha",
        "query": "lang=pt&view=trends&medida=valor&year=2023",
        "nao_vazio": True,
    })

    # Peri Mirim exportou US$ 555.690 (SH4 3507, 2009 a 2016) com 0 kg
    # declarado. Em quilo a resposta verdadeira é a reta no zero; a primeira
    # versão do estado vazio decidia por `v > 0` e dizia "Nada exportado".
    casos.append({
        "nome": "Explorar/quilo zero declarado nao e falta de exportacao",
        "query": "lang=pt&view=explore&medida=kg&year=2014&munis=Peri+Mirim+-+MA",
        "nao_vazio": True,
        "eixo_zero": True,
    })

    # "Transações especiais" não tem BACI em ano nenhum, e exportou US$ 178,9
    # mi em 2012. Na orientação Produtos não há categoria em
    # escopoDeProduto(), e o Explorar dizia "Nada exportado".
    casos.append({
        "nome": "Explorar/produto sem BACI nao vira nada exportado",
        "query": "lang=pt&view=explore&medida=mundial&year=2012"
                 "&exploreorientation=produto&exploreprodutolevel=sec"
                 "&exploreprodutos=Transa%C3%A7%C3%B5es+especiais",
        "linhas_contem": ["Sem comércio mundial do BACI para essa categoria."],
    })

    # Explorar e Tendências desenham a série inteira e decidiam o motivo pelo
    # ano do slider: com ele em 2025 diziam "Sem comércio mundial do BACI
    # para 2025", quando a causa é a categoria. Frase inteira, que separa os
    # dois motivos.
    casos.append({
        "nome": "Explorar/motivo nao depende do ano do slider",
        "query": "lang=pt&view=explore&medida=mundial&year=2025"
                 "&munis=Manaus+-+AM&exploreagglevel=sec"
                 "&explorecategory=Transa%C3%A7%C3%B5es+especiais",
        "linhas_contem": ["Sem comércio mundial do BACI para essa categoria."],
    })
    casos.append({
        "nome": "Tendencias/motivo nao depende do ano do slider",
        "query": "lang=pt&view=trends&medida=mundial&year=2025"
                 "&trendsagglevel=sec&trendscategory=Transa%C3%A7%C3%B5es+especiais",
        "linhas_contem": ["Sem comércio mundial do BACI para essa categoria."],
    })

    # Link publicado antes da correção de grafia da fonte. Sem NOMES_ANTIGOS
    # ele cai calado em "Animais vivos", com o título dizendo isso. A faixa
    # do Ranking segue a categoria, então o link velho tem que desenhar a
    # MESMA faixa da grafia nova; `nao_no_titulo` sozinho passaria com
    # qualquer terceiro título.
    SECAO_ALIMENTOS = ("+das+ind{}trias+alimentares%3B+Bebidas%2C"
                       "+l%C3%ADquidos+alco%C3%B3licos+e+vinagres%3B+Tabaco+e+seus"
                       "+suced%C3%A2neos+manufaturados")
    casos.append({
        "nome": "Secao alimentos pela grafia nova",
        "query": "lang=pt&view=ranking&medida=valor&year=2023&rankagglevel=sec"
                 "&rankcategory=Produtos" + SECAO_ALIMENTOS.format("%C3%BAs"),
        "nao_no_titulo": "Animais vivos",
    })
    casos.append({
        "nome": "Link com a grafia antiga da secao continua valendo",
        "query": "lang=pt&view=ranking&medida=valor&year=2023&rankagglevel=sec"
                 "&rankcategory=Produtos" + SECAO_ALIMENTOS.format("%C3%BA"),
        "nao_no_titulo": "Animais vivos",
        "spark_igual_a": "Secao alimentos pela grafia nova",
        "normaliza_extra": {"rankcategory"},
    })
    SECAO_GORDURAS = ("Gorduras+e+%C3%B3leos+animais+ou+vegetais%3B+Produtos+da+sua"
                      "+d{}ssocia%C3%A7%C3%A3o%3B+Gorduras+alimentares+elaboradas%3B"
                      "+Ceras+de+origem+animal+ou+vegetal")
    casos.append({
        "nome": "Secao gorduras pela grafia nova",
        "query": "lang=pt&view=ranking&medida=valor&year=2023&rankagglevel=sec"
                 "&rankcategory=" + SECAO_GORDURAS.format("i"),
        "nao_no_titulo": "Animais vivos",
    })
    casos.append({
        "nome": "Link com a grafia antiga de gorduras continua valendo",
        "query": "lang=pt&view=ranking&medida=valor&year=2023&rankagglevel=sec"
                 "&rankcategory=" + SECAO_GORDURAS.format("o"),
        "nao_no_titulo": "Animais vivos",
        "spark_igual_a": "Secao gorduras pela grafia nova",
        "normaliza_extra": {"rankcategory"},
    })
    # Sem denominador em NENHUM ano com exportação tem duas causas, e a frase
    # tem que dizer a verdadeira. Os casos acima só exercitam "Transações
    # especiais", em que a causa é a categoria; estes quatro são a outra.
    # Grajaú só exportou em 2023, a lacuna da população: uma versão afirmava
    # "fora da série, que vai de 2001 a 2026". Estreito só exportou em 2025,
    # sem categoria nenhuma na tela, e ouvia "essa categoria". Acará exportou
    # químicas, seção que TEM BACI, só em 2025 e 2026.
    casos.append({
        "nome": "Explorar/lacuna da populacao nomeia o ano",
        "query": "lang=pt&view=explore&medida=percapita&year=2020&munis=Graja%C3%BA+-+MA",
        "linhas_contem": ["Sem população do IBGE para 2023, o único ano com exportação nestes filtros."],
    })
    casos.append({
        "nome": "Explorar/% do mundo sem categoria, exportacao fora do BACI",
        "query": "lang=pt&view=explore&medida=mundial&year=2020&munis=Estreito+-+MA",
        "linhas_contem": ["Sem comércio mundial do BACI para 2025, o único ano com exportação nestes filtros."],
    })
    casos.append({
        "nome": "Explorar/categoria com BACI, exportacao so fora dele",
        "query": "lang=pt&view=explore&medida=mundial&year=2020&munis=Acar%C3%A1+-+PA"
                 "&exploreagglevel=sec&explorecategory=Produtos+das+ind%C3%BAstrias"
                 "+qu%C3%ADmicas+ou+ind%C3%BAstrias+conexas",
        "linhas_contem": ["Sem comércio mundial do BACI para 2025, 2026, os únicos anos com exportação nestes filtros."],
    })
    casos.append({
        "nome": "Tendencias/produto, escopo que so exportou fora do BACI",
        "query": "lang=pt&view=trends&medida=mundial&year=2020&trendsorientation=produto"
                 "&trendsprodutolevel=sec&trendsscope=Estreito+-+MA",
        "linhas_contem": ["Sem comércio mundial do BACI para 2025, o único ano com exportação nestes filtros."],
    })

    # Escala log com a série toda zero: o log quebra a linha em todo zero, e
    # sobrava a moldura sem linha e sem frase.
    casos.append({
        "nome": "Explorar/log com tudo zero diz",
        "query": "lang=pt&view=explore&medida=kg&year=2014&munis=Peri+Mirim+-+MA&log=1",
        "linhas_contem": ["Todos os valores são zero, e a escala log não mostra zero."],
    })

    # Tendências sem exportação nenhuma ficava com a grade vazia e muda: o
    # Acre não exportou "Armas e munições" em ano nenhum (0 linhas no .rds).
    casos.append({
        "nome": "Tendencias/sem exportacao diz",
        "query": "lang=pt&view=trends&medida=valor&year=2015&state=AC"
                 "&trendsagglevel=sec"
                 "&trendscategory=Armas+e+muni%C3%A7%C3%B5es%3B+suas+partes+e+acess%C3%B3rios",
        "linhas_contem": ["Nada exportado com estes filtros, em nenhum ano da série."],
    })

    # Os dois buracos que a terceira revisão independente usou para entrar.
    # Nenhum dos 149 casos anteriores cobria estas duas combinações, e os
    # dois defeitos que elas pegam foram introduzidos por consertos.

    # Escopo de município com medida relativa: a faixa sumia porque a
    # precedência do escopo estava escrita duas vezes e uma delas esquecia
    # `scope`. A checagem de cobertura recusava uma divisão legítima e o
    # traço virava uma tira em branco, em 84 combinações.
    casos.append({
        "nome": "Faixa/escopo de municipio em medida relativa",
        "query": "lang=pt&year=2022&view=ranking&medida=percapita"
                 "&rankorientation=produto&rankscope=Sorriso+-+MT",
        # `spark_difere_de` NAO basta aqui, e eu cai nessa: com o defeito a
        # faixa fica VAZIA, e traco vazio tambem "difere" do da regiao, entao
        # o caso passava feliz. `spark_subcaminhos` exige que ela tenha sido
        # desenhada: dois trechos, porque a populacao comeca em 2001 e falta
        # em 2023. Com a recusa indevida sao zero.
        "spark_subcaminhos": 2,
        "spark_difere_de": "Faixa/regiao sem recorte",
        "total_contem": ["US$ 23,3 mil"],
    })
    # O MESMO escopo, agora na orientacao Municipios, onde o seletor dele sai
    # da tela (aplicarOrientacao esconde `#ranking-by-produto-group` quando a
    # orientacao e "municipio"). O escopo fica guardado no estado e continuava
    # pilotando a faixa: ela mostrava Sorriso enquanto o total ao lado mostrava
    # a regiao, e nada na tela nomeava Sorriso. Aqui a asserção é de IGUALDADE
    # com a referencia da regiao, e nao `spark_difere_de`: com o defeito a
    # faixa segue Sorriso e DIFERE, entao exigir diferenca passaria com o
    # defeito de volta. Igualdade tambem recusa faixa vazia e faixa reta.
    # Os BOTOES de medida, clicados. Toda a suite chegava na medida por
    # `medida=` na query, e por isso ninguem notou que o botao "% do mundo"
    # nao tem listener: sao quatro addEventListener para cinco botoes, e a
    # medida que esta PR entrega so existia por URL. O grupo faz o trabalho
    # do principio 3 la de cima (controle que nao faz nada tem que falhar):
    # com o defeito, clicar em "% do mundo" deixa a assinatura IGUAL a do
    # caso sem clique nenhum.
    casos.append({
        "nome": "Botao de medida/sem clicar",
        "query": "lang=pt&view=ranking&year=2023",
        "grupo": "botoes de medida",
    })
    for chave, rotulo, total in [
        ("kg", "quilo", None),
        ("percapita", "por habitante", None),
        ("pib", "% do PIB", None),
        # 64.303.217.133 / 22.958.882.317.274 = 0,28008%, conferido no .rds.
        ("mundial", "% do mundo", "0,3%"),
    ]:
        caso = {
            "nome": f"Botao de medida/{rotulo}",
            "query": "lang=pt&view=ranking&year=2023",
            "clique": f"#medida-{chave}",
            "grupo": "botoes de medida",
        }
        if total:
            caso["total_contem"] = [total]
        casos.append(caso)

    # O Ranking afirmava "Nada exportado com estes filtros, neste ano" para a
    # secao sem denominador, e e falso: "Transacoes especiais" exportou
    # US$ 178,9 mi em 2012, em 17 municipios (conferido no .rds). A Variacao
    # ganhou a guarda e o Ranking nao, e o Ranking e a tela de abertura.
    #
    # A asserção prende a frase INTEIRA, e e ela que separa os dois defeitos
    # que este caso cobre. Antes a tela dizia "Nada exportado com estes
    # filtros, neste ano" (falso: a secao exportou). Depois da guarda, mas
    # antes do conserto da frase, ela dizia "Sem comercio mundial do BACI para
    # 2012. A serie vai de 1997 a 2024", recusando um ano que ela mesma dizia
    # ter. Prender so o comeco da frase passaria nos DOIS estados errados.
    #
    # Os dois lados da bifurcacao ja tem caso e nao precisam de um novo:
    # "Mundial/ano que o BACI nao alcanca" prende a frase de ANO inteira, e
    # "Mundial/o denominador segue a categoria da tela" falha se esta frase
    # aparecer onde a categoria TEM denominador.
    casos.append({
        "nome": "Mundial/Ranking nao diz 'nada exportado' sem denominador",
        "query": "lang=pt&year=2012&view=ranking&medida=mundial"
                 "&rankagglevel=sec&rankcategory=Transa%C3%A7%C3%B5es+especiais",
        "linhas_contem": ["Sem comércio mundial do BACI para essa categoria."],
    })
    # O caso acima cobre o nivel de SECAO. Mas dos 194 pares (sh4, ano) que a
    # Amazonia exporta sem denominador mundial dentro de 1997-2024, 193 estao
    # no nivel SH4, e esse caminho e outro: `escopoDeProduto` le
    # `rankingProduct` (codigo) e nao `rankingCategory` (nome), e o indice do
    # mundo chaveia o SH4 por codigo. Testar so a secao deixaria 193 dos 194
    # sem caso.
    #
    # 0308 e um dos 193 que o BACI nunca cobriu: nao e consequencia da retirada
    # do 8524, e sim defeito que ja estava no ar. Antes da guarda o Ranking
    # dizia "Nada exportado com estes filtros, neste ano" para ele.
    casos.append({
        "nome": "Mundial/SH4 sem denominador, dos que o BACI nunca cobriu",
        "query": "lang=pt&year=2018&view=ranking&rankagglevel=sh4"
                 "&rankproduct=0308&medida=mundial",
        "linhas_contem": ["Sem comércio mundial do BACI para essa categoria."],
    })
    # E o par que o export passou a retirar: 8524 em 2024 dava fatia de 105,2%
    # na primeira linha do ranking de produtos, porque o codigo saiu da
    # nomenclatura do SH e o BACI encolheu para o residuo enquanto a COMEX
    # seguiu reportando Manaus. Agora cai na mesma frase.
    casos.append({
        "nome": "Mundial/SH4 que o export retirou por passar de 100%",
        "query": "lang=pt&year=2024&view=ranking&rankagglevel=sh4"
                 "&rankproduct=8524&medida=mundial",
        "linhas_contem": ["Sem comércio mundial do BACI para essa categoria."],
    })

    casos.append({
        "nome": "Faixa/escopo escondido na orientacao Municipios",
        "query": "lang=pt&year=2015&view=ranking&medida=percapita"
                 "&rankorientation=municipio&rankscope=Sorriso+-+MT",
        "spark_igual_a": "Sparkline/por habitante",
    })
    # Mesma coisa na Composicao, onde quem esconde e setCompositionOrientation
    # (`#composition-by-produto-group` fica escondido fora da orientacao
    # Produtos). A faixa dizia US$ 2,6 bi (Sorriso) enquanto o grafico
    # empilhava a regiao inteira por estado, US$ 64,2 bi.
    casos.append({
        "nome": "Faixa/Composicao em Estado sem escopo",
        "query": "lang=pt&view=composition&medida=valor&year=2022"
                 "&comporientation=estado",
    })
    casos.append({
        "nome": "Faixa/Composicao escopo escondido em Estado",
        "query": "lang=pt&view=composition&medida=valor&year=2022"
                 "&comporientation=estado&compscope=Sorriso+-+MT",
        "spark_igual_a": "Faixa/Composicao em Estado sem escopo",
    })
    # Ranking de produtos com filtro de país na fatia mundial: as linhas
    # caíam no denominador único e eram todas divididas pelo comércio
    # mundial inteiro, com fatores de até 146 vezes, e a ordem vinha do
    # valor absoluto. A asserção atravessa duas linhas porque prende as duas
    # coisas: "Animais vivos" só fica em 2º na ordem da fatia.
    casos.append({
        "nome": "Mundial/ranking de produtos com filtro de pais",
        "query": "lang=pt&year=2023&view=ranking&rankorientation=produto"
                 "&rankprodutolevel=sec&rankpais=China&medida=mundial",
        "linhas_contem": ["1.Produtos do reino vegetal2,0% | 2.Animais vivos"],
    })

    # A fatia mundial (#289) divide por PRODUTO, não por lugar, e no ranking
    # por produto o denominador deixa de ser constante. Isso muda a ordem, e
    # esta asserção atravessa duas linhas de propósito: sem a reordenação a
    # segunda linha seria "Minérios de ferro", que é o 2º em valor absoluto e
    # nem aparece no topo da fatia mundial. Corindo artificial é o 6º em valor
    # e o 2º em fatia.
    casos.append({
        "nome": "Mundial/ranking por produto reordena",
        "query": "lang=pt&view=ranking&rankorientation=produto"
                 "&rankprodutolevel=sh4&medida=mundial&year=2023",
        "linhas_contem": ["1.Soja, mesmo triturada22,3% | 2.Corindo"],
    })
    # Entidade que NÃO é produto: o denominador vem do recorte de categoria da
    # tela, e não do escopo geográfico. Com reino vegetal selecionado, Sorriso
    # é 0,378% do mundo daquela seção (conferido no .rds), não do mundo todo.
    casos.append({
        "nome": "Mundial/o denominador segue a categoria da tela",
        "query": "lang=pt&view=ranking&medida=mundial&rankagglevel=sec"
                 "&rankcategory=Produtos+do+reino+vegetal&year=2023",
        "linhas_contem": ["1.Sorriso - MT0,4%"],
    })
    # O BACI para em 2024 e a COMEX vai até 2026.
    casos.append({
        "nome": "Mundial/ano que o BACI não alcança",
        "query": "lang=pt&view=ranking&rankorientation=produto"
                 "&rankprodutolevel=sh4&medida=mundial&year=2026",
        "linhas_contem": ["Sem comércio mundial do BACI para 2026. "
                          "A série vai de 1997 a 2024."],
    })
    # Porcentagem não leva prefixo de moeda: a tela mostrava "US$ 22,3" para
    # 22,3% do mundo, porque quatro formatadores testavam só pelo "pib".
    casos.append({
        "nome": "Mundial/porcentagem sem prefixo de moeda",
        "query": "lang=en&view=ranking&rankorientation=produto"
                 "&rankprodutolevel=sh4&medida=mundial&year=2023",
        "linhas_contem": ["1.Soya beans, whether or not broken22.3%"],
    })

    # O Mapa abre em "todos os produtos" desde a issue #288. Antes abria na
    # compatibilidade florestal, com o primeiro botão apagado e o segundo
    # aceso. Um padrão é fácil de reverter sem querer num refactor, e nada
    # mais na fumaça olha para ele: sem parâmetro, o título NÃO pode ser o da
    # lente florestal.
    casos.append({
        "nome": "Mapa/abre em todos os produtos",
        "query": "lang=pt&view=map&year=2023",
        "nao_no_titulo": "compatível com a floresta",
    })

    # Os quatro achados da revisão independente da #291, todos com a mesma
    # raiz: escopoDeProduto() adivinhava o recorte a partir de um par de
    # campos que nem sempre era o par ativo da tela.

    # No nível SH4 a escolha mora em `rankproduct`, não em `rankcategory`.
    # Lendo o campo errado a soja caía no comércio mundial INTEIRO: o total
    # dizia 0,092% em vez de 22,3%, fator de 242. Os dois casos abaixo pedem
    # o MESMO número pelos dois caminhos, e é essa igualdade que pega o erro.
    casos.append({
        "nome": "Mundial/soja por produto",
        "query": "lang=pt&view=ranking&rankorientation=produto"
                 "&rankprodutolevel=sh4&medida=mundial&year=2023",
        "linhas_contem": ["1.Soja, mesmo triturada22,3%"],
    })
    casos.append({
        "nome": "Mundial/soja pelo filtro de SH4 da outra orientacao",
        "query": "lang=pt&view=ranking&medida=mundial&year=2023"
                 "&rankagglevel=sh4&rankproduct=1201",
        "linhas_contem": ["1.Sorriso - MT1,5%"],
    })
    # Categoria escolhida na orientação Municípios sobrevive no estado quando
    # a orientação vira Produtos, e o seletor sai da tela. Lê-la ali dava um
    # total de 9,1%, a região inteira dividida pelo mundo de uma seção só.
    casos.append({
        "nome": "Mundial/categoria fora da tela nao contamina",
        "query": "lang=pt&view=ranking&rankorientation=produto&medida=mundial"
                 "&year=2023&rankagglevel=sec&rankcategory=Produtos+do+reino+vegetal",
        "linhas_contem": ["1.Produtos do reino vegetal4,2%"],
        # O total é o que erra aqui: as linhas têm cada uma o seu denominador
        # e saem certas mesmo com a contaminação. Com ela, o total diz 9,1%,
        # a região inteira sobre o mundo do reino vegetal.
        "total_contem": ["0,3%"],
    })
    # A orientação Países não tem denominador: o BACI publica o mundo por
    # produto. Antes de ser explícito, cada tela falhava calada e diferente,
    # e o Explorar chegava a desenhar cinco traços retos em 0,0%. Agora a
    # medida cai para Valor com motivo PRÓPRIO, diferente do da Composição.
    casos.append({
        "nome": "Mundial/Paises cai para valor com o motivo certo",
        "query": "lang=pt&view=ranking&rankorientation=pais&medida=mundial&year=2023",
        "normaliza_extra": {"medida"},
        "aviso_comeca": "A medida voltou para Valor: a fatia é do mundo de um produto",
        "linhas_contem": ["1.ChinaUS$ 27,5 bi"],
    })

    # A ressalva do % do PIB não estava fixada em lugar nenhum, e é o texto
    # da tela com mais vontade de crescer: ela carrega duas advertências de
    # método que precisam caber numa linha embaixo dos botões.
    casos.append({
        "nome": "Relativas/ressalva do % do PIB",
        "query": "lang=pt&view=ranking&medida=pib&year=2015",
        "aviso_comeca": "Passar de 100% acontece: exportação é valor bruto, PIB é valor adicionado.",
    })
    # Par escrito na URL é escolha de quem abriu o link: não se mexe, e aí a
    # frase do ano que falta tem que explicar o motivo CERTO. Ela dizia
    # "a população do IBGE não tem 2023" para qualquer ano, inclusive para
    # 1997, onde o motivo é a série começar em 2001.
    #
    # A frase inteira está fixada aqui de propósito: ela já carregou jargão
    # ("sem denominador") e elogio do próprio app ("o app não inventa"), e é
    # o tipo de texto que volta a crescer se ninguém estiver olhando.
    casos.append({
        "nome": "Relativas/par na URL fica, com a frase certa",
        "query": "lang=pt&view=change&medida=percapita&yeara=1997&yearb=2020",
        "linhas_contem": ["Sem população do IBGE para 1997. A série vai de 2001 a 2026, sem 2023."],
    })
    casos.append({
        "nome": "Relativas/frase do PIB traz a faixa do PIB",
        "query": "lang=pt&view=ranking&medida=pib&year=2024",
        "linhas_contem": ["Sem PIB municipal do IBGE para 2024. A série vai de 2002 a 2023."],
    })
    # A lacuna que é o próprio ano pedido não pode repetir o número ("para
    # 2023 ... sem 2023") nem desaparecer: sem ela a frase afirmaria uma faixa
    # que contém o ano que acabou de recusar. Vira "esse ano".
    casos.append({
        "nome": "Relativas/a lacuna do ano pedido nao se contradiz",
        "query": "lang=pt&view=ranking&medida=percapita&year=2023",
        "linhas_contem": ["Sem população do IBGE para 2023. A série vai de 2001 a 2026, sem esse ano."],
    })

    # Categoria de país inválida na URL: o app cura o estado e o <select>, e
    # precisa curar a URL também, senão ela promete o que a tela não mostra.
    # SÓ O SH2 reproduz: as categorias dele chegam sob demanda, depois do
    # updateUrl() do init. No SEC a cura já acontecia antes.
    casos.append({
        "nome": "Ranking x pais/categoria invalida no sh2",
        "query": ("lang=pt&year=2015&view=ranking&rankorientation=pais"
                  "&rankpaisnivel=sh2&rankpaiscategoria=NAO EXISTE"),
        "normaliza_extra": {"rankpaiscategoria"},
        "url_sem": ["NAO EXISTE", "NAO%20EXISTE", "NAO+EXISTE"],
    })

    # O Mapa não usa medida NENHUMA: ele colore o município pela categoria do
    # produto principal, e o tooltip mostra valor e quilo lado a lado, sempre.
    # Por isso o grupo inteiro sai da tela, em vez de ficar com botões inertes.
    #
    # E a medida escolhida SOBREVIVE: sem `normaliza_extra`, este caso exige
    # que `medida=percapita` continue na URL depois do Mapa. Derrubar para
    # valor fazia a pessoa perder a escolha sem ver explicação nenhuma, já que
    # não há controle na tela para explicar.
    casos.append({
        "nome": "Relativas/Mapa esconde o grupo de medidas",
        "query": "lang=pt&year=2015&view=map&medida=percapita",
        "medida_visivel": False,
    })


    # Número pequeno não pode virar zero.
    #
    # O Acre tem 4 municípios exportando em 2015, então todos aparecem na
    # tela e o menor deles é verificável: Senador Guiomard exportou US$ 1.454
    # com 21.182 habitantes, o que dá US$ 0,069 por habitante e 0,0014% do
    # PIB. Com `maximumFractionDigits: 0` para tudo, os dois saíam "US$ 0" e
    # "0,00%" — indistinguível de não ter exportado, que é a distinção que o
    # resto do app faz questão de manter.
    casos.append({
        "nome": "Pequenos/por habitante no AC",
        "query": "lang=pt&year=2015&view=ranking&medida=percapita&state=AC",
        "linhas_contem": ["Senador Guiomard - AC", "US$ 0,069", "US$ 10,5", "US$ 497"],
    })
    casos.append({
        "nome": "Pequenos/% do PIB no AC",
        "query": "lang=pt&year=2015&view=ranking&medida=pib&state=AC",
        "linhas_contem": ["Senador Guiomard - AC", "0,0014%", "0,2%", "14,6%"],
    })
    # O mesmo na Variação, onde o número pequeno é a DIFERENÇA: Parintins foi
    # de 0,0846% do PIB em 2015 para 0,0773% em 2020, uma queda de 0,0073
    # ponto percentual que aparecia como "-0,0%".
    casos.append({
        "nome": "Pequenos/delta da Variacao em % do PIB",
        "query": "lang=pt&view=change&medida=pib&yeara=2015&yearb=2020",
        "linhas_contem": ["Parintins - AM", "-0,0073%"],
    })

    # O aviso da queda é de uma vez só: sair da Composição e voltar não o
    # ressuscita, porque a queda não aconteceu de novo.
    casos.append({
        "nome": "Relativas/aviso da queda nao ressuscita",
        "query": "lang=pt&year=2015&view=composition&medida=percapita",
        "passos": [("clique", "#view-map"), ("clique", "#view-composition")],
        "aviso_comeca": "",
    })

    # ---- Achados da avaliação no navegador depois do lançamento (dez/2026) ----
    final, completo, meses = ano_parcial_comex()
    parcial = f"{final} (parcial, {meses} meses)"

    # A Variação abria em {inicio} → {final}, e o ano final tem só alguns
    # meses: 54 municípios trocavam de sinal em relação a 1997 → 2025, sem
    # nada na tela dizendo que o ano era parcial.
    casos.append({
        "nome": "Variacao/abre no ultimo ano completo",
        "query": "lang=pt&view=change",
        "texto_contem": {"#change-legend-b-label": [str(completo)]},
        "texto_sem": {"#change-legend-b-label": [str(final)]},
    })
    # Quem pede o ano parcial (link antigo, ou escolhendo no seletor) vê a
    # marca na legenda e no seletor.
    casos.append({
        "nome": "Variacao/ano parcial marcado",
        "query": f"lang=pt&view=change&yeara=2020&yearb={final}",
        "texto_contem": {"#change-legend-b-label": [parcial],
                         "#change-year-b": [parcial]},
    })
    # O outro caminho até o ano parcial: o ajuste do par ao denominador ia
    # para o ÚLTIMO ano da série. Do % do PIB (que leva o par a 2023) para
    # por habitante, 2023 é a lacuna da população e o par caía no parcial.
    casos.append({
        "nome": "Variacao/ajuste do par para no ano completo",
        "query": "lang=pt&view=change&medida=pib",
        "passos": [("clique", "#medida-percapita")],
        "aviso_comeca": f"A comparação foi para 2002 → {completo},",
    })

    # Em inglês os valores saíam com "mil", "mi" e "bi": "US$ 78.9 mil" se lê
    # como milhões.
    casos.append({
        "nome": "EN/abreviacao do valor em ingles",
        "query": "lang=en&state=AC",
        "texto_contem": {"#ranking-rows": [" K"]},
        "texto_sem": {"#ranking-rows": [r"\d (mil|mi|bi)\b"]},
    })

    # O eixo do Explorar tinha piso de 1 no máximo: em % do mundo ia até 1,0%
    # com o dado perto de 0,05%, e na escala log começava em US$ 1.
    casos.append({
        "nome": "Explorar/eixo de % do mundo segue o dado",
        "query": "lang=pt&view=explore&medida=mundial",
        "texto_contem": {"#explore-svg text": ["0,08%"]},
        "texto_sem": {"#explore-svg text": [r"(^|\| )1,0%"]},
    })
    casos.append({
        "nome": "Explorar/eixo log comeca no dado",
        "query": "lang=pt&view=explore&log=1",
        "texto_sem": {"#explore-svg text": [r"(^|\| )US\$ 1( \||$)"]},
    })
    # Marcas em quartos do máximo saíam "1010 · 2019 · 3029" no índice.
    casos.append({
        "nome": "Explorar/indice com marcas redondas",
        "query": "lang=pt&view=explore&index=1",
        "texto_contem": {"#explore-svg text": ["2.000"]},
    })

    # O Mapa em inglês tinha a legenda e os produtos em português, e o
    # tooltip escrevia o município em maiúsculas e sem acento.
    TOOLTIP_MAPA = [("mouse", ".leaflet-container", 0.55, 0.62)]
    casos.append({
        "nome": "Mapa/legenda e tooltip em ingles",
        "query": "lang=en&view=map&year=2025",
        "passos": TOOLTIP_MAPA,
        "texto_contem": {".legend": ["Wood and articles of wood"],
                         ".leaflet-tooltip": ["Municipality: Nova Canaã do Norte",
                                              "Main product: Animal (not fish) guts"]},
        "texto_sem": {".legend": ["Madeira"],
                      ".leaflet-tooltip": [r"[A-ZÀ-Ý]{4,}"]},
    })
    casos.append({
        "nome": "Mapa/tooltip em portugues com o nome do municipio",
        "query": "lang=pt&view=map&year=2025",
        "passos": TOOLTIP_MAPA,
        "texto_contem": {".leaflet-tooltip": ["Município: Nova Canaã do Norte",
                                              "Principal produto: Tripas, bexigas"]},
    })

    # Grafias da fonte corrigidas em data-raw/comex.R, e o link antigo com
    # "Minerios" ainda valendo pelo NOMES_ANTIGOS.
    casos.append({
        "nome": "Rotulos/grafias corrigidas em ingles",
        "query": "lang=en&rankorientation=produto",
        "linhas_contem": ["Live animals", "Textiles and textile articles"],
    })
    casos.append({
        "nome": "Rotulos/Minerios na legenda do mapa",
        "query": "lang=pt&view=map&year=2025",
        "texto_contem": {".legend": ["Minérios, escórias e cinzas"]},
    })
    casos.append({
        "nome": "Rotulos/link com a grafia antiga de Minerios",
        "query": "lang=pt&rankagglevel=sh2&rankcategory=Minerios%2C+esc%C3%B3rias+e+cinzas",
        "normaliza_extra": {"rankcategory"},
        "texto_contem": {"#plot-title": ["Minérios, escórias e cinzas"]},
    })

    return casos


def verifica_comex(r):
    # Eixo degenerado e defeito SE a tela deveria ter desenhado. Quando o app
    # diz, com todas as letras, que nao ha o que mostrar, o eixo baixo e
    # consequencia e nao sintoma.
    if r["topo"] and not r.get("vazio"):
        v = parse_valor(r["topo"])
        if v is not None and v < PISO_EIXO:
            return (f"eixo degenerado: topo {r['topo']!r} = {v:g}, abaixo do piso "
                    f"{PISO_EIXO:g}. Sintoma de soma NaN: o gráfico desenha a moldura "
                    "e nenhum dado.")
    return None


# -------------------------------------------------------------- CEMPRE (mapa)

# Num coroplético o equivalente ao eixo degenerado é o mapa todo da mesma cor:
# desenha, parece certo de longe, e não ligou dado nenhum. A assinatura é o
# conjunto de cores de preenchimento, e a asserção é que haja mais de uma.
SONDA_CEMPRE = """() => {
  // O app cria painéis próprios (leaflet-paneMain para os municípios,
  // leaflet-paneBoundaries para as fronteiras) em vez de usar o
  // leaflet-overlay-pane padrão, que fica VAZIO. Procurar no painel padrão foi
  // o primeiro jeito que escrevi isto, e ele acusava "o Leaflet não montou"
  // nos nove casos enquanto o mapa estava perfeito na tela.
  //
  // Daí varrer todos os SVG do map-pane e ficar com o que tem mais polígonos:
  // é o coroplético, qualquer que seja o nome do painel. Pegar o painel pelo
  // nome amarraria o teste a um detalhe que o app pode mudar sem quebrar nada.
  const svgs = [...document.querySelectorAll('.leaflet-map-pane svg')];
  if (!svgs.length) return { erro: 'o Leaflet não montou nenhum painel de vetores' };
  const alvo = svgs.map(s => ({ s, n: s.querySelectorAll('path').length }))
                   .sort((a, b) => b.n - a.n)[0].s;
  const paths = [...alvo.querySelectorAll('path')];
  const cores = {};
  for (const p of paths) {
    const f = p.getAttribute('fill');
    if (f) cores[f] = (cores[f] || 0) + 1;
  }
  const legenda = document.querySelector('.legend');
  return {
    marcas: paths.length,
    cores: Object.keys(cores).length,
    // Ordenado para a assinatura não depender da ordem de pintura.
    assinatura: JSON.stringify(Object.entries(cores).sort()),
    aviso: (() => {
      const h = document.getElementById('medida-hint');
      return h && h.getClientRects().length ? h.textContent.trim() : '';
    })(),
    legenda: legenda ? legenda.textContent.replace(/\\s+/g, ' ').trim().slice(0, 60) : null,
    carregando: /Carregando|Loading/.test(document.body.textContent),
    efetiva: location.search,
  };
}"""

VARS_CEMPRE = [
    "cempre_n_empresas_organizacoes",
    "cempre_n_ocupados",
    "cempre_n_ocupados_assalariados",
    "cempre_salarios_remuneracoes",
]


def casos_cempre():
    c = []
    # Uma variável por vez no mesmo ano: quatro mapas que têm que diferir entre
    # si, senão o select de variável não chegou aos dados.
    for v in VARS_CEMPRE:
        c.append({"nome": f"var/{v.replace('cempre_', '')}", "grupo": "variaveis",
                  "query": f"lang=pt&x={v}&filter=2015"})
    # O mesmo para o ano, com a variável fixa.
    for ano in [2006, 2013, 2021, 2022, 2024]:
        c.append({"nome": f"ano/{ano}", "grupo": "anos",
                  "query": f"lang=pt&x={VARS_CEMPRE[0]}&filter={ano}"})
    # As medidas derivadas: por 100 mil habitantes nas contagens, por habitante
    # nos salários; % do PIB só para salários, que é a única variável em R$.
    # Agrupadas para a assinatura porque trocar a medida tem que mudar o mapa.
    for m in ["abs", "hab"]:
        c.append({"nome": f"medida/{m}", "grupo": "medidas",
                  "query": f"lang=pt&x={VARS_CEMPRE[0]}&filter=2015&medida={m}"})
    c.append({"nome": "população ausente/2023", "grupo": None,
              "query": f"lang=pt&x={VARS_CEMPRE[0]}&filter=2023&medida=hab",
              "mapa_sem_dados": True,
              "aviso_comeca": "Sem população municipal comparável"})
    c.append({"nome": "medida/pib (salários)", "grupo": None,
              "query": "lang=pt&x=cempre_salarios_remuneracoes&filter=2015&medida=pib"})
    # Combinação inválida: o app tem que cair para "abs", não quebrar nem
    # mostrar um mapa vazio.
    c.append({"nome": "medida/pib inválida", "grupo": None,
              "query": f"lang=pt&x={VARS_CEMPRE[0]}&filter=2015&medida=pib"})

    # Salários nominais e corrigidos pelo INPC devem gerar mapas diferentes.
    c.append({"nome": "preço/nominal", "grupo": "precos",
              "query": f"lang=pt&x=cempre_salarios_remuneracoes&filter=2015&precos=nominal"})
    c.append({"nome": "preço/real", "grupo": "precos",
              "query": f"lang=pt&x=cempre_salarios_remuneracoes&filter=2015&precos=real"})

    # Inglês, que troca rótulos e formatação de número.
    c.append({"nome": "en", "grupo": None,
              "query": f"lang=en&x={VARS_CEMPRE[0]}&filter=2015"})
    # Modo embutido, que a página do site vai usar.
    c.append({"nome": "embutido", "grupo": None,
              "query": f"lang=pt&x={VARS_CEMPRE[0]}&filter=2015&embed=1"})

    # Comparação de anos não tem parâmetro de URL, só o botão.
    c.append({"nome": "comparar anos", "grupo": None,
              "query": f"lang=pt&x={VARS_CEMPRE[0]}&filter=2015",
              "clique": "#compare-toggle"})
    return c


def verifica_cempre(r):
    if r["cores"] <= 1:
        return (f"mapa de uma cor só ({r['cores']}): desenhou {r['marcas']} polígonos e "
                "nenhum degradê. Sintoma de dado que não ligou na geometria.")
    if not r["legenda"]:
        return "mapa sem legenda: sem ela as cores não querem dizer nada"
    return None


# ----------------------------------------------------------------- o registro

APPS = {
    "comex_exp_municipio": {
        "sonda": SONDA_COMEX,
        # Fora do Mapa, pronto de cara. No Mapa, quando ha poligono desenhado,
        # contado como a sonda conta (traço com mais de 40 caracteres, visivel).
        "pronto": """() => !document.querySelector('#view-map.active')
          || [...document.querySelectorAll('.chart-wrap svg path')].some(e =>
               (e.getAttribute('d') || '').length > 40 && e.getClientRects().length > 0)""",
        "casos": casos_comex,
        "verifica": verifica_comex,
        # Um Ranking vazio não tem assinatura: ele é idêntico em dólar e em
        # quilo por construção, e isso está certo. Devolver None aqui pula a
        # comparação, em vez de acusar um controle inerte que não existe.
        "assinatura": lambda r: None if r.get("vazio") else (r["topo"] or r["ranking"]),
        # `compproduto` é preenchido com a primeira categoria quando vem vazio
        # ou inválido, e `year` pode recuar para o último ano completo. Pedido
        # vazio já é pulado na própria comparação, então `state` não precisa
        # estar aqui, e não deve: é assim que os casos com UF verificam que o
        # filtro pegou.
        "normaliza": {"compproduto", "year", "embed"},
    },
    "map_dz_munic_cempre": {
        "sonda": SONDA_CEMPRE,
        "casos": casos_cempre,
        "verifica": verifica_cempre,
        "assinatura": lambda r: r["assinatura"],
        # `filter` porque a comparação de anos reescreve o ano para o par
        # corrente. `medida` porque uma combinação inválida cai para "abs" de
        # propósito, e esse é justamente um dos casos testados.
        "normaliza": {"filter", "medida", "embed"},
    },
}


# ------------------------------------------------------------------- execução

# Servidor COM THREADS, e calado.
#
# Com o TCPServer de uma thread só, que era o que estava aqui, as requisições
# paralelas do navegador entravam em fila: o app pede 17 arquivos de uma vez,
# e dois deles passam de 4 MB. Isso empurrava o `networkidle` de um caso além
# dos 30 s padrão do Playwright de vez em quando, e aí o `goto` levantava
# exceção e derrubava a suíte INTEIRA no meio — uma rodada morreu no caso 41
# de 110, sem nenhuma falha de app. O log de acesso ia para stderr e afogava
# o resultado dos casos, que é o que se quer ler.
class ServidorCalado(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class HandlerCalado(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass


def serve(raiz):
    handler = functools.partial(HandlerCalado, directory=str(raiz))
    srv = ServidorCalado(("127.0.0.1", 0), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, srv.server_address[1]


def roda_app(pagina, base, app, cfg, falhas):
    assinaturas = {}  # grupo -> {assinatura: nome do caso}
    sparks = {}       # nome do caso -> traço da faixa de anos
    erros = []
    pagina.on("pageerror", lambda e: erros.append(str(e)))

    for caso in cfg["casos"]():
        nome, query = caso["nome"], caso["query"]
        url = f"{base}?{query}"
        erros.clear()
        # Um timeout é falha DESTE caso, não da suíte: antes a exceção subia e
        # os 69 casos seguintes nunca rodavam. Uma segunda tentativa porque
        # carregar 4 MB duas vezes seguidas devagar não é mais azar, é sintoma.
        try:
            pagina.goto(url, wait_until="networkidle")
        except PlaywrightTimeout:
            erros.clear()
            try:
                pagina.goto(url, wait_until="networkidle")
            except PlaywrightTimeout as e:
                falhas.append((f"{app}/{nome}",
                               f"a página não terminou de carregar em duas tentativas: "
                               f"{str(e).splitlines()[0]}", url))
                continue
        if caso.get("clique"):
            pagina.click(caso["clique"])
            # A MESMA espera que `passos` faz abaixo, e pelo mesmo motivo. Sem
            # ela a sonda le o DOM antes do render terminar, e os casos que
            # clicam numa medida relativa leem o estado de "carregando": o
            # denominadores.json e buscado sob demanda, no primeiro render com
            # medida relativa, e o clique e que dispara a busca. Localmente
            # passava porque servir arquivo local e rapido; no CI seria cara e
            # coroa. A assimetria entre `clique` e `passos` era armadilha para
            # qualquer caso futuro, nao so para os destes cinco botoes.
            pagina.wait_for_timeout(1200)
        # Sequência de interações. A `query` sozinha só alcança estados que a
        # URL sabe descrever, e há bugs que só existem no CAMINHO até um
        # estado: desabilitar um controle impede criar uma combinação, não
        # chegar nela por outra rota. Ver o caso "SH4 + país" abaixo.
        for passo in caso.get("passos", []):
            if passo[0] == "clique":
                pagina.click(passo[1])
            elif passo[0] == "escolhe":
                pagina.select_option(passo[1], passo[2])
            elif passo[0] == "mouse":
                caixa = pagina.locator(passo[1]).first.bounding_box()
                pagina.mouse.move(caixa["x"] + caixa["width"] * passo[2],
                                  caixa["y"] + caixa["height"] * passo[3], steps=4)
            else:
                raise ValueError(f"passo desconhecido: {passo[0]!r}")
            pagina.wait_for_timeout(1200)
        # networkidle cobre os fetch tardios; esta espera é para o render que
        # acontece depois deles, e para a animação do Leaflet assentar.
        pagina.wait_for_timeout(1500)
        # E, se o app disser o que e "pronto", esperar por isso. O Mapa carrega
        # 772 poligonos, e num runner lento os 1500 ms nao bastaram: o CI de
        # 413a394 deu "Mapa [valor]: nada desenhado (0 marcas)" enquanto o
        # Mapa [kg], na mesma corrida, desenhou 772. Se o prazo estourar, a
        # sonda le mesmo assim e reprova pelo que viu.
        if cfg.get("pronto"):
            try:
                pagina.wait_for_function(cfg["pronto"], timeout=10000)
            except PlaywrightTimeout:
                pass
        r = pagina.evaluate(cfg["sonda"])

        # Erro de JS vem primeiro de propósito: quando ele existe, as outras
        # falhas são consequência, e reportar o sintoma mandaria quem for
        # consertar para o lugar errado.
        if erros:
            falhas.append((f"{app}/{nome}", f"erro de JS: {erros[0][:160]}", url))
            continue
        if r.get("erro"):
            falhas.append((f"{app}/{nome}", r["erro"], url))
            continue
        if r["carregando"]:
            falhas.append((f"{app}/{nome}", "preso em Carregando", url))
            continue
        # O piso é 1, não 3. Enquanto a contagem incluía os painéis escondidos
        # das outras vistas, 3 era um número qualquer acima do lixo de fundo;
        # com o filtro de visibilidade na sonda ela virou a contagem literal do
        # que está na tela, e aí 2 é um gráfico legítimo — a Composição por
        # estado com uma UF só desenha duas faixas, a da UF e a de "Outros".
        # Quem pega "moldura desenhada, dado nenhum" é o verifica_comex, pelo
        # eixo degenerado, que foi o bug que deu origem a este arquivo.
        #
        # O estado de vazio é exceção até disso: ele desenha uma frase, não um
        # gráfico, e é o resultado certo para a combinação pedida.
        if r["marcas"] < 1 and not r.get("vazio"):
            falhas.append((f"{app}/{nome}", f"nada desenhado ({r['marcas']} marcas)", url))
            continue

        # Num caso com passos a URL final descreve onde as interações
        # pararam, não o que a query pediu — comparar as duas não diz nada.
        normaliza = cfg["normaliza"] | caso.get("normaliza_extra", set())
        ignorados = [] if caso.get("passos") else params_ignorados(query, r["efetiva"], normaliza)
        if ignorados:
            falhas.append((f"{app}/{nome}",
                           "parâmetro ignorado, este caso não testa o que diz: "
                           + "; ".join(ignorados), url))
            continue

        proibido = caso.get("nao_no_titulo")
        if proibido and proibido in r.get("titulo", ""):
            falhas.append((f"{app}/{nome}",
                           f"o título anuncia {proibido!r} e o filtro não filtrou: {r['titulo']!r}", url))
            continue

        # `medida_visivel`: o grupo de medidas tem que estar (ou não estar) na
        # tela. Controle visível que não faz nada é pior que controle ausente.
        if "medida_visivel" in caso and r.get("medidaVisivel") != caso["medida_visivel"]:
            falhas.append((f"{app}/{nome}",
                           f"grupo de medidas visível={r.get('medidaVisivel')}, "
                           f"esperado {caso['medida_visivel']}", url))
            continue

        # `url_sem`: pedaços que NÃO podem sobrar na URL que o app reescreveu.
        # Pega o inverso do "parâmetro ignorado": valor inválido que o app
        # descartou da tela e esqueceu na URL, prometendo o que não mostra.
        sobrou = [p for p in caso.get("url_sem", []) if p in r.get("efetiva", "")]
        if sobrou:
            falhas.append((f"{app}/{nome}",
                           "a URL reescrita ainda carrega: "
                           + "; ".join(repr(p) for p in sobrou), url))
            continue

        # `eixo_cabe`: rótulo do eixo Y que não cabe na margem é cortado pelo
        # SVG, e some em silêncio: o gráfico continua certo, só ilegível.
        if caso.get("eixo_cabe") and r.get("eixoVaza"):
            falhas.append((f"{app}/{nome}",
                           f"rótulo do eixo Y cortado: {r['eixoVaza']}", url))

        # `links_resolvem`: link que dá 404 não quebra nenhuma outra prova.
        if caso.get("links_resolvem"):
            for href in [h for h in r.get("links", "").split(" | ") if h]:
                alvo = urllib.parse.urljoin(url, href)
                try:
                    req = urllib.request.Request(alvo, method="HEAD")
                    codigo = urllib.request.urlopen(req, timeout=10).status
                except Exception as e:  # noqa: BLE001
                    codigo = f"erro {e}"
                if codigo != 200:
                    falhas.append((f"{app}/{nome}",
                                   f"link {href!r} respondeu {codigo}", url))

        # `linhas_minimo`: quantas linhas a tela precisa ter desenhado.
        # `total_contem`: o rótulo de total, que tem denominador próprio e
        # pode errar sozinho.
        faltando_total = [p for p in caso.get("total_contem", [])
                          if p not in r.get("totalRotulo", "")]
        if faltando_total:
            falhas.append((f"{app}/{nome}", "não achei no total "
                           f"{r.get('totalRotulo','')!r}: "
                           + ", ".join(repr(p) for p in faltando_total), url))

        # `cartoes_contem`: o cabeçalho de UM cartão de Tendências. O ano que
        # falta só para aquela entidade tem que dar traço, não zero.
        faltando_cartao = [p for p in caso.get("cartoes_contem", [])
                           if p not in r.get("cartoes", "")]
        if faltando_cartao:
            falhas.append((f"{app}/{nome}", "não achei nos cartões: "
                           + ", ".join(repr(p) for p in faltando_cartao), url))

        # `texto_contem` / `texto_sem`: texto de elementos que a sonda não lê.
        for seletor, pedacos in caso.get("texto_contem", {}).items():
            texto = pagina.evaluate(TEXTO_DE, seletor)
            faltando = [p for p in pedacos if p not in texto]
            if faltando:
                falhas.append((f"{app}/{nome}", f"não achei em {seletor} {texto[:160]!r}: "
                               + ", ".join(repr(p) for p in faltando), url))
        for seletor, proibidos in caso.get("texto_sem", {}).items():
            texto = pagina.evaluate(TEXTO_DE, seletor)
            casou = [p for p in proibidos if re.search(p, texto)]
            if casou:
                falhas.append((f"{app}/{nome}", f"{seletor} {texto[:160]!r} casa "
                               + ", ".join(repr(p) for p in casou), url))

        if "linhas_minimo" in caso and r.get("nLinhas", 0) < caso["linhas_minimo"]:
            falhas.append((f"{app}/{nome}",
                           f"só {r.get('nLinhas', 0)} linha(s) na tela, esperado ao menos "
                           f"{caso['linhas_minimo']}", url))
            continue

        # `aviso_comeca`: o começo do texto esperado na linha de aviso, ou ""
        # para exigir que não haja aviso nenhum.
        if "aviso_comeca" in caso:
            esperado, obtido = caso["aviso_comeca"], r.get("aviso", "")
            ok = obtido == "" if esperado == "" else obtido.startswith(esperado)
            if not ok:
                falhas.append((f"{app}/{nome}",
                               f"aviso errado: esperado {esperado!r}, veio {obtido!r}", url))
                continue

        # `spark_subcaminhos`: quantos trechos o traço da faixa de anos tem.
        # Mais de um significa buraco, que é o certo quando falta denominador.
        if "spark_subcaminhos" in caso:
            trechos = r.get("spark", "").count("M")
            if trechos != caso["spark_subcaminhos"]:
                falhas.append((f"{app}/{nome}",
                               f"faixa de anos com {trechos} subcaminho(s), esperado "
                               f"{caso['spark_subcaminhos']}", url))
                continue

        # `spark_nao_reta`: a faixa pode estar desenhada e ainda assim nao
        # dizer nada, quando todos os pontos caem na mesma altura.
        if caso.get("spark_nao_reta"):
            alturas = set(re.findall(r",(-?[\d.]+)", r.get("spark", "")))
            if len(alturas) < 2:
                falhas.append((f"{app}/{nome}",
                               f"a faixa de anos saiu reta ({len(alturas)} altura(s) "
                               "distinta(s)): desenhada e sem dizer nada", url))
                continue

        # `spark_reta`: o oposto, para quando o certo e uma faixa reta (a
        # selecao que nao exportou nada fica no zero). Exige traço DESENHADO,
        # com pelo menos dois pontos: "nada desenhado" tambem tem menos de
        # duas alturas, e passaria por vacuidade.
        if caso.get("nao_vazio") and r.get("vazio"):
            falhas.append((f"{app}/{nome}",
                           "a tela declarou estado vazio onde há o que desenhar: "
                           + (r.get("linhas") or "")[:120], url))
            continue

        if caso.get("spark_reta"):
            spark = r.get("spark", "")
            pontos = re.findall(r",(-?[\d.]+)", spark)
            if len(pontos) < 2:
                falhas.append((f"{app}/{nome}",
                               f"a faixa de anos nao foi desenhada ({len(pontos)} ponto(s)): "
                               "esperado um traço reto", url))
                continue
            if len(set(pontos)) != 1:
                falhas.append((f"{app}/{nome}",
                               f"a faixa de anos tem {len(set(pontos))} alturas: "
                               "esperado um traço reto", url))
                continue

        # `spark_difere_de`: o nome de um caso anterior cujo traço TEM que ser
        # diferente deste. É o que pega a medida que não chega na faixa.
        outro = caso.get("spark_difere_de")
        if outro:
            if outro not in sparks:
                raise ValueError(f"{nome}: spark_difere_de aponta para {outro!r}, "
                                 "que não rodou antes neste app")
            if sparks[outro] == r.get("spark", ""):
                falhas.append((f"{app}/{nome}",
                               f"a faixa de anos desenhou o mesmo traço de {outro!r}: "
                               "a medida não chegou nela", url))
                continue

        # `spark_igual_a`: o oposto. Onde a faixa NAO deve seguir o recorte,
        # exigir que ela siga é tão importante quanto: sem isto, estender o
        # recorte ao Mapa passaria despercebido.
        mesmo = caso.get("spark_igual_a")
        if mesmo:
            if mesmo not in sparks:
                raise ValueError(f"{nome}: spark_igual_a aponta para {mesmo!r}, "
                                 "que não rodou antes neste app")
            if sparks[mesmo] != r.get("spark", ""):
                falhas.append((f"{app}/{nome}",
                               f"a faixa de anos desenhou traço diferente de {mesmo!r}, "
                               "e aqui ela não deveria seguir o recorte", url))
                continue
        sparks[nome] = r.get("spark", "")

        # `linhas_contem`: pedaços de texto que têm que aparecer nas linhas.
        faltou = [p for p in caso.get("linhas_contem", []) if p not in r.get("linhas", "")]
        if faltou:
            falhas.append((f"{app}/{nome}",
                           "não achei nas linhas da tela: "
                           + "; ".join(repr(p) for p in faltou), url))
            continue

        # `eixo_zero`: o caso declara que a série CERTA é toda zero, conferido
        # por fora. Aí o eixo no piso é a resposta, e não o sintoma de soma NaN
        # que a guarda procura. Só desliga essa guarda; `nao_vazio` continua
        # exigindo que a tela desenhe.
        if caso.get("mapa_sem_dados"):
            problema = (None if r["marcas"] == 772 and r["cores"] == 1 else
                        "esperados 772 polígonos na cor de ausência de dados")
        else:
            problema = None if caso.get("eixo_zero") else cfg["verifica"](r)
        if problema:
            falhas.append((f"{app}/{nome}", problema, url))
            continue

        # Dois casos do mesmo grupo com a mesma assinatura significam um
        # controle que não faz nada, ou um caso de teste duplicado.
        grupo, ass = caso.get("grupo"), cfg["assinatura"](r)
        if grupo and ass is not None:
            anterior = assinaturas.setdefault(grupo, {}).get(ass)
            if anterior:
                falhas.append((f"{app}/{nome}",
                               f"assinatura idêntica à de {anterior!r}: o controle não "
                               "chegou aos dados, ou os dois casos testam a mesma coisa",
                               url))
            else:
                assinaturas[grupo][ass] = nome

        resumo = r.get("topo") or r.get("ranking") or f"{r.get('cores')} cores"
        print(f"  {app}/{nome:38s} marcas={r['marcas']:<5d} {resumo[:70]}")


def main():
    global RAIZ
    raiz = Path(sys.argv[1] if len(sys.argv) > 1 else "web").resolve()
    RAIZ = raiz
    presentes = [a for a in APPS if (raiz / a / "index.html").exists()]
    if not presentes:
        print(f"::error::nenhum app conhecido em {raiz}. Conhecidos: {', '.join(APPS)}")
        return 1
    ausentes = [a for a in APPS if a not in presentes]
    if ausentes:
        print(f"Pulando (não estão neste site): {', '.join(ausentes)}")

    srv, porta = serve(raiz)
    falhas = []
    total = 0

    with sync_playwright() as p:
        # O modulo do playwright fixa o build do Chromium que ele espera, e
        # uma atualizacao do modulo sem `playwright install` deixa o build
        # antigo faltando com o novo ja no disco. SMOKE_CHROME aponta para o
        # binario que existe, sem baixar nada. Vazio: comportamento padrao,
        # que e o do CI.
        exe = os.environ.get("SMOKE_CHROME") or None
        nav = p.chromium.launch(executable_path=exe)
        for app in presentes:
            cfg = APPS[app]
            total += len(cfg["casos"]())
            print(f"\n{app}:")
            pagina = nav.new_page(viewport={"width": 1280, "height": 860})
            # 30 s é pouco para o app mais pesado numa máquina ocupada.
            pagina.set_default_navigation_timeout(90_000)
            pagina.set_default_timeout(30_000)
            roda_app(pagina, f"http://127.0.0.1:{porta}/{app}/", app, cfg, falhas)
            pagina.close()
        nav.close()

    srv.shutdown()

    print()
    if falhas:
        print(f"::error::{len(falhas)} falha(s) na fumaça dos apps")
        for rot, motivo, url in falhas:
            print(f"  {rot}: {motivo}")
            print(f"    {url}")
        return 1
    print(f"OK: {total} combinações em {len(presentes)} app(s), nenhuma falha.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
