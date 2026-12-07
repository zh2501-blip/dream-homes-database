# Dream Homes Market Intelligence Database

APAN 5310 final project, Team 2. We built a PostgreSQL database that helps Dream Homes decide which housing markets and brokerage partners to prioritize. The full explanation is in our project report.

**Data:** [USA Real Estate Dataset (Kaggle)](https://www.kaggle.com/datasets/ahmedshahriarsakib/usa-real-estate-dataset) and the [Census 2020 ZCTA to County file](https://www2.census.gov/geo/docs/maps-data/data/rel2020/zcta520/tab20_zcta520_county20_natl.txt). Both are too large to include here.

**Run order:**
1. `dream_homes_listings_schema.sql` (in pgAdmin)
2. `clean_data.ipynb`
3. `load_data.ipynb`
4. `add_counties.ipynb`
5. `access_roles.sql`
6. `analytical_procedures.sql`

To demo new data, run `hold_back_may.sql`, then `load_new_data.ipynb`.
