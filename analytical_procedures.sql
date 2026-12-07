-- =====================================================================
-- Dream Homes: 10 analytical procedures
-- Business question: Which housing markets and brokerage partners should
-- Dream Homes prioritize to grow its listings platform and market report
-- business?
--
-- Data-quality rule: we use v_suspicious_listings to flag listings with
-- a missing or impossible price or size. We leave flagged listings out of
-- the procedures that use price or size (1, 2, 4, and 5). We keep them in
-- the procedures that only count listings, because a flagged listing still
-- exists and still belongs to its brokerage. We study the flags themselves
-- in procedure 10.
-- =====================================================================


-- ---------------------------------------------------------------------
-- Setup: we run this once before the procedures.
-- We assign each zip code to the county that holds most of its land. We
-- need this because a zip code can cross county lines. We use this view in
-- procedures 2, 3, 5, 6, and 9 to group homes by county.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_zip_county AS
SELECT zip_code, county_id
FROM (SELECT zip_code, county_id,
             RANK() OVER (PARTITION BY zip_code ORDER BY area_ratio DESC) AS rnk
      FROM zip_counties) ranked
WHERE rnk = 1;


-- ---------------------------------------------------------------------
-- 1. Which states are heating up?
--    We compare homes sold and median sale price in April 2022 with
--    March 2022. We also show how far each state's growth is above the
--    national growth, because spring is busier in every state.
-- ---------------------------------------------------------------------
WITH monthly AS (
    SELECT st.state_name, cd.month,
           COUNT(*) AS homes_sold,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY l.price) AS median_price
    FROM sales sa
    JOIN calendar_dates cd ON sa.sale_date = cd.calendar_date
    JOIN listings l        ON sa.listing_id = l.listing_id
    JOIN properties p      ON l.property_id = p.property_id
    JOIN cities c          ON p.city_id = c.city_id
    JOIN states st         ON c.state_id = st.state_id
    WHERE cd.year = 2022
      AND cd.month IN (3, 4)
      AND l.listing_id NOT IN (SELECT listing_id FROM v_suspicious_listings)
    GROUP BY st.state_name, cd.month
),
changes AS (
    SELECT state_name, month, homes_sold, median_price,
           LAG(homes_sold)   OVER (PARTITION BY state_name ORDER BY month) AS march_sold,
           LAG(median_price) OVER (PARTITION BY state_name ORDER BY month) AS march_price
    FROM monthly
),
national AS (
    SELECT 100.0 * (SUM(CASE WHEN month = 4 THEN homes_sold ELSE 0 END)
                  - SUM(CASE WHEN month = 3 THEN homes_sold ELSE 0 END))
                 / SUM(CASE WHEN month = 3 THEN homes_sold ELSE 0 END) AS national_pct
    FROM monthly
)
SELECT ch.state_name,
       ch.march_sold,
       ch.homes_sold AS april_sold,
       ROUND(100.0 * (ch.homes_sold - ch.march_sold) / ch.march_sold, 1)                AS pct_change_sold,
       ROUND(100.0 * (ch.homes_sold - ch.march_sold) / ch.march_sold - n.national_pct, 1) AS points_above_national,
       ROUND(ch.march_price)  AS march_median_price,
       ROUND(ch.median_price) AS april_median_price
FROM changes ch, national n
WHERE ch.month = 4
  AND ch.march_sold >= 500
ORDER BY pct_change_sold DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- 2. Which counties lead each region?
--    We rank counties within each Census region by homes sold and show
--    their median sale price and median price per square foot.
-- ---------------------------------------------------------------------
WITH county_sales AS (
    SELECT r.region_name, co.county_name, st.state_name,
           COUNT(*) AS homes_sold,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY l.price) AS median_price,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY l.price / p.house_size_sqft) AS median_price_per_sqft
    FROM sales sa
    JOIN listings l      ON sa.listing_id = l.listing_id
    JOIN properties p    ON l.property_id = p.property_id
    JOIN v_zip_county z  ON p.zip_code = z.zip_code
    JOIN counties co     ON z.county_id = co.county_id
    JOIN states st       ON co.state_id = st.state_id
    JOIN divisions d     ON st.division_id = d.division_id
    JOIN regions r       ON d.region_id = r.region_id
    WHERE l.listing_id NOT IN (SELECT listing_id FROM v_suspicious_listings)
    GROUP BY r.region_name, co.county_name, st.state_name
),
ranked AS (
    SELECT *,
           RANK() OVER (PARTITION BY region_name ORDER BY homes_sold DESC) AS rank_in_region
    FROM county_sales
)
SELECT region_name, rank_in_region, county_name, state_name, homes_sold,
       ROUND(median_price)          AS median_price,
       ROUND(median_price_per_sqft) AS median_price_per_sqft
