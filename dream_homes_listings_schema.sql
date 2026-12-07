-- =====================================================================
-- Dream Homes: Listings Platform Database Schema (PostgreSQL)
-- 15 tables in 3NF
-- =====================================================================


-- =====================================================================
-- 1. LOCATION
-- =====================================================================

-- We store the four U.S. Census regions.
CREATE TABLE regions (
    region_id    SERIAL,
    region_name  VARCHAR(20) NOT NULL UNIQUE,
    PRIMARY KEY (region_id)
);

-- We store the nine U.S. Census divisions. Each division belongs to one region.
CREATE TABLE divisions (
    division_id    SERIAL,
    region_id      INTEGER     NOT NULL,
    division_name  VARCHAR(40) NOT NULL UNIQUE,
    FOREIGN KEY (region_id) REFERENCES regions (region_id),
    PRIMARY KEY (division_id)
);

-- We store each state value from the source file once. We allow a null
-- division_id because territories such as Puerto Rico and Guam have no
-- Census division. We label values that are not U.S. states or territories
-- (one row lists "New Brunswick") as 'unrecognized'.
CREATE TABLE states (
    state_id     SERIAL,
    state_name   VARCHAR(40) NOT NULL UNIQUE,
    state_type   VARCHAR(12) NOT NULL
        CHECK (state_type IN ('state', 'district', 'territory', 'unrecognized')),
    division_id  INTEGER,
    CHECK (state_type <> 'state' OR division_id IS NOT NULL),
    FOREIGN KEY (division_id) REFERENCES divisions (division_id),
    PRIMARY KEY (state_id)
);

-- We store each county once and identify it by its five-digit FIPS code.
CREATE TABLE counties (
    county_id    SERIAL,
    county_fips  CHAR(5)     NOT NULL UNIQUE,
    county_name  VARCHAR(80) NOT NULL,
    state_id     INTEGER     NOT NULL,
    FOREIGN KEY (state_id) REFERENCES states (state_id),
    PRIMARY KEY (county_id)
);

-- We store each city once per state, since different states can share a
-- city name.
CREATE TABLE cities (
    city_id    SERIAL,
    city_name  VARCHAR(80) NOT NULL,
    state_id   INTEGER     NOT NULL,
    UNIQUE (city_name, state_id),
    FOREIGN KEY (state_id) REFERENCES states (state_id),
    PRIMARY KEY (city_id)
);

-- We store zip codes as five characters so codes that start with zero
-- (for example, in Connecticut and New Jersey) keep their leading zero.
CREATE TABLE zip_codes (
    zip_code  CHAR(5) NOT NULL CHECK (zip_code ~ '^[0-9]{5}$'),
    PRIMARY KEY (zip_code)
);

-- We store each city and zip code pair once, since one zip code can cover
-- several cities and one city can have several zip codes.
CREATE TABLE city_zip_codes (
    city_id   INTEGER NOT NULL,
    zip_code  CHAR(5) NOT NULL,
    FOREIGN KEY (city_id)  REFERENCES cities (city_id)      ON DELETE CASCADE,
    FOREIGN KEY (zip_code) REFERENCES zip_codes (zip_code)  ON DELETE CASCADE,
    PRIMARY KEY (city_id, zip_code)
);

-- We store each zip code and county pair once, since one zip code can
-- cross county lines. We use area_ratio for the share of the zip code's
-- land area in each county, from the U.S. Census Bureau 2020 ZCTA to
-- County Relationship File (loaded by add_counties.ipynb).
CREATE TABLE zip_counties (
    zip_code           CHAR(5)      NOT NULL,
    county_id          INTEGER      NOT NULL,
    area_ratio         NUMERIC(7,6) NOT NULL CHECK (area_ratio BETWEEN 0 AND 1),
    FOREIGN KEY (zip_code)  REFERENCES zip_codes (zip_code)  ON DELETE CASCADE,
    FOREIGN KEY (county_id) REFERENCES counties (county_id)  ON DELETE CASCADE,
    PRIMARY KEY (zip_code, county_id)
);


-- =====================================================================
-- 2. CALENDAR
-- =====================================================================

-- We store each sale date once with its year, quarter, and month. We use
-- this table to group sales by month without repeating those values on
-- every sale.
CREATE TABLE calendar_dates (
    calendar_date  DATE        NOT NULL,
    year           SMALLINT    NOT NULL,
    quarter        SMALLINT    NOT NULL CHECK (quarter BETWEEN 1 AND 4),
    month          SMALLINT    NOT NULL CHECK (month BETWEEN 1 AND 12),
    month_name     VARCHAR(9)  NOT NULL,
    PRIMARY KEY (calendar_date)
);


