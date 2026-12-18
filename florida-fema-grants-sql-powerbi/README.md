# Where Does Florida's FEMA Money Go?

I built this project to see where federal disaster money goes in Florida and how it has changed over time. I used public FEMA grant data from USAspending.gov for fiscal years 2019 to 2025, cleaned and organized it in SQL Server, and built a three page Power BI report on top of it. I picked it because I wanted to work with a real public dataset and answer a simple question: where does the money go, and how does it change over time? It also connects to the grant budgeting and documentation I worked on during my internship at SAMU.

**Question:** Where does FEMA grant money in Florida go, and how has it changed over time?

## Dashboard

| Page | What it shows |
|---|---|
| Overview | Net FEMA grant dollars by fiscal year and disaster type, with a fiscal year slicer |
| Where the Money Goes | Top 10 counties and recipient types for local subaward dollars |
| Trends | Monthly obligations with a 12 month forecast |

![Overview](screenshots/01_overview.png)
![Where the Money Goes](screenshots/02_where_the_money_goes.png)
![Trends](screenshots/03_trends.png)

The full report is in `powerbi/FemaProject.pbix`. Open it in Power BI Desktop to use the slicers and click through the charts.

## Key findings

- FEMA obligated about **$16.1 billion** in net grant dollars in Florida from FY2019 to FY2025.
- Spending follows events. FY2022 was the lowest year at roughly $1.2 billion, and FY2025 was the highest at roughly $3.9 billion.
- COVID-19 is the largest single disaster in the data at about **$4.3 billion**, more than any hurricane. Hurricane Ian ($2.7 billion), Irma ($2.6 billion), and Michael ($2.3 billion) follow. COVID-19 made up about $1.9 billion of FY2021. Hurricanes drive most other years, except FY2022, when COVID-19 spending was larger than hurricane spending.
- October 2024 was the biggest month at about $1.85 billion. About $1.05 billion of that was for Hurricanes Helene and Milton, and about $0.66 billion was COVID-19 grants.
- Of about $6.8 billion in local subaward dollars, **local governments received $4.3 billion**, hospitals $1.3 billion, and state government agencies $545 million.
- The top counties by local subaward dollars are Miami-Dade ($1,068M), Seminole ($817M), Lee ($751M), Leon ($522M), and Broward ($343M). About 93% of Seminole's total ($762M) went to a single hospital system, Adventist Health System.

## Data

