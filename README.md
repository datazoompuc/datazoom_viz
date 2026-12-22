
<!-- README.md is generated from README.Rmd. Please edit that file -->

# datazoom_viz



The datazoom_viz repository holds the visualizations that fuel the
https://datazoomamazonia.com.br/ website. It contains **two kinds of app**:

- **Shiny apps in R** (`apps/`, `scripts/`), deployed to shinyapps.io. This is
  still most of the repository.
- **static apps in JavaScript** (`web/`), with no build step and no server,
  published to GitHub Pages. The data they read is pre-exported from the same
  `.rds` bases by the R scripts in `web/_export/`. This is where the migration
  is heading; two apps live there today.

The two have different flows, different deployment and separate documentation,
so check which one you are working on before following any instruction below.

All the apps are listed in this sheet. (https://docs.google.com/spreadsheets/d/1oSR_vybaRs9JEy8NC7MuBFfOlE6mA2Mxf_Ugm4E_HgA/edit?usp=sharing). It shows if there are any issues related to the app, if it is updated, translated, published and working well. 

## Documentation

The repository knowledge base lives in the [`.claude/skills/datazoom_viz/`](.claude/skills/datazoom_viz/) Claude skill:

- [SKILL.md](.claude/skills/datazoom_viz/SKILL.md) — full repository reference (the two worlds, structure, app flow, UI standard, config files, deploy, GitHub Actions, datasets).
- [Tutorial: Novo UI — Material Switch, Spinner e Lang Toggle](.claude/skills/datazoom_viz/tutorial_novo_ui.md)
- [troubleshooting.md](.claude/skills/datazoom_viz/troubleshooting.md) — known problems and their fixes.

For the **JavaScript apps**, the documentation lives next to the export scripts
in [`web/_export/`](web/_export/):

- [README.md](web/_export/README.md) — what each script does, and a map of the others.
- [ARQUITETURA.md](web/_export/ARQUITETURA.md) — the principles and the decisions, with the numbers behind them.
- [GUIA_base_long.md](web/_export/GUIA_base_long.md) — how a base in `data/` has to look before it can become JSON.
- [RUNBOOK_comex.md](web/_export/RUNBOOK_comex.md) and [RUNBOOK_cempre.md](web/_export/RUNBOOK_cempre.md) — step by step to update each app.

Preparing a base in `data/` for a new JavaScript app is the subject of its own
Claude skill, [`limpeza_bases`](.claude/skills/limpeza_bases/SKILL.md).

App updates are being monitored in this [sheet](https://docs.google.com/spreadsheets/d/1RqOPwqaO94Vxb1_Sfo8moB4tnXTqcIKHYk2YtjVpW2c/edit?gid=1651483482#gid=1651483482).

## Main Directories

 - "./apps": contains one entry-point `.R` file per app (`app_app_id.R`). Each file loads the libraries, defines file paths, sources the scripts from `./scripts/app_id/`, sets visualization parameters and launches the Shiny app.

  - "./scripts": contains .R scripts that generate the visualizations using the Shiny Apps technology. Each app has its own subdirectory (`scripts/app_id/`) with three files: `ui.R` (user interface), `server.R` (server logic) and `db_params.R` (data and parameter loading).

 - "./data": contains all the .rds databases and .csv files that are used in the generation of the visualizations. The files' names are organized in order to follow a pattern: xxxx.rds for the databases and xxxx_dic for the .csv dictionaries that correspond to the same database.
 
 - "./web": contains the static JavaScript apps, one folder per app, plus "./web/_export" with the R scripts that generate their JSON/GeoJSON from the bases in "./data" and the guides for that world, and "./web/shared" with the CSS, images and JS the apps have in common. Files under "./web/<app>/data" are generated: never edit them by hand.

 - "./data-raw": contains .R scripts that generates both the .rds databases and the .csv files that are recorded in the "./data" directory. In order to generate the databases, the scripts use the datazoom.amazonia R package, developed by the Datazoom team. Each .R script is responsible for generating the .rds and .csv files for specific geographic aggregation of the researches. Some datasets have their own README with the update steps: [COMEX](data-raw/README_comex_data.md), [MapBiomas](data-raw/README_mapbiomas_data.md), [PIB municipal](data-raw/README_pibmunic_data.md), [population](data-raw/README_population_data.md) and [exchange rate](data-raw/README_cambio_data.md).
 

## Directory Structure

```
datazoom_viz/
├── apps/
│   └── app_app_id.R          # entry-point: loads libs, sets params, runs shinyApp()
├── scripts/
│   └── app_id/
│       ├── ui.R              # user interface definition
│       ├── server.R          # server logic
│       └── db_params.R       # data loading and parameter helpers
├── data/
│   ├── dataset_id.rds        # processed datasets
│   └── dataset_id_dic.csv    # variable dictionaries
├── data-raw/
│   └── dataset_script.R      # scripts that build the datasets in data/
├── config/
│   ├── app_manifest.csv      # per-app dependency registry (auto-generated)
│   └── dataset_registry.csv  # dataset-to-script mapping (auto-generated)
├── global/
│   ├── dza_lumen.css         # shared stylesheet for the Shiny apps
│   └── *.rds                 # shapefiles (boundaries, municipalities)
└── web/                      # the static JavaScript apps
    ├── _export/              # R scripts that generate the JSON/GeoJSON, and the guides
    ├── shared/               # CSS, images and JS shared by the web apps
    └── app_name/
        ├── index.html
        ├── app.js
        ├── style.css
        └── data/             # generated by the export: do not edit by hand
```

## App Deployment

The first time you deploy from a machine, log in to rsconnect through **shinyapps.io** (`rsconnect::setAccountInfo()` with a token/secret from the shinyapps.io dashboard) — **not** through RStudio Cloud Connect. Login credentials are provided by the moderator on request.

To deploy a Shiny application, first load the deploy script:

```r
source("scripts/deploy_shiny_script.R")
```

Then call the deploy function with the desired `app_id`:

```r
deploy_shiny_script("app_id")
```
For example:

```r
deploy_shiny_script("ts_ibge_pnadc_atividades_ocupacoes")
```

If an error occurs, check the console log to identify missing dependencies or configuration issues.

```r
rsconnect::showLogs(appName = "app_app_id", account = "datazoom")
```

## Configuration Files

The `config/` directory contains two CSV files that support deployment and dataset tracking. Both are **auto-generated** — do not edit them manually.

- #### [`config/app_manifest.csv`](config/app_manifest.csv)

Generated by `scripts/generate_app_manifest.R` and kept up to date automatically via a [GitHub Actions workflow](.github/workflows/update-manifest-registry.yml). Each row represents one app and lists all its dependencies:

| Column | Description |
|---|---|
| `app_id` | Unique app identifier |
| `language_mode` | `pt` or `en` or `both` |
| `app_script` | Path to the entry-point in `apps/` |
| `ui_script` | Path to `ui.R` in `scripts/` |
| `server_script` | Path to `server.R` in `scripts/` |
| `param_script` | Path to `db_params.R` in `scripts/` |
| `css_file` | Path to the shared CSS file |
| `dictionary_files` | Path to the `.csv` dictionary in `data/` |
| `db_file` | Path to the `.rds` dataset in `data/` |
| `extra_files` | Any additional files required |

`deploy_shiny_script()` reads this manifest to automatically resolve all files that need to be bundled when deploying an app to shinyapps.io.

- #### [`config/dataset_registry.csv`](config/dataset_registry.csv)

Generated by `scripts/build_dataset_registry.R`, also kept up to date by the same [Actions workflow](.github/workflows/update-manifest-registry.yml). It maps every dataset in `data/` back to the script that builds it:

| Column | Description |
|---|---|
| `dataset_id` | Dataset name (without extension) |
| `db_file` | Path to the `.rds` file in `data/` |
| `build_script` | `data-raw/` script that generates it |
| `build_function` | R function called to produce the data |
| `source_package` | Package used (e.g. `datazoom.amazonia`) |
| `notes` | Optional notes |

This registry is derived from `app_manifest.csv`: once all app dependencies are known, the registry consolidates which `data-raw/` script is responsible for each dataset file used across the repository.

## Glossary

The files names were given according to the type of graphic that was used:

- `app_bar`: bar chart
- `app_bubble`: scatter plot
- `app_hist`: histogram
- `app_map` and `app_mapstatic`: map
- `app_rk`and `app_rkstatic`: ranking
- `app_sankey`: sankey graphic
- `app_tab`: table
- `app_ts`: curve graphic


**[1 - Environmental data](#environmental-data)**

<table>
<tr>
<td>

|                       |                                        |
|-----------------------|----------------------------------------|
| **[PRODES](#prodes)** | *Yearly deforestation*                 |
| **[MapBiomas](#mapbiomas)**       | *Land cover and land use*           |
| **[SEEG](#seeg)**                 | *Greenhouse gas emission estimates* |


</td>
</tr>
</table>

**[2 - Social data](#social-data)**

<table>
<tr>
<td>

|                               |                                                         |
|-------------------------------|---------------------------------------------------------|
| **[IPS](#ips)**               | *Amazon Social Progress Index*                          |
| **[DATASUS](#datasus)**       | *Causes of mortality and availability of hospital beds* |
| **[PNADC](#pnadc)**             | *Households socioeconomic status* |


</td>
</tr>
</table>

**[3 - Economic data](#economic-data)**

<table>
<tr>
<td>

|                             |                                 |
|-----------------------------|---------------------------------|
| **[COMEX](#comex)**         | *Brazilian international trade* |
| **[RAIS](#rais)**           | *Formal labor market*           |
| **[CEMPRE](#cempre)**       | *Central register of companies* |
| **[PPM](#ppm)**             | *Livestock farming*             |

</td>
<td>

|                         |                           |
|-------------------------|---------------------------|
| **[SIGMINE](#sigmine)** | *Mining*                  |
| **[ANEEL](#aneel)**     | *Energy development*      |
| **[EPE](#epe)**         | *Energy consumption*      |

</td>
</tr>
</table>

**[4 - Multiple data](#multiple-data)**

<table>
<tr>
<td>

|                                                                 |                                                                             |
|-----------------------------------------------------------------|-----------------------------------------------------------------------------|
| **[Non specified](#non-specified)** | *Land, energy, mortality etc* |

</table>

# Environmental Data

## PRODES

The PRODES project uses satellites to monitor deforestation in Brazil’s
Legal Amazon. The raw data reports total and incremental (year-by-year)
low-cut deforested area at the municipality level, going back to the
year 2000.

Data is collected based on the PRODES-year, which starts at August 1st
and ends on July 31st. Accordingly, 2018 deforestation data covers the
period from 01/08/2017 to 31/07/2018.

INPE’s most recent data is now published at
[TerraBrasilis](http://terrabrasilis.dpi.inpe.br/downloads/). We have
refrained from updating to this new source, as it only contains detailed
spatial data, rather than agregated, municipality-level data.

------------------------------------------------------------------------


**Files:**

  
- `app_map_dz_munic_prodes`: map of deforestation, hydrogaphy and forest data at the municipality level. (english version: `app_map_dz_munic_prodes_en`)
  
- `app_rkstatic_dz_munic`: ranking of deforestation champion states. (english version: `app_rkstatic_dz_munic_en`)



## MapBiomas

The MapBiomas project gathers data reporting the type of land covering
each year by area, that is, for example, the area used for a temporary
crop of soybeans. It also reports the transitions in land coverage
between years.

The data has yearly frequency and is available starting from the year
1989.

------------------------------------------------------------------------

**Files:**

- `app_hist_mapbiomas_bovinos`: histogram graphic about the distribution of municipalities according to cattle per hectares of grazing areas. (PT/EN toggle)

- `app_map_cattle`: map of heads of cattle and pasture area data. (english version: `app_map_cattle_en`)

- `app_map_mapbiomas_cover`: map of annual land use and land cover in brazil. (PT/EN toggle)

- `app_rk_mapbiomas_cobertura`: ranking of annual land use and cover, with toggles for state/municipality level and absolute (ha) / percentual of area. Single app with PT/EN lang toggle.

- `app_ts_mapbiomas_cobertura`: graphic of annual land use and cover. Single app with PT/EN lang toggle; it uses the same data as `app_rk_mapbiomas_cobertura`.

- `app_rk_mapbiomas_transicao`: ranking of transition/change of land cover and use through the years, at state and municipality level. (PT/EN toggle)

- `app_sankey_mapbiomas_transicao`: sankey graphic of transitions between land cover and use classes, at state and municipality level. (PT/EN toggle)

- `app_tab_mapbiomas_transicao_est`: table of transition/change of soil cover and use at state level through the years.

- `app_ts_mapbiomas_transicao`: graphic of transition/ change of land cover and use, at state and municipality level. (PT/EN toggle)

The land cover apps (`app_rk_mapbiomas_cobertura` and `app_ts_mapbiomas_cobertura`) read a single national long base, `data/mapbiomas_cobertura_base.rds`, built by `data-raw/mapbiomas_cobertura_base.R`. It has one row per year, municipality and land cover class.

How the base is built and updated is described in [`data-raw/README_mapbiomas_data.md`](data-raw/README_mapbiomas_data.md).


## SEEG

Loads estimates of emission of greenhouse gases of Brazilian cities and
states from SEEG. SEEG is the System of Estimates of Emissions and
Removals of Greenhouse Gases (SEEG), an initiative of the Observatório
do Clima, a network of institutions focused on climate change research
in Brazil.

The data provided in SEEG’s Collection 9 is a series covering the period
from 1970 to 2020, except for the Land Use Change Sector that has the
series from 1990 to 2020.

Using data collected from government entities, institutes, research
centers, NGOs and other institutions, the estimates are created using
the methodology of the Brazilian Inventory of Anthropic Emissions and
Removals of Greenhouse Gases, assembled by the Ministry of Science,
Technology and Innovation (MCTI), and the directives of
Intergovernmental Panel on Climate Change (IPCC)

Emissions are divided in five main sources: Agricultural and Cattle
Raising, Energy, Changes in Use of Land, Industrial Processes and
Residues. All greenhouse gases contained in the national inventory are
considered, encompassing CO2, CH4, N2O and the HFCs, with the conversion
to carbon equivalence (CO2e) also included, both in the metric of GWP
(Global Warming Potential) and GTP (Global Temperature Potential).


------------------------------------------------------------------------

**Files:**

- `app_ts_seeg_state_energy`: graphic of greenhouse gas emissions in the energy sector at state level. (english version: `app_ts_seeg_state_energy_en`)

- `app_ts_seeg_state_farming`: graphic of greenhouse gas emissions in farming at state level. (english version: `app_ts_seeg_state_farming_en`)

- `app_ts_seeg_state_industry`: graphic of greenhouse gas emissions in industry at state level. (english version: `app_ts_seeg_state_industry_en`)




# Social Data

## IPS

Loads information on the social and environmental performance of the
Legal Amazon.

Data from the Amazon Social Progress Index, an initiative from Imazon
with support from the Social Progress Imperative that measures the
social and environmental progress of its locations. Namely, the 772
municipalities in the Amazon region. Survey is done at the municipal
level and data is available in 2014 and 2018.

------------------------------------------------------------------------

**Files:**

- `app_mapstatic_ips`: map of compiled data from the Institute of Man and Environment of the Amazon (IMAZON). (english version: `app_mapstatic_ips_en`)





## DATASUS

DATASUS is the IT department of SUS – the Brazilian Unified Health
System. They provide data on health establishments, mortality, access to
health services and several health indicators nationwide. 

------------------------------------------------------------------------

**Files:**

- `app_map_saude_mortalidade`: health conditions at amazon: mortality at the municipal level. (english version: `app_map_saude_mortalidade_en`)

- `app_ts_saude_municipality`: health data at the municipal level. (english version: `app_ts_saude_municipality_en`)



## PNADC

PNAD was an annual research focused on brazilian households, which revealed general characteristics of the population, including education, work, habitation etc. It started at 1967 with a diferent periodicity and ended on 2016 with the divulgation of 2015's data. PNAD was replaced by PNADC (continuous pnad) with a new method that allows a better territorial coverage and delivers new data about the workforce every three months.



------------------------------------------------------------------------

**Files:**

- `app_rk_ibge_pnadc_atividades_ocupacoes`: ranking of economic activities and type of work occupation generated from the quarterly continuous pnad. (PT/EN toggle)

- `app_ts_ibge_pnadc_atividades_ocupacoes`: graphic of compiled data about economic activities and type of work occupation generated from the quarterly continuous pnad. (PT/EN toggle)

- `app_ts_ibge_pnadc_trabalho`: graphic of labor market. (PT/EN toggle)

**Automated update check:** A [workflow](.github/workflows/check-pnadc-updates.yml) runs every Monday at 09:00 (Brasília time). It executes `scripts/check_pnadc_updates.R`, which:

1. Reads `config/dataset_registry.csv` to identify all PNADC datasets (those built with a `load_pnadc` function).
2. Inspects each local `.rds` file to determine the latest year-quarter available.
3. Queries the IBGE FTP server to find the most recent quarter published remotely.
4. Compares both and assigns each dataset a status: `UP_TO_DATE`, `OUTDATED`, `RDS_MISSING`, `READ_ERROR`, etc.
5. Saves the full comparison to `reports/pnadc_update_status.csv` (also uploaded as a GitHub Actions artifact).

If any dataset has status `OUTDATED`, a Slack notification is sent via webhook listing the affected datasets and requesting that the data be rebuilt and the corresponding Shiny apps redeployed.



# Economic Data

## COMEX

The Comex dataset gathers data extracted from [Siscomex (Integrated
System of Foreign
Trade)](https://www.gov.br/produtividade-e-comercio-exterior/pt-br/assuntos/comercio-exterior/estatisticas/base-de-dados-bruta/),
which is a database containing information from all products that are
imported to or exported from Brazil. Using data reported from the
companies which are responsible for the process of transporting the
products, the system adheres to internationally standardized
nomenclatures, such as the Harmonized System and the Mercosul Common
Nomenclature (which pertains to members of the Mercosul organization).

The data has a monthly frequency and is available starting from the year
1989. From 1989 to 1996, a different system of nomenclatures was
adopted, but all conversions are available on a dictionary in the Comex
website
(<https://www.gov.br/produtividade-e-comercio-exterior/pt-br/assuntos/comercio-exterior/estatisticas/base-de-dados-bruta/>).
Systems of nomenclature vary in the degree of detail in terms of the
product involved, as well as other characteristics, such as unit and
granularity of location.

How the data is built and updated is described in [`data-raw/README_comex_data.md`](data-raw/README_comex_data.md). A [workflow](.github/workflows/check-comex-updates.yml) checks for COMEX updates.

------------------------------------------------------------------------

**Files:**

The eight Shiny apps that used to read this dataset were removed in
Nov/2026. Three were rebuilt as the static app in `web/comex_exp_municipio/`
(the original time series, the SH4 product ranking and the map, now its Mapa
view), and five were dropped from the site: the destination-country sankey,
the world-export-share ranking, the two destination-country time series and
the importing-countries ranking. The last three of those are covered by the
new app's Países orientation; the first two are tracked in
[#270](https://github.com/datazoompuc/datazoom_viz/issues/270).

They are still deployed on shinyapps.io until someone terminates them there.



## RAIS

The Relação Anual de Informações Sociais (RAIS) is an annual survey
conducted by the Brazilian Ministry of Labor and Employment. It covers
all formally registered establishments and employees in Brazil,
providing detailed information on the formal labor market, including
wages, employment levels, hiring and dismissal, and worker
characteristics such as education, age, sex, race and occupation.

The data has a yearly frequency and offers geographic breakdowns at the
national, regional, state and Legal Amazon levels.

------------------------------------------------------------------------

**Files:**

- `app_ts_rais`: graphic of compiled data on the Brazilian formal labor market, with breakdowns by economic sector, occupation, education, sex, age group and race/color at state level. (PT/EN toggle)

The RAIS microdata is confidential: the raw data and the variable dictionary are **not** in this repository. `data/rais_groups.rds` is an aggregated base (year x state x group).



## CEMPRE

Employment, salary and firm data from IBGE’s [Cadastro Central de
Empresas (CEMPRE)](https://sidra.ibge.gov.br/pesquisa/cempre/tabelas).
Loads information on companies and other organizations and their
respective formally constituted local units, registered with the CNPJ -
National Register of Legal Entities. Data is available from 2006 to 2024.
The series changes methodology in 2022; comparisons across that break require caution.

------------------------------------------------------------------------

**Files:**

- [CEMPRE municipality map](https://datazoompuc.github.io/datazoom_viz/map_dz_munic_cempre/)



## PPM

Data on livestock inventories (e.g:cattle, pigs and hogs) in Brazilian
Municipalities, as well as amount and value of animal products
(e.g:output of milk, hen eggs, quail eggs, honey).

The periodicity of the survey is annual. The geographic coverage is
national, with results released for Brazil, Major Regions, Federation
Units, Mesoregions, Microregions and Municipalities.

The data available has a yearly frequency and is available from 1974 to
the present. More information can be found in [this
link](https://www.ibge.gov.br/en/statistics/economic/agriculture-forestry-and-fishing/17353-municipal-livestock-production.html?=&t=o-que-e).

------------------------------------------------------------------------

**Files:**

- `app_map_dz_munic_ppm`: map of data compiled at the municipality level. (english version: `app_map_dz_munic_ppm_en`)

- `app_map_dz_state`: map of data compiled at the state level. (english version: `app_map_dz_state_en`)

- `app_ts_dz_state`: graphic of economic output by state. (english version: `app_ts_dz_state_en`)


  

## SIGMINE

Loads information the mines being explored legally in Brazil, including
their location, status, product being mined and area in square meters
etc. Survey is done at municipal and state level. The National Mining
Agency (ANM) is responsible for this survey.

------------------------------------------------------------------------

**Files:**

- `app_rk_sigmine_munic`: ranking of transition/ change of cover and use of land at municipality level. (english version: `app_rk_sigmine_munic_en`)

- `app_ts_sigmine_munic`: graphic of transition/ change in coverage and soil use at municipality level. (english version: `app_ts_sigmine_munic_en`)



## ANEEL

Loads data from the National Electrical Energy Agency (ANEEL), a
Brazilian independent federal agency linked to the Ministry of Mines and
Energy (MME). ANEEL works to provide favorable conditions for the
Electrical Energy Market to develop with balance and for the benefit of
society.

------------------------------------------------------------------------

**Files:**

- `app_rk_energia_geracao_distribuida`: ranking of states with the greatest installed energy power in the legal amazon. (english version: `app_rk_energia_geracao_distribuida_en`)

- `app_ts_aneel_geracao_distribuida`: graphic of data compiled at state level. (english version: `app_ts_aneel_geracao_distribuida_en`)




## EPE

Loads data from the Energy Research Company (EPE), a Brazilian public
company that works closely with the Brazilian Ministry of Mines and
Energy (MME) and other agencies to ensure the sustainable development of
Brazil’s energy infrastructure. EPE’s duty on that mission is to support
MME with quality research and studies in order to aid Brazil’s energy
infrastructure planning.

------------------------------------------------------------------------

**Files:**

- `app_ts_energia_amz_exporta`: graphic of energy data on proportion of energy production, consumption and consumers at state level. (english version: `app_ts_energia_amz_exporta_en`)
  




# Multiple data

## Non specified

**Files:**

- `app_bar_dz_varias_amazonias`: graphic of diference between multiple amazons in more recent indicators. (english version: `app_bar_dz_varias_amazonias_en`)

- `app_bubble_dz_munic`: graphic of compilation of data at the municipality level. (english version: `app_bubble_dz_munic_en`)

- `app_bubble_dz_munic_saude`: graphic of compilation of data at the municipality level. (english version: `app_bubble_dz_munic_saude_en`)

- `app_mapstatic_dz_munic`: graphic of compilation of data at the municipality level. (english version: `app_mapstatic_dz_munic_en`)

- `app_ts_dz_munic`: graphic of compilation of data at the municipality level. (english version: `app_ts_dz_munic_en`)

- `app_ts_sistemas_isolados`: graphic of data from isolated sistems of energy. (PT/EN toggle)

- `app_abya_yala`: app on indigenous lands (data: `data/abya_yala_terras_indigenas.rds`), with its own stylesheet. Portuguese only.

  

## Credits

DataZoom is developed by a team at Pontifícia Universidade Católica do
Rio de Janeiro (PUC-Rio), Department of Economics. Our official website
is at: <https://www.econ.puc-rio.br/datazoom/>.

To cite package `datazoom_viz` in publications use:

> Data Zoom (2023). Data Zoom: Simplifying Access To Brazilian
> Microdata.  
> <https://www.econ.puc-rio.br/datazoom/english/index.html>

A BibTeX entry for LaTeX users is:

    @Unpublished{DataZoom2023,
        author = {Data Zoom},
        title = {Data Zoom: Simplifying Access To Brazilian Microdata},
        url = {https://www.econ.puc-rio.br/datazoom/english/index.html},
        year = {2023},
    }