FROM ranked
WHERE rank_in_region <= 3
ORDER BY region_name, rank_in_region;


-- ---------------------------------------------------------------------
-- 3. Is each county a buyer's or seller's market?
--    We divide homes for sale by homes sold per month to get months of
--    supply. We call under 4 months a seller's market and over 6 months a
--    buyer's market. We count the days in the sales period and divide by
--    30.4 to get months, because our sales start and end partway through
--    a month.
-- ---------------------------------------------------------------------
WITH sale_period AS (
    SELECT (MAX(sale_date) - MIN(sale_date) + 1) / 30.4 AS months
    FROM sales
),
county_activity AS (
    SELECT co.county_name, st.state_name,
           SUM(CASE WHEN ls.status_code = 'for_sale' THEN 1 ELSE 0 END) AS for_sale,
           SUM(CASE WHEN ls.status_code = 'sold' THEN 1 ELSE 0 END)     AS sold
    FROM listings l
    JOIN listing_statuses ls ON l.status_id = ls.status_id
    JOIN properties p        ON l.property_id = p.property_id
    JOIN v_zip_county z      ON p.zip_code = z.zip_code
    JOIN counties co         ON z.county_id = co.county_id
    JOIN states st           ON co.state_id = st.state_id
    GROUP BY co.county_name, st.state_name
    HAVING SUM(CASE WHEN ls.status_code = 'sold' THEN 1 ELSE 0 END) >= 1000
)
SELECT ca.county_name, ca.state_name, ca.for_sale, ca.sold,
       ROUND(ca.for_sale / (ca.sold / sp.months), 1) AS months_of_supply,
       CASE WHEN ca.for_sale / (ca.sold / sp.months) < 4 THEN 'seller''s market'
            WHEN ca.for_sale / (ca.sold / sp.months) <= 6 THEN 'balanced'
            ELSE 'buyer''s market'
       END AS market_type
FROM county_activity ca, sale_period sp
ORDER BY months_of_supply
LIMIT 10;


-- ---------------------------------------------------------------------
-- 4. How far apart are asking and sold prices in each state?
--    We compare the median price per square foot of homes for sale with
--    that of homes sold. We use price per square foot to adjust for
--    differences in home size between the two groups. We use a CASE inside
--    PERCENTILE_CONT so each median uses only one status. The CASE returns
--    NULL for the other statuses, and PERCENTILE_CONT skips NULLs.
-- ---------------------------------------------------------------------
WITH state_prices AS (
    SELECT st.state_name,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY
               CASE WHEN ls.status_code = 'for_sale' THEN l.price / p.house_size_sqft END) AS asking_ppsf,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY
               CASE WHEN ls.status_code = 'sold' THEN l.price / p.house_size_sqft END)     AS sold_ppsf,
           SUM(CASE WHEN ls.status_code = 'sold' THEN 1 ELSE 0 END)                     AS sold_listings
    FROM listings l
    JOIN listing_statuses ls ON l.status_id = ls.status_id
    JOIN properties p        ON l.property_id = p.property_id
    JOIN cities c            ON p.city_id = c.city_id
    JOIN states st           ON c.state_id = st.state_id
    WHERE p.house_size_sqft IS NOT NULL
      AND l.listing_id NOT IN (SELECT listing_id FROM v_suspicious_listings)
    GROUP BY st.state_name
)
SELECT state_name,
       ROUND(asking_ppsf) AS asking_price_per_sqft,
       ROUND(sold_ppsf)   AS sold_price_per_sqft,
       ROUND((100 * (asking_ppsf / sold_ppsf - 1))::numeric, 1) AS asking_premium_pct,
       sold_listings
FROM state_prices
WHERE sold_listings >= 2000
ORDER BY asking_premium_pct DESC;


-- ---------------------------------------------------------------------
-- 5. Where is new construction concentrated?
--    We find the counties where 'ready to build' listings make up the
--    largest share of listings, among counties with at least 500 listings.
-- ---------------------------------------------------------------------
WITH county_listings AS (
    SELECT co.county_name, st.state_name,
           COUNT(*) AS listings,
           SUM(CASE WHEN ls.status_code = 'ready_to_build' THEN 1 ELSE 0 END) AS new_construction,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY
               CASE WHEN ls.status_code = 'ready_to_build' THEN l.price END)  AS median_new_price
    FROM listings l
    JOIN listing_statuses ls ON l.status_id = ls.status_id
    JOIN properties p        ON l.property_id = p.property_id
    JOIN v_zip_county z      ON p.zip_code = z.zip_code
    JOIN counties co         ON z.county_id = co.county_id
    JOIN states st           ON co.state_id = st.state_id
    WHERE l.listing_id NOT IN (SELECT listing_id FROM v_suspicious_listings)
    GROUP BY co.county_name, st.state_name
    HAVING COUNT(*) >= 500
)
SELECT county_name, state_name, listings, new_construction,
       ROUND(100.0 * new_construction / listings, 1) AS pct_new_construction,
       ROUND(median_new_price) AS median_new_price