All data comes from the [USAspending.gov](https://www.usaspending.gov) award data download.

| Source | Contents | Rows |
|---|---|---|
| Prime transactions, FY2019 to FY2025 | Direct FEMA awards, mostly to the State of Florida (116 columns) | 32,944 |
| Subawards, FY2019 to FY2025 | Money the state passed on to local recipients (113 columns) | 7,288 |
| Census ZCTA to county relationship file | Maps each zip code to a Florida county | 1,013 Florida zips |

The federal fiscal year runs from October to September.

## Tools

- SQL Server (Express) and SQL Server Management Studio
- Power BI Desktop
- Census Bureau ZIP Code Tabulation Area to county file

## How it works

1. **Staging.** The raw CSV files load into staging tables where every column is text, so nothing fails on import (`02_load_staging.sql`).
2. **Cleaning and modeling.** SQL scripts create typed tables, flag special cases, and build clean views (`03_clean_and_model.sql`).
3. **County mapping.** Each subaward recipient zip code is mapped to a Florida county using the largest land area overlap (`04_zip_to_county.sql`).
4. **Reporting.** Power BI imports from the views `vw_prime_disaster` and `vw_subaward_local`.

### Data cleaning decisions

| Decision | Reason |
|---|---|
| Kept only FEMA awards in the prime data | The download included other agencies |
| Flagged one large detention support grant and left it out of the disaster views | It is not disaster relief and would distort the trend (about $608 million in FY2025) |
| Kept negative amounts | They are deobligations, where FEMA takes money back, and they are part of net spending (4,287 transactions, about negative $1.09 billion) |
| Removed repeat subaward reports, keeping the latest | The same subaward is often reported more than once (177 rows) |
| Excluded subawards where the state emergency agency is the recipient | It is a pass through to itself, not a local recipient (99 rows) |
| Excluded subawards with a non Florida prime awardee | Outside the scope of the project (88 rows) |
| Read the disaster number from the award ID prefix | Awards carry the declaration number, for example 4337DR |

Some subaward rows match more than one rule, so the cleaned subaward table has 6,927 rows, not 7,288 minus the three counts above.

### Disaster mapping

The declaration numbers and names below were checked against FEMA's disaster declaration pages.

| Declaration | Disaster |
|---|---|
| 4337 | Hurricane Irma |
| 4399 | Hurricane Michael |
| 4486 | COVID-19 pandemic |
| 4673 | Hurricane Ian |
| 4734 | Hurricane Idalia |
| 4828 | Hurricane Helene |
| 4834 | Hurricane Milton |

Any other declaration is grouped as "Other disaster", and awards with no declaration are grouped as "Other program".

## What I learned

- **Load first, clean second.** Putting everything into staging tables as text meant the load never failed on a bad value. I could find the problems with queries instead of fixing files by hand. It changed how I approach a new dataset: look at what is actually in it before deciding what to fix.
- **Small things break a load.** A hidden file extension (`.csv.csv`) and a row terminator setting each stopped my import with confusing errors, and I had to track them down one at a time.
- **Cleaning choices change the answer.** Repeat subaward reports, rows where the state paid itself, and negative amounts all moved the totals. I had to decide what to keep and write down why.
- **Check what a field really means.** I found a $608 million detention support grant in the data that is not disaster relief, and I learned that the county in the data is the recipient's address, not where the work happened.
- **A forecast needs the right data.** Disaster spending depends on when storms hit, so the forecast's wide band is the honest result. I kept it as a demonstration of the method.
- **Presentation matters.** Layout, title sizes, and empty space changed how readable each page was. It took several passes to make the three pages look consistent.
- **Next time.** I would try to find where the work actually happened, not just where the recipient is located, so the county view is more accurate.

## Limitations

- **County is the recipient's mailing address, not where the work happened.** A county can rank high because a large recipient is headquartered there, even if the work happened elsewhere.
- **Subawards and prime awards do not line up.** They are reported separately and on different dates. Local subawards equal about 43% of prime dollars overall, but only about 5% in FY2020 and FY2021 and about 100% in FY2024. The county and recipient charts show what was reported as subawards, not all spending.
- **21 subaward rows (about $8.7 million) could not be mapped to a Florida county,** because their zip codes are not in the Census file or are outside Florida.
- **A few large awards drive the recipient type chart.** The top five hospital recipients account for about 91% of the $1.3 billion hospital total.
- **The forecast is a demonstration.** Spending depends on when disasters happen, so the confidence band is wide and goes below zero. The forecast also repeats the fall spike from past hurricane seasons.
- **Totals leave out the detention support grant.** Including it would add about $608 million to FY2025.
- **The state emergency management agency receives about 96% of prime dollars.** The prime data shows money going to the state, and the subaward data shows where it goes next.

## Repository contents

```
sql/
  00_create_database.sql
  01_create_staging_tables.sql
  02_load_staging.sql
  03_clean_and_model.sql
  04_zip_to_county.sql
powerbi/
  FemaProject.pbix
screenshots/
  01_overview.png
  02_where_the_money_goes.png
  03_trends.png
README.md
```

## Running it yourself

1. Download the prime transaction and subaward files for each fiscal year from USAspending.gov, and the Census ZCTA to county file.
2. Save them in `C:\FemaData\` as `prime_fyYYYY.csv`, `sub_fyYYYY.csv`, and `tab20_zcta520_county20_natl.txt`.
3. Run the scripts in the `sql` folder in order, starting with `00_create_database.sql`.
4. Open `FemaProject.pbix` and point the data source at your SQL Server instance.

## Acknowledgments

I used an AI assistant (Claude) to help write and troubleshoot the SQL and plan the report. I ran the scripts, checked the results, and built the Power BI report myself.

## Author

Carlo Guasch, Management Information Systems, Florida State University.