-- =====================================================================
-- 3. BROKERAGES AND HOMES
-- =====================================================================

-- We use the brokerage ID from the source file as the primary key, since
-- Dream Homes receives this ID from each partner.
CREATE TABLE brokerages (
    brokerage_id  INTEGER NOT NULL,
    PRIMARY KEY (brokerage_id)
);

-- We store each home once and identify it by its street and zip code. We
-- keep bedrooms, bathrooms, and size here because they describe the home,
-- and a home can have several listings. We require the city and zip code
-- to match a pair in city_zip_codes.
CREATE TABLE properties (
    property_id      SERIAL,
    street_code      INTEGER      NOT NULL,
    city_id          INTEGER      NOT NULL,
    zip_code         CHAR(5)      NOT NULL,
    bedrooms         SMALLINT     CHECK (bedrooms >= 0),
    bathrooms        SMALLINT     CHECK (bathrooms >= 0),
    house_size_sqft  INTEGER      CHECK (house_size_sqft > 0),
    lot_size_acres   NUMERIC(12,4) CHECK (lot_size_acres >= 0),
    UNIQUE (street_code, zip_code),
    FOREIGN KEY (city_id, zip_code) REFERENCES city_zip_codes (city_id, zip_code),
    PRIMARY KEY (property_id)
);


-- =====================================================================
-- 4. LISTINGS AND SALES
-- =====================================================================

-- We store the three listing statuses in the source file.
CREATE TABLE listing_statuses (
    status_id    SERIAL,
    status_code  VARCHAR(20)  NOT NULL UNIQUE,
    description  VARCHAR(100) NOT NULL,
    PRIMARY KEY (status_id)
);

-- We store one listing per row of the source file. We allow a null
-- brokerage_id and price because some source rows leave them blank. We
-- keep suspicious prices and flag them in a view instead of deleting them.
CREATE TABLE listings (
    listing_id    SERIAL,
    property_id   INTEGER       NOT NULL,
    brokerage_id  INTEGER,
    status_id     INTEGER       NOT NULL,
    price         NUMERIC(14,2) CHECK (price >= 0),
    FOREIGN KEY (property_id)  REFERENCES properties (property_id)     ON DELETE CASCADE,
    FOREIGN KEY (brokerage_id) REFERENCES brokerages (brokerage_id),
    FOREIGN KEY (status_id)    REFERENCES listing_statuses (status_id),
    PRIMARY KEY (listing_id)
);

-- We store one sale per sold listing. We leave out price and property_id
-- because both are already on the listing.
CREATE TABLE sales (
    listing_id  INTEGER NOT NULL,
    sale_date   DATE    NOT NULL,
    FOREIGN KEY (listing_id) REFERENCES listings (listing_id)          ON DELETE CASCADE,
    FOREIGN KEY (sale_date)  REFERENCES calendar_dates (calendar_date),
    PRIMARY KEY (listing_id)
);

-- We store earlier sales from the "last sold" date on listings that are not
-- sold. We record only the date, since the source file has no price for
-- these sales.
CREATE TABLE prior_sales (
    property_id  INTEGER NOT NULL,
    sale_date    DATE    NOT NULL,
    FOREIGN KEY (property_id) REFERENCES properties (property_id)      ON DELETE CASCADE,
    FOREIGN KEY (sale_date)   REFERENCES calendar_dates (calendar_date),
    PRIMARY KEY (property_id, sale_date)
);


-- =====================================================================
-- 5. TRIGGERS
-- =====================================================================

-- 5.1 We reject a sale unless its listing has the status 'sold'.
CREATE OR REPLACE FUNCTION check_sale_listing()
RETURNS TRIGGER AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM listings l
        JOIN listing_statuses s ON l.status_id = s.status_id
        WHERE l.listing_id = NEW.listing_id
          AND s.status_code = 'sold'
    ) THEN
        RAISE EXCEPTION 'Listing % is not a sold listing', NEW.listing_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_check_sale_listing
BEFORE INSERT OR UPDATE ON sales
FOR EACH ROW EXECUTE FUNCTION check_sale_listing();


-- 5.2 We stop a listing with a recorded sale from changing its status
--     away from 'sold'.
CREATE OR REPLACE FUNCTION protect_sold_listing()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.status_id <> OLD.status_id
       AND EXISTS (SELECT 1 FROM sales WHERE listing_id = OLD.listing_id) THEN
        RAISE EXCEPTION 'Listing % has a recorded sale and must stay sold',
            OLD.listing_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_protect_sold_listing
BEFORE UPDATE OF status_id ON listings
FOR EACH ROW EXECUTE FUNCTION protect_sold_listing();