FROM county_listings
ORDER BY pct_new_construction DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- 6. Which local markets does one brokerage dominate?
--    We find each brokerage's share of a county's listings. We then add
--    up the squared shares to get the Herfindahl-Hirschman Index (HHI).
--    We call an HHI over 2,500 concentrated and under 1,500 open. We read
--    a concentrated county as one where one partner covers most of the
--    market.
-- ---------------------------------------------------------------------
WITH shares AS (
    SELECT co.county_name, st.state_name, l.brokerage_id,
           COUNT(*) AS listings,
           100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY co.county_id) AS share_pct
    FROM listings l
    JOIN properties p    ON l.property_id = p.property_id
    JOIN v_zip_county z  ON p.zip_code = z.zip_code
    JOIN counties co     ON z.county_id = co.county_id
    JOIN states st       ON co.state_id = st.state_id
    WHERE l.brokerage_id IS NOT NULL
    GROUP BY co.county_id, co.county_name, st.state_name, l.brokerage_id
)
SELECT county_name, state_name,
       SUM(listings)                     AS listings,
       COUNT(*)                          AS brokerages,
       ROUND(MAX(share_pct), 1)          AS top_brokerage_share_pct,
       ROUND(SUM(share_pct * share_pct)) AS hhi,
       CASE WHEN SUM(share_pct * share_pct) > 2500 THEN 'concentrated'
            WHEN SUM(share_pct * share_pct) >= 1500 THEN 'moderate'
            ELSE 'open'
       END AS market_type
FROM shares
GROUP BY county_name, state_name
HAVING SUM(listings) >= 500
ORDER BY hhi DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- 7. Which brokerages turn the most listings into sales?
--    We find the share of listings that sold for each brokerage with at
--    least 500 listings, and we rank the brokerages nationally. We also
--    show each brokerage's home state, the state where it lists the most
--    homes.
-- ---------------------------------------------------------------------
WITH brokerage_state AS (
    SELECT l.brokerage_id, st.state_name,
           COUNT(*) AS listings,
           SUM(CASE WHEN ls.status_code = 'sold' THEN 1 ELSE 0 END) AS sold,
           RANK() OVER (PARTITION BY l.brokerage_id ORDER BY COUNT(*) DESC) AS state_rank
    FROM listings l
    JOIN listing_statuses ls ON l.status_id = ls.status_id
    JOIN properties p        ON l.property_id = p.property_id
    JOIN cities c            ON p.city_id = c.city_id
    JOIN states st           ON c.state_id = st.state_id
    WHERE l.brokerage_id IS NOT NULL
    GROUP BY l.brokerage_id, st.state_name
),
totals AS (
    SELECT brokerage_id,
           MIN(CASE WHEN state_rank = 1 THEN state_name END) AS home_state,
           SUM(listings) AS listings,
           SUM(sold)     AS sold
    FROM brokerage_state
    GROUP BY brokerage_id
    HAVING SUM(listings) >= 500
)
SELECT brokerage_id, home_state, listings, sold,
       ROUND(100.0 * sold / listings, 1) AS pct_sold,
       RANK() OVER (ORDER BY 1.0 * sold / listings DESC) AS national_rank
FROM totals
ORDER BY national_rank
LIMIT 10;


-- ---------------------------------------------------------------------
-- 8. How long do owners keep a home before selling it again?
--    We match each recent sale to the same home's most recent earlier
--    sale (prior_sales), through listings and properties. We then measure
--    the years in between. We look for states where owners sell sooner,
--    because those states bring more homes back to market and more
--    listings to Dream Homes.
-- ---------------------------------------------------------------------
WITH resales AS (
    SELECT sa.listing_id, sa.sale_date, MAX(ps.sale_date) AS prior_date
    FROM sales sa
    JOIN listings l     ON sa.listing_id = l.listing_id
    JOIN prior_sales ps ON l.property_id = ps.property_id
    WHERE ps.sale_date < sa.sale_date
    GROUP BY sa.listing_id, sa.sale_date
),
state_holds AS (
    SELECT st.state_name,
           COUNT(*) AS resales,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY (r.sale_date - r.prior_date) / 365.25) AS median_years,
           SUM(CASE WHEN r.sale_date - r.prior_date < 730 THEN 1 ELSE 0 END) AS within_2_years
    FROM resales r
    JOIN listings l   ON r.listing_id = l.listing_id
    JOIN properties p ON l.property_id = p.property_id
    JOIN cities c     ON p.city_id = c.city_id
    JOIN states st    ON c.state_id = st.state_id
    GROUP BY st.state_name
    HAVING COUNT(*) >= 1000
),
national AS (
    SELECT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY (sale_date - prior_date) / 365.25) AS national_years
    FROM resales
)
SELECT sh.state_name, sh.resales,
       ROUND(sh.median_years::numeric, 1) AS median_years_held,
       ROUND((sh.median_years - n.national_years)::numeric, 1) AS years_vs_national,
       ROUND(100.0 * sh.within_2_years / sh.resales, 1) AS pct_resold_within_2_years,
       RANK() OVER (ORDER BY sh.median_years) AS rank
