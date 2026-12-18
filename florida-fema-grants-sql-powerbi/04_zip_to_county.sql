/* ============================================================
   FEMA Florida grants project: step 4, zip code to county lookup
   Subawards carry zip codes, and this step turns them into counties.
   It loads the Census Bureau's ZCTA to county relationship file, keeps
   Florida counties, and assigns each zip code to the county that covers
   the most of its land area. Then it rebuilds vw_subaward_local so it
   includes county_name.

   County is based on the recipient's address zip code, not the place of
   performance zip code. In the data, about a quarter of the dollars
   ($1.66B) list a Tallahassee place of performance even when the recipient
   is somewhere else, for example in Miami-Dade County. The recipient
   address is far more consistent. So county means "where the recipient is
   based", not necessarily where the work happened.

   Requires 03_clean_and_model.sql to have run first (it needs recipient_zip5).

   Input: the Census file saved as C:\FemaData\tab20_zcta520_county20_natl.txt
   (check the file extension, since Windows can hide a second .txt).

   Limits: a zip code can cross county lines (the largest land area overlap
   wins), and a few zip codes, such as PO box only zips, are not in the
   Census file and stay unmapped.
   ============================================================ */

USE FemaFlorida;
GO

/* ---------- 1. Raw staging table, all text ---------- */
DROP TABLE IF EXISTS dbo.stg_zcta_county;
GO
CREATE TABLE dbo.stg_zcta_county (
    OID_ZCTA5_20       NVARCHAR(50),
    GEOID_ZCTA5_20     NVARCHAR(50),
    NAMELSAD_ZCTA5_20  NVARCHAR(200),
    AREALAND_ZCTA5_20  NVARCHAR(50),
    AREAWATER_ZCTA5_20 NVARCHAR(50),
    MTFCC_ZCTA5_20     NVARCHAR(50),
    CLASSFP_ZCTA5_20   NVARCHAR(50),
    FUNCSTAT_ZCTA5_20  NVARCHAR(50),
    OID_COUNTY_20      NVARCHAR(50),
    GEOID_COUNTY_20    NVARCHAR(50),
    NAMELSAD_COUNTY_20 NVARCHAR(200),
    AREALAND_COUNTY_20 NVARCHAR(50),
    AREAWATER_COUNTY_20 NVARCHAR(50),
    MTFCC_COUNTY_20    NVARCHAR(50),
    CLASSFP_COUNTY_20  NVARCHAR(50),
    FUNCSTAT_COUNTY_20 NVARCHAR(50),
    AREALAND_PART      NVARCHAR(50),
    AREAWATER_PART     NVARCHAR(50)
);
GO

/* ---------- 2. Load the file (pipe separated, header row skipped) ---------- */
BULK INSERT dbo.stg_zcta_county
FROM 'C:\FemaData\tab20_zcta520_county20_natl.txt'
WITH (FIRSTROW = 2, FIELDTERMINATOR = '|', ROWTERMINATOR = '0x0a',
      CODEPAGE = '65001', TABLOCK);
GO

/* Eyeball check: these 5 rows should show a zip code, a Florida county GEOID
   (starts with 12), a county name, and land area numbers. If the columns look
   shifted, the file did not load correctly. */
SELECT TOP 5 GEOID_ZCTA5_20, GEOID_COUNTY_20, NAMELSAD_COUNTY_20, AREALAND_PART
FROM dbo.stg_zcta_county
WHERE GEOID_ZCTA5_20 LIKE N'[0-9][0-9][0-9][0-9][0-9]' AND GEOID_COUNTY_20 LIKE N'12%';
GO

/* ---------- 3. Florida zip to county lookup: one county per zip ---------- */
DROP TABLE IF EXISTS dbo.dim_zip_county;
GO
SELECT x.zip5, x.county_fips, x.county_name
INTO dbo.dim_zip_county
FROM (
    SELECT CAST(LTRIM(RTRIM(GEOID_ZCTA5_20))   AS CHAR(5)) AS zip5,
           CAST(LTRIM(RTRIM(GEOID_COUNTY_20))  AS CHAR(5)) AS county_fips,
           CAST(REPLACE(LTRIM(RTRIM(NAMELSAD_COUNTY_20)), N' County', N'') AS NVARCHAR(100)) AS county_name,
           ROW_NUMBER() OVER (PARTITION BY GEOID_ZCTA5_20
                              ORDER BY TRY_CAST(AREALAND_PART AS BIGINT) DESC) AS rn
    FROM dbo.stg_zcta_county
    WHERE GEOID_COUNTY_20 LIKE N'12%'
      AND GEOID_ZCTA5_20  LIKE N'[0-9][0-9][0-9][0-9][0-9]'
) AS x
WHERE x.rn = 1;
GO

/* ---------- 4. Rebuild the subaward view with county ---------- */
CREATE OR ALTER VIEW dbo.vw_subaward_local AS
SELECT s.award_key, s.subaward_number, s.amount, s.action_date, s.fiscal_year,
       s.subawardee_name, s.recipient_group, s.recipient_zip5, s.pop_city, s.pop_zip5, s.has_valid_zip,
       z.county_name, z.county_fips,
       s.prime_awardee_name, s.program, s.disaster_number,
       COALESCE(d.disaster_name,
                CASE WHEN s.disaster_number IS NOT NULL
                     THEN N'Other disaster (DR-' + s.disaster_number + N')'
                     ELSE N'Not tagged' END) AS disaster_label,
       s.description
FROM dbo.subaward AS s
LEFT JOIN dbo.dim_disaster    AS d ON d.disaster_number = s.disaster_number
LEFT JOIN dbo.dim_zip_county  AS z ON z.zip5 = s.recipient_zip5
WHERE s.is_repeat_report = 0 AND s.is_state_agency = 0 AND s.is_non_florida_passthrough = 0;
GO

/* ============ CHECKS ============ */

/* CHECK 1: lookup size. Florida should have about 1,000 zip codes (about 1,013) and 67 counties. */
SELECT COUNT(*) AS florida_zip_codes,
       COUNT(DISTINCT zip5) AS distinct_zip_codes,
       COUNT(DISTINCT county_fips) AS counties
FROM dbo.dim_zip_county;
GO

/* CHECK 2: the cleaned view should still have the same rows as before (6,927)
   and the same total ($6,845.0 million). A zip code joined twice would inflate these. */
SELECT COUNT(*) AS row_count, ROUND(SUM(amount) / 1000000.0, 1) AS total_millions,
       CASE WHEN COUNT(*) = 6927 AND ROUND(SUM(amount) / 1000000.0, 1) = 6845.0 THEN 'OK' ELSE 'MISMATCH' END AS status
FROM dbo.vw_subaward_local;
GO

/* CHECK 3: how much of the money found a county */
SELECT CASE WHEN county_name IS NULL THEN 'no county' ELSE 'county found' END AS mapping,
       COUNT(*) AS row_count,
       ROUND(SUM(amount) / 1000000.0, 1) AS total_millions
FROM dbo.vw_subaward_local
GROUP BY CASE WHEN county_name IS NULL THEN 'no county' ELSE 'county found' END;
GO

/* FIRST LOOK: top 10 counties by local subaward dollars */
SELECT TOP 10 county_name,
       COUNT(*) AS subawards,
       ROUND(SUM(amount) / 1000000.0, 1) AS total_millions
FROM dbo.vw_subaward_local
WHERE county_name IS NOT NULL
GROUP BY county_name
ORDER BY SUM(amount) DESC;
GO