-- =====================================================================
-- Dream Homes: set up for the new-data demo
-- We run this file once in pgAdmin before load_new_data.ipynb.
-- We remove the most recent week of sales (May 1 to May 6, 2022). This is to ensure the
-- database looks the way it did before that week arrived.
-- We then run load_new_data.ipynb to load this week back in as new data.
-- =====================================================================


-- 1. We count the sales we are about to remove. We expect 7,416.
SELECT COUNT(*) AS may_sales
FROM sales
WHERE sale_date >= '2022-05-01';


-- 2. We delete the listings that sold in that week.
--    We do not delete the sales separately. Each sale is deleted with its
--    listing because sales.listing_id uses ON DELETE CASCADE.
--    We keep the homes, brokerages, and calendar dates.
DELETE FROM listings
WHERE listing_id IN (SELECT listing_id
                     FROM sales
                     WHERE sale_date >= '2022-05-01');


-- 3. We check the result. We expect 2,206,609 listings, 802,206 homes
--    sold, and a latest sale date in April 2022.
SELECT (SELECT COUNT(*) FROM listings)      AS listings,
       (SELECT COUNT(*) FROM sales)         AS homes_sold,
       (SELECT MAX(sale_date) FROM sales)   AS latest_sale;