FROM state_holds sh, national n
ORDER BY rank
LIMIT 10;


-- ---------------------------------------------------------------------
-- 9. Which busy counties rely on too few brokerages?
--    We compare listings per brokerage in each county with the median
--    across counties. We read a high ratio as a busy market with few
--    partners, where Dream Homes can recruit new brokerages.
-- ---------------------------------------------------------------------
WITH county_partners AS (
    SELECT co.county_name, st.state_name,
           COUNT(*) AS listings,
           COUNT(DISTINCT l.brokerage_id) AS brokerages,
           1.0 * COUNT(*) / COUNT(DISTINCT l.brokerage_id) AS listings_per_brokerage
    FROM listings l
    JOIN properties p    ON l.property_id = p.property_id
    JOIN v_zip_county z  ON p.zip_code = z.zip_code
    JOIN counties co     ON z.county_id = co.county_id
    JOIN states st       ON co.state_id = st.state_id
    WHERE l.brokerage_id IS NOT NULL
    GROUP BY co.county_name, st.state_name
    HAVING COUNT(*) >= 1000
),
benchmark AS (
    SELECT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY listings_per_brokerage) AS median_lpb
    FROM county_partners
)
SELECT cp.county_name, cp.state_name, cp.listings, cp.brokerages,
       ROUND(cp.listings_per_brokerage, 1)                           AS listings_per_brokerage,
       ROUND((cp.listings_per_brokerage / b.median_lpb)::numeric, 1) AS times_median
FROM county_partners cp, benchmark b
ORDER BY cp.listings_per_brokerage DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- 10. Which brokerages send the most bad data, and what kind?
--     We compare each brokerage's share of flagged listings with the
--     overall rate. We also find its most common flag reason and rank it
--     within its home state (the state with most of its listings). We use
--     a LEFT JOIN to keep every listing. A listing that is not flagged gets
--     NULL from the view, so COUNT(v.listing_id) counts only the flagged
--     listings.
-- ---------------------------------------------------------------------
WITH brokerage_state AS (
    SELECT l.brokerage_id, st.state_name,
           RANK() OVER (PARTITION BY l.brokerage_id ORDER BY COUNT(*) DESC, st.state_name) AS state_rank
    FROM listings l
    JOIN properties p ON l.property_id = p.property_id
    JOIN cities c     ON p.city_id = c.city_id
    JOIN states st    ON c.state_id = st.state_id
    WHERE l.brokerage_id IS NOT NULL
    GROUP BY l.brokerage_id, st.state_name
),
flags AS (
    SELECT l.brokerage_id,
           COUNT(*) AS listings,
           COUNT(v.listing_id) AS flagged
    FROM listings l
    LEFT JOIN v_suspicious_listings v ON l.listing_id = v.listing_id
    WHERE l.brokerage_id IS NOT NULL
    GROUP BY l.brokerage_id
),
reasons AS (
    SELECT l.brokerage_id, v.reason,
           RANK() OVER (PARTITION BY l.brokerage_id ORDER BY COUNT(*) DESC, v.reason) AS reason_rank
    FROM listings l
    JOIN v_suspicious_listings v ON l.listing_id = v.listing_id
    GROUP BY l.brokerage_id, v.reason
),
overall AS (
    SELECT 100.0 * SUM(flagged) / SUM(listings) AS overall_pct
    FROM flags
),
scored AS (
    SELECT f.brokerage_id, bs.state_name AS home_state, f.listings, f.flagged,
           r.reason AS top_reason,
           100.0 * f.flagged / f.listings AS pct_flagged,
           RANK() OVER (PARTITION BY bs.state_name ORDER BY 1.0 * f.flagged / f.listings DESC) AS rank_in_state
    FROM flags f
    JOIN brokerage_state bs ON f.brokerage_id = bs.brokerage_id AND bs.state_rank = 1
    JOIN reasons r          ON f.brokerage_id = r.brokerage_id AND r.reason_rank = 1
    WHERE f.listings >= 300
)
SELECT s.brokerage_id, s.home_state, s.listings, s.flagged,
       ROUND(s.pct_flagged, 2) AS pct_flagged,
       ROUND(s.pct_flagged / o.overall_pct, 1) AS times_overall_rate,
       s.top_reason, s.rank_in_state
FROM scored s, overall o
ORDER BY s.pct_flagged DESC
LIMIT 10;
