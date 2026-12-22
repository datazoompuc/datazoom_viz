# Como atualizar e publicar o mapa CEMPRE

O app em web/map_dz_munic_cempre/ é estático: HTML, CSS e JavaScript leem JSON e GeoJSON. Não há servidor R em produção.

A base central reúne as duas tabelas do SIDRA. O mapa mostra 2006–2024, marca a quebra metodológica em 2022 e alerta quando uma comparação seleciona anos de séries distintas.

## 1. Dependências e fonte

A base central vem de datazoom.amazonia::load_cempre(), que consulta o SIDRA/IBGE. Atualize o pacote antes de construir a base:

    remotes::install_github("datazoompuc/datazoom.amazonia")

A versão instalada precisa trazer o manifest 2006–2024 e o roteamento da tabela 6449 para 2006–2021 e da 9418 para 2022 em diante. O INPC vem da API de agregados do IBGE, tabela 1736, variável 2289.

Para construir a base, o script usa datazoom.amazonia, dplyr, tidyr, tibble e sidrar. O sidrar é usado para recuperar a simbologia de zeros perdida na leitura numérica do pacote interno. O script do INPC usa dplyr e jsonlite. Para exportar, também usa sf e jsonlite. O pacote sf depende de GDAL, GEOS e PROJ.

Execute todos os comandos da raiz do repositório.

## 2. Atualizar a base central

    Rscript data-raw/cempre.R
    Rscript data-raw/inpc.R

O script lê os anos de available_time no manifest, sem presumir que sejam contínuos. Consulta os totais estaduais de cada ano e compara linha a linha com a base salva. Se não houver diferença estadual, evita baixar novamente toda a base municipal. Revisões municipais que preservem os totais estaduais exigem forcar_atualizacao <- TRUE. As células ausentes passam pela conferência de símbolos do SIDRA.

As consultas têm até três tentativas em falhas de conexão. Os resultados ficam em cache temporário durante a sessão e passam por validações antes de serem reutilizados. O script preserva NA e zeros, verifica os totais municipais contra os estaduais e não substitui data/cempre.rds se alguma conferência falhar. Também pode construir a base do zero.

A base data/cempre.rds contém linhas de estado e município, indicadores e o código da tabela SIDRA. A coluna tabela identifica a quebra de 2022. A base data/inpc.rds contém os números-índice mensais usados para corrigir salários.

## 3. Exportar os dados do mapa

Depois de conferir a base:

    Rscript web/_export/export_cempre_mapa.R

O exportador lê data/cempre.rds, seleciona nível municipio, converte salários e PIB de mil reais para reais, junta população e PIB como denominadores e calcula fatores anuais pelo INPC. O período é derivado da base central e validado para não conter lacunas.

Outras entradas do exportador:

| Entrada | Uso |
|---|---|
| data/cempre.rds | Indicadores municipais e tabela SIDRA de cada ano |
| data/population.rds | Denominador de população |
| data/pibmunic.rds | Denominador de PIB |
| data/inpc.rds | INPC mensal usado para corrigir salários |
| global/munic_shapefile.rds | Geometrias municipais |
| global/states_boundary.rds | Limites estaduais |
| global/legal_amazon_boundary.rds | Contorno da Amazônia Legal |
| datazoom.amazonia::municipalities | Nomes, UFs e recorte geográfico |

Escreve em web/map_dz_munic_cempre/data/: attributes.json, dictionary.json, municipalities.geojson, states_boundary.geojson e legal_amazon_boundary.geojson. O JavaScript lê os atributos e a geometria, sem acessar o RDS. A coluna populacao_interpolada identifica estimativas.

Na versão atual das fontes não há população municipal para 2023 nem PIB municipal para 2024. O exportador estima a população de 2023 pela média geométrica de 2022 e 2024. O app identifica a estimativa na medida por habitante. O PIB de 2024 e as demais ausências permanecem ausentes. A base original de população não é alterada e NA não é convertido em zero.

Os arquivos são preparados e validados antes de substituir a pasta de produção. A área temporária e o backup ficam fora de web/, para não serem incluídos no site se uma execução for interrompida.

### A paleta não é regerada aqui

web/_export/build_sequential_ramp.mjs gera a escala de 9 cores usada pelo mapa e que está fixa em app.js (PALETTE_CONTINUOUS). Não precisa executar esse script ao atualizar os dados. Só o use se decidir mudar a paleta; valide o resultado conforme as instruções no cabeçalho do script.

## 4. Conferência local

Abra o app por servidor HTTP:

    cd web/map_dz_munic_cempre
    python3 -m http.server 8000

Acesse http://localhost:8000. Confira as legendas de valores nominais/reais, o slider de 2006 a 2024, a marca de 2022, os avisos de denominador ausente, o padrão visual de NA, a comparação de anos e o botão de salvar imagem.

A sonda de interface pode ser executada da raiz:

    python3 web/_export/smoke_web.py web/

Ela cobre os anos inicial, intermediário e final atualmente exportados.

## 5. Publicação

Abra uma PR para a main. A main é protegida e requer revisão. Depois do merge, o workflow .github/workflows/deploy-pages.yml publica automaticamente as mudanças de web/ no GitHub Pages.

O workflow copia web/ sem web/_export/:

    web/map_dz_munic_cempre/  é publicado
    web/shared/               é publicado
    web/_export/              não é publicado; contém scripts e runbooks

O web-check.yml valida arquivos e a sonda antes do merge. Não faça push direto para main.

Para acompanhar a publicação, abra Actions e procure Deploy web apps to GitHub Pages. Normalmente leva de um a três minutos.

## 6. Armadilhas conhecidas

**O site não mudou depois do deploy.** O CDN pode manter index.html, app.js e style.css em cache por cerca de 10 minutos. Faça um reload forçado (Ctrl+Shift+R ou Cmd+Shift+R) e aguarde alguns minutos.

**O mapa aparece sem cor.** Verifique se attributes.json foi exportado e commitado.

**Não foi possível carregar os dados.** Verifique os arquivos de data/ e o console do navegador para identificar eventuais respostas 404.

**Leaflet vem de CDN.** O app carrega Leaflet de unpkg.com. Se o CDN estiver indisponível, o mapa não abre; não há fallback local hoje.

## 7. O que alimenta o quê

| Fonte | Saída |
|---|---|
| data/cempre.rds, nível municipio | attributes.json e dictionary.json |
| data/inpc.rds | Fatores anuais para salários reais no dictionary.json |
| global/munic_shapefile.rds | municipalities.geojson |
| global/states_boundary.rds | states_boundary.geojson |
| global/legal_amazon_boundary.rds | legal_amazon_boundary.geojson |
| data/cempre_municipality_dza.rds | Projeção da base central para consumidores legados; não alimenta o mapa web |

A geometria é reexportada junto com os atributos, embora quase não mude. A área temporária e o backup são criados na raiz do repositório, fora de web/, e limpos ao final da execução.