-- 5.3 We reject a prior sale if the same home already has a sale on that
--     date in the sales table, so we store each sale only once.
CREATE OR REPLACE FUNCTION check_prior_sale()
RETURNS TRIGGER AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM sales s
        JOIN listings l ON s.listing_id = l.listing_id
        WHERE l.property_id = NEW.property_id
          AND s.sale_date = NEW.sale_date
    ) THEN
        RAISE EXCEPTION 'Property % already has a recorded sale on %',
            NEW.property_id, NEW.sale_date;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_check_prior_sale
BEFORE INSERT OR UPDATE ON prior_sales
FOR EACH ROW EXECUTE FUNCTION check_prior_sale();


-- =====================================================================
-- 6. VIEWS
-- =====================================================================

-- 6.1 We flag suspicious listings in a view instead of a flag column,
--     since a flag column would depend on price and home details and
--     break 3NF. We leave these listings out of the business views below.
CREATE VIEW v_suspicious_listings AS
SELECT l.listing_id,
       CASE
           WHEN l.price IS NULL            THEN 'missing price'
           WHEN l.price > 100000000        THEN 'price over $100 million'
           WHEN l.price <= 1000            THEN 'price of $1,000 or less'
           WHEN p.bedrooms > 20            THEN 'more than 20 bedrooms'
           WHEN p.bathrooms > 20           THEN 'more than 20 bathrooms'
           WHEN p.house_size_sqft > 50000  THEN 'house over 50,000 sq ft'
       END AS reason
FROM listings l
JOIN properties p ON l.property_id = p.property_id
WHERE l.price IS NULL
   OR l.price > 100000000
   OR l.price <= 1000
   OR p.bedrooms > 20
   OR p.bathrooms > 20
   OR p.house_size_sqft > 50000;


-- 6.2 We summarize each county with homes sold, median sale price, median
--     price per square foot, homes for sale, and new construction listings.
--     We assign a zip code that crosses county lines to the county with
--     most of its land.
CREATE VIEW v_market_summary AS
WITH zip_main_county AS (
    SELECT zip_code, county_id
    FROM (
        SELECT zip_code, county_id,
               ROW_NUMBER() OVER (PARTITION BY zip_code
                                  ORDER BY area_ratio DESC) AS rn
        FROM zip_counties
    ) ranked
    WHERE rn = 1
),
clean_listings AS (
    SELECT l.listing_id, l.price, s.status_code, p.house_size_sqft, z.county_id
    FROM listings l
    JOIN listing_statuses s  ON l.status_id = s.status_id
    JOIN properties p        ON l.property_id = p.property_id
    JOIN zip_main_county z   ON p.zip_code = z.zip_code
    WHERE l.listing_id NOT IN (SELECT listing_id FROM v_suspicious_listings)
)
SELECT c.county_id,
       c.county_name,
       st.state_name,
       SUM(CASE WHEN cl.status_code = 'sold' THEN 1 ELSE 0 END)           AS homes_sold,
       PERCENTILE_CONT(0.5) WITHIN GROUP (
           ORDER BY CASE WHEN cl.status_code = 'sold' THEN cl.price END)  AS median_sale_price,
       PERCENTILE_CONT(0.5) WITHIN GROUP (
           ORDER BY CASE WHEN cl.status_code = 'sold'
                         THEN cl.price / cl.house_size_sqft END)          AS median_sold_price_per_sqft,
       SUM(CASE WHEN cl.status_code = 'for_sale' THEN 1 ELSE 0 END)       AS homes_for_sale,
       SUM(CASE WHEN cl.status_code = 'ready_to_build' THEN 1 ELSE 0 END) AS new_construction_listings
FROM clean_listings cl
JOIN counties c ON cl.county_id = c.county_id
JOIN states st  ON c.state_id = st.state_id
GROUP BY c.county_id, c.county_name, st.state_name;


-- 6.3 We count homes sold and find the median sale price by state and
--     month.
CREATE VIEW v_market_monthly AS
SELECT st.state_name,
       cd.year,
       cd.month,
       cd.month_name,
       COUNT(*)                                            AS homes_sold,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY l.price) AS median_sale_price
FROM sales sa
JOIN calendar_dates cd ON sa.sale_date = cd.calendar_date
JOIN listings l        ON sa.listing_id = l.listing_id
JOIN properties p      ON l.property_id = p.property_id
JOIN cities c          ON p.city_id = c.city_id
JOIN states st         ON c.state_id = st.state_id
WHERE l.listing_id NOT IN (SELECT listing_id FROM v_suspicious_listings)
GROUP BY st.state_name, cd.year, cd.month, cd.month_name;


