-- =====================================================================
-- Dream Homes: access levels
-- We run this file once, after the schema file and the first three
-- loading notebooks.
-- We use the password analyst123 for analysts and manager123 for managers.
-- We use these passwords only on our local class setup.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. Analysts
--    We let analysts write and run their own SQL in pgAdmin or Python.
--    We let them read every table and view, but we do not let them change
--    the data that the ETL loads. We give them a separate schema,
--    analyst_work, for their own views and tables, so their work never
--    touches the core tables.
-- ---------------------------------------------------------------------
CREATE ROLE analyst LOGIN PASSWORD 'analyst123';

GRANT SELECT ON ALL TABLES IN SCHEMA public TO analyst;

CREATE SCHEMA analyst_work AUTHORIZATION analyst;


-- ---------------------------------------------------------------------
-- 2. Managers
--    We give managers and executives the data through Metabase
--    dashboards. We connect Metabase with this role. We let this role
--    read only. It cannot insert, update, or delete rows, and it cannot
--    create tables.
-- ---------------------------------------------------------------------
CREATE ROLE manager LOGIN PASSWORD 'manager123';

GRANT SELECT ON ALL TABLES IN SCHEMA public TO manager;


-- ---------------------------------------------------------------------
-- 3. Tables and views created later
--    We need this step because GRANT ... ON ALL TABLES only covers tables
--    that exist now. We give both roles read access to any table or view
--    we create later, such as v_zip_county in the analytical procedures
--    file.
-- ---------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT ON TABLES TO analyst, manager;


-- ---------------------------------------------------------------------
-- 4. Check the roles
--    We expect both roles to have SELECT on listings and nothing else.
-- ---------------------------------------------------------------------
SELECT grantee, table_name, privilege_type
FROM information_schema.role_table_grants
WHERE table_name = 'listings'
  AND grantee IN ('analyst', 'manager')
ORDER BY grantee;