-- 6.4 We count each brokerage's listings and sales in each state, its
--     share of the state's listings, and its rank in the state.
CREATE VIEW v_brokerage_market_share AS
WITH brokerage_state AS (
    SELECT c.state_id,
           l.brokerage_id,
           COUNT(*)                                                 AS listings,
           SUM(CASE WHEN s.status_code = 'sold' THEN 1 ELSE 0 END)  AS sales
    FROM listings l
    JOIN listing_statuses s ON l.status_id = s.status_id
    JOIN properties p       ON l.property_id = p.property_id
    JOIN cities c           ON p.city_id = c.city_id
    WHERE l.brokerage_id IS NOT NULL
    GROUP BY c.state_id, l.brokerage_id
)
SELECT st.state_name,
       bs.brokerage_id,
       bs.listings,
       bs.sales,
       ROUND(100.0 * bs.listings / SUM(bs.listings) OVER (PARTITION BY bs.state_id), 2)
                                                             AS pct_of_state_listings,
       RANK() OVER (PARTITION BY bs.state_id ORDER BY bs.listings DESC) AS rank_in_state
FROM brokerage_state bs
JOIN states st ON bs.state_id = st.state_id;


-- 6.5 We count listings and brokerages in each county and divide them to
--     get listings per brokerage. A high value means a county's listings
--     come from fewer brokerages.
CREATE VIEW v_partner_gaps AS
WITH zip_main_county AS (
    SELECT zip_code, county_id
    FROM (
        SELECT zip_code, county_id,
               ROW_NUMBER() OVER (PARTITION BY zip_code
                                  ORDER BY area_ratio DESC) AS rn
        FROM zip_counties
    ) ranked
    WHERE rn = 1
)
SELECT c.county_id,
       c.county_name,
       st.state_name,
       COUNT(*)                                          AS listings,
       COUNT(DISTINCT l.brokerage_id)                    AS brokerages,
       ROUND(1.0 * COUNT(*) / COUNT(DISTINCT l.brokerage_id), 1) AS listings_per_brokerage
FROM listings l
JOIN properties p      ON l.property_id = p.property_id
JOIN zip_main_county z ON p.zip_code = z.zip_code
JOIN counties c        ON z.county_id = c.county_id
JOIN states st         ON c.state_id = st.state_id
WHERE l.brokerage_id IS NOT NULL
GROUP BY c.county_id, c.county_name, st.state_name;


-- 6.6 We list each home's earlier sales, its sale through Dream Homes, and
--     any open listings in one timeline. We leave the date blank for open
--     listings, since the source file has no listing date.
CREATE VIEW v_home_history AS
SELECT ps.property_id,
       ps.sale_date      AS event_date,
       'earlier sale'    AS event_type,
       NULL::NUMERIC     AS price,
       NULL::INTEGER     AS brokerage_id
FROM prior_sales ps
UNION ALL
SELECT l.property_id,
       sa.sale_date,
       'sold',
       l.price,
       l.brokerage_id
FROM sales sa
JOIN listings l ON sa.listing_id = l.listing_id
UNION ALL
SELECT l.property_id,
       NULL,
       CASE s.status_code WHEN 'for_sale' THEN 'listed for sale'
                          ELSE 'new construction' END,
       l.price,
       l.brokerage_id
FROM listings l
JOIN listing_statuses s ON l.status_id = s.status_id
WHERE s.status_code IN ('for_sale', 'ready_to_build');


-- =====================================================================
-- 7. INDEXES
-- =====================================================================

-- We index the foreign keys that the prior_sales trigger and the business
-- views search most often, since PostgreSQL indexes primary keys but not
-- foreign keys. We need the first index so the prior_sales trigger does not
-- scan all 2.2 million listings for every row we insert.
CREATE INDEX idx_listings_property  ON listings (property_id);
CREATE INDEX idx_listings_brokerage ON listings (brokerage_id);
CREATE INDEX idx_properties_zip     ON properties (zip_code);
CREATE INDEX idx_sales_date         ON sales (sale_date);


-- =====================================================================
-- 8. LOOKUP VALUES
-- =====================================================================

-- We add the lookup values that do not come from the cleaned CSVs.
INSERT INTO listing_statuses (status_code, description) VALUES
    ('for_sale',       'Home currently listed for sale'),
    ('sold',           'Home sold through a listing on the platform'),
    ('ready_to_build', 'New construction that has not been built yet');

INSERT INTO regions (region_name) VALUES
    ('Northeast'), ('Midwest'), ('South'), ('West');

INSERT INTO divisions (region_id, division_name) VALUES
    (1, 'New England'),        (1, 'Middle Atlantic'),
    (2, 'East North Central'), (2, 'West North Central'),
    (3, 'South Atlantic'),     (3, 'East South Central'), (3, 'West South Central'),
    (4, 'Mountain'),           (4, 'Pacific');
