/* ============================================================
   FEMA Florida grants project: step 3, clean and model the data
   Reads the two raw staging tables and builds:
     dim_disaster      lookup of disaster numbers and names
     prime_txn         typed, flagged prime transactions
     subaward          typed, flagged subawards
     vw_prime_disaster view for the dashboard (FEMA disaster grants)
     vw_subaward_local view for the dashboard (local recipients)
   Then runs checks against expected totals.

   The subaward table keeps recipient_zip5, the zip code of the recipient's
   own address. Step 4 uses it for the county map, because the place of
   performance zip is unreliable (see 04_zip_to_county.sql).

   Safe to run again: it rebuilds everything from the staging tables.
   The raw staging tables are never changed.
   ============================================================ */

USE FemaFlorida;
GO

/* ---------- 1. Disaster lookup ----------
   FEMA award IDs for disaster grants start with the disaster number,
   like 4673DRFLP00000001 for disaster 4673. Names are matched by number.
   Names were checked against FEMA's disaster declaration pages.
   Any other declaration number is labeled "Other disaster" in the views. */
DROP TABLE IF EXISTS dbo.dim_disaster;
GO
CREATE TABLE dbo.dim_disaster (
    disaster_number CHAR(4)       NOT NULL PRIMARY KEY,
    disaster_name   NVARCHAR(100) NOT NULL,
    disaster_type   NVARCHAR(30)  NOT NULL
);
INSERT INTO dbo.dim_disaster (disaster_number, disaster_name, disaster_type) VALUES
 ('4337', N'Hurricane Irma (2017)',    N'Hurricane'),
 ('4399', N'Hurricane Michael (2018)', N'Hurricane'),
 ('4486', N'COVID-19 pandemic (2020)', N'COVID-19'),
 ('4673', N'Hurricane Ian (2022)',     N'Hurricane'),
 ('4734', N'Hurricane Idalia (2023)',  N'Hurricane'),
 ('4828', N'Hurricane Helene (2024)',  N'Hurricane'),
 ('4834', N'Hurricane Milton (2024)',  N'Hurricane');
GO

/* ---------- 2. Prime transactions: real data types and flags ---------- */
DROP TABLE IF EXISTS dbo.prime_txn;
GO
SELECT
    CAST(t.assistance_transaction_unique_key AS NVARCHAR(200)) AS transaction_key,
    CAST(t.assistance_award_unique_key       AS NVARCHAR(200)) AS award_key,
    CAST(t.award_id_fain                     AS NVARCHAR(100)) AS award_id,
    d.action_date,
    DATEFROMPARTS(YEAR(d.action_date), MONTH(d.action_date), 1) AS action_month,
    TRY_CAST(t.action_date_fiscal_year AS INT)                  AS fiscal_year,
    o.obligation,
    TRY_CAST(t.total_obligated_amount AS DECIMAL(18,2))         AS award_total_obligated,
    TRY_CAST(NULLIF(t.total_outlayed_amount_for_overall_award, N'') AS DECIMAL(18,2)) AS award_total_outlayed,
    CAST(t.awarding_sub_agency_name AS NVARCHAR(200))           AS sub_agency,
    CAST(t.recipient_name           AS NVARCHAR(300))           AS recipient_name,
    CAST(NULLIF(LEFT(t.business_types_description,
         CHARINDEX(N':', t.business_types_description + N':') - 1), N'') AS NVARCHAR(200)) AS recipient_type,
    CAST(t.primary_place_of_performance_county_name AS NVARCHAR(100)) AS county,
    CAST(t.cfda_number AS NVARCHAR(20))                         AS program_number,
    CAST(t.cfda_title  AS NVARCHAR(300))                        AS program_title,
    CAST(t.assistance_type_description AS NVARCHAR(100))        AS assistance_type,
    CAST(t.transaction_description AS NVARCHAR(1000))           AS description,
    CASE WHEN t.award_id_fain LIKE N'[0-9][0-9][0-9][0-9]DR%'
         THEN CAST(LEFT(t.award_id_fain, 4) AS CHAR(4)) END     AS disaster_number,
    CASE WHEN t.awarding_sub_agency_name = N'Federal Emergency Management Agency' THEN 1 ELSE 0 END AS is_fema,
    CASE WHEN t.cfda_title LIKE N'%DETENTION SUPPORT%' THEN 1 ELSE 0 END AS is_detention_grant,
    CASE WHEN o.obligation < 0 THEN 1 ELSE 0 END                AS is_deobligation
INTO dbo.prime_txn
FROM dbo.stg_prime_transactions AS t
CROSS APPLY (SELECT TRY_CAST(t.action_date AS DATE) AS action_date) AS d
CROSS APPLY (SELECT TRY_CAST(t.federal_action_obligation AS DECIMAL(18,2)) AS obligation) AS o;
GO

/* ---------- 3. Subawards: real data types and flags ---------- */
DROP TABLE IF EXISTS dbo.subaward;
GO
WITH s AS (
    SELECT
        CAST(prime_award_unique_key AS NVARCHAR(200))  AS award_key,
        CAST(prime_award_fain       AS NVARCHAR(100))  AS award_id,
        CAST(subaward_number        AS NVARCHAR(100))  AS subaward_number,
        TRY_CAST(subaward_amount AS DECIMAL(18,2))     AS amount,
        TRY_CAST(subaward_action_date AS DATE)         AS action_date,
        TRY_CAST(subaward_action_date_fiscal_year AS INT) AS fiscal_year,
        CAST(subawardee_name AS NVARCHAR(300))         AS subawardee_name,
        CAST(subawardee_business_types AS NVARCHAR(500)) AS business_types,
        CAST(subaward_primary_place_of_performance_city_name AS NVARCHAR(100)) AS pop_city,
        CAST(LEFT(NULLIF(subaward_primary_place_of_performance_address_zip_code, N''), 5) AS NVARCHAR(5)) AS pop_zip5,
        CAST(LEFT(NULLIF(subawardee_zip_code, N''), 5) AS NVARCHAR(5)) AS recipient_zip5,
        CAST(prime_awardee_name  AS NVARCHAR(300))     AS prime_awardee_name,
        CAST(prime_awardee_state_code AS NVARCHAR(5))  AS prime_awardee_state,
        CAST(prime_award_cfda_numbers_and_titles AS NVARCHAR(500)) AS program,
        CAST(subaward_description AS NVARCHAR(MAX))    AS description,
        TRY_CAST(subaward_sam_report_year  AS INT)     AS report_year,
        TRY_CAST(subaward_sam_report_month AS INT)     AS report_month,
        CAST(subaward_sam_report_id AS NVARCHAR(100))  AS report_id
    FROM dbo.stg_subawards
),
r AS (
    SELECT s.*,
           ROW_NUMBER() OVER (
               PARTITION BY award_key, subaward_number, subawardee_name, amount, action_date
               ORDER BY report_year DESC, report_month DESC, report_id DESC) AS copy_rank
    FROM s
)
SELECT
    r.award_key, r.award_id, r.subaward_number, r.amount, r.action_date, r.fiscal_year,
    r.subawardee_name, r.business_types, r.pop_city, r.pop_zip5, r.recipient_zip5,
    r.prime_awardee_name, r.prime_awardee_state, r.program, r.description,
    CASE
        WHEN r.business_types IS NULL OR r.business_types = N''                  THEN N'Unknown'
        WHEN r.business_types LIKE N'%HOSPITAL%'                                 THEN N'Hospital'
        WHEN r.business_types LIKE N'%NON-PROFIT%' OR r.business_types LIKE N'%NONPROFIT%' THEN N'Nonprofit'
        WHEN r.business_types LIKE N'%EDUCATION%'  OR r.business_types LIKE N'%SCHOOL%'    THEN N'Education'
        WHEN r.business_types LIKE N'%LOCAL GOVERNMENT%'                         THEN N'Local government'
        WHEN r.business_types LIKE N'%STATE GOVERNMENT%'                         THEN N'State government'
        WHEN r.business_types LIKE N'%FOR-PROFIT%' OR r.business_types LIKE N'%FOR PROFIT%'
          OR r.business_types LIKE N'%CORPORATION%' OR r.business_types LIKE N'%BUSINESS%' THEN N'For-profit'
        ELSE N'Other'
    END AS recipient_group,
    CASE WHEN r.award_id LIKE N'[0-9][0-9][0-9][0-9]DR%'
         THEN CAST(LEFT(r.award_id, 4) AS CHAR(4)) END AS disaster_number,
    CASE WHEN r.pop_zip5 LIKE N'[0-9][0-9][0-9][0-9][0-9]' THEN 1 ELSE 0 END AS has_valid_zip,
    CASE WHEN r.copy_rank > 1 THEN 1 ELSE 0 END                                AS is_repeat_report,
    CASE WHEN r.subawardee_name LIKE N'%DIVISION OF EMERGENCY%' THEN 1 ELSE 0 END AS is_state_agency,
    CASE WHEN ISNULL(r.prime_awardee_state, N'') <> N'FL' THEN 1 ELSE 0 END    AS is_non_florida_passthrough
INTO dbo.subaward
FROM r;
GO

/* ---------- 4. Views for Power BI ---------- */
CREATE OR ALTER VIEW dbo.vw_prime_disaster AS
SELECT p.transaction_key, p.award_key, p.award_id, p.action_date, p.action_month, p.fiscal_year,
       p.obligation, p.is_deobligation, p.recipient_name, p.recipient_type,
       p.program_number, p.program_title, p.disaster_number,
       COALESCE(d.disaster_name,
                CASE WHEN p.disaster_number IS NOT NULL
                     THEN N'Other disaster (DR-' + p.disaster_number + N')'
                     ELSE N'Not disaster related' END) AS disaster_label,
       COALESCE(d.disaster_type,
                CASE WHEN p.disaster_number IS NOT NULL THEN N'Other disaster' ELSE N'Other program' END) AS disaster_type
FROM dbo.prime_txn AS p
LEFT JOIN dbo.dim_disaster AS d ON d.disaster_number = p.disaster_number
WHERE p.is_fema = 1 AND p.is_detention_grant = 0;
GO

CREATE OR ALTER VIEW dbo.vw_subaward_local AS
SELECT s.award_key, s.subaward_number, s.amount, s.action_date, s.fiscal_year,
       s.subawardee_name, s.recipient_group, s.pop_city, s.pop_zip5, s.has_valid_zip,
       s.prime_awardee_name, s.program, s.disaster_number,
       COALESCE(d.disaster_name,
                CASE WHEN s.disaster_number IS NOT NULL
                     THEN N'Other disaster (DR-' + s.disaster_number + N')'
                     ELSE N'Not tagged' END) AS disaster_label,
       s.description
FROM dbo.subaward AS s
LEFT JOIN dbo.dim_disaster AS d ON d.disaster_number = s.disaster_number
WHERE s.is_repeat_report = 0 AND s.is_state_agency = 0 AND s.is_non_florida_passthrough = 0;
GO

/* ============ CHECKS (compare against expected values) ============ */

/* CHECK A: prime transactions, total obligation by fiscal year ($ millions) */
SELECT e.fiscal_year, e.expected_millions,
       ROUND(a.total / 1000000.0, 1) AS actual_millions,
       CASE WHEN ROUND(a.total / 1000000.0, 1) = e.expected_millions THEN 'OK' ELSE 'MISMATCH' END AS status
FROM (VALUES (2019,1905.6),(2020,2055.2),(2021,3251.4),(2022,1156.7),
             (2023,1728.6),(2024,2098.0),(2025,4504.9)) AS e(fiscal_year, expected_millions)
LEFT JOIN (SELECT fiscal_year, SUM(obligation) AS total FROM dbo.prime_txn GROUP BY fiscal_year) AS a
       ON a.fiscal_year = e.fiscal_year
ORDER BY e.fiscal_year;
GO

/* CHECK B: subawards, raw total by fiscal year ($ millions) */
SELECT e.fiscal_year, e.expected_millions,
       ROUND(a.total / 1000000.0, 1) AS actual_millions,
       CASE WHEN ROUND(a.total / 1000000.0, 1) = e.expected_millions THEN 'OK' ELSE 'MISMATCH' END AS status
FROM (VALUES (2019,186.0),(2020,121.7),(2021,182.0),(2022,282.3),
             (2023,988.7),(2024,3023.3),(2025,4865.1)) AS e(fiscal_year, expected_millions)
LEFT JOIN (SELECT fiscal_year, SUM(amount) AS total FROM dbo.subaward GROUP BY fiscal_year) AS a
       ON a.fiscal_year = e.fiscal_year
ORDER BY e.fiscal_year;
GO

/* CHECK C: how many rows each cleaning rule flags */
SELECT rule_name, expected_rows, actual_rows,
       CASE WHEN expected_rows IS NULL THEN 'INFO'
            WHEN expected_rows = actual_rows THEN 'OK' ELSE 'MISMATCH' END AS status
FROM (
    SELECT N'repeat reports of the same subaward' AS rule_name, 177 AS expected_rows, SUM(is_repeat_report)           AS actual_rows FROM dbo.subaward
    UNION ALL SELECT N'state agency as subawardee',            99,  SUM(is_state_agency)              FROM dbo.subaward
    UNION ALL SELECT N'prime award from another state',        88,  SUM(is_non_florida_passthrough)   FROM dbo.subaward
    UNION ALL SELECT N'prime rows not from FEMA',              16,  SUM(CASE WHEN is_fema = 0 THEN 1 ELSE 0 END) FROM dbo.prime_txn
    UNION ALL SELECT N'prime detention support grant rows',    NULL, SUM(is_detention_grant)          FROM dbo.prime_txn
) AS x;
GO

/* CHECK D: cleaned local subawards by fiscal year ($ millions and rows) */
SELECT e.fiscal_year, e.expected_millions, ROUND(a.total / 1000000.0, 1) AS actual_millions,
       e.expected_rows, a.row_count AS actual_rows,
       CASE WHEN ROUND(a.total / 1000000.0, 1) = e.expected_millions AND a.row_count = e.expected_rows
            THEN 'OK' ELSE 'MISMATCH' END AS status
FROM (VALUES (2019,171.3,437),(2020,96.2,267),(2021,173.3,484),(2022,280.3,549),
             (2023,554.5,650),(2024,2135.2,1898),(2025,3434.1,2642)) AS e(fiscal_year, expected_millions, expected_rows)
LEFT JOIN (SELECT fiscal_year, SUM(amount) AS total, COUNT(*) AS row_count
           FROM dbo.vw_subaward_local GROUP BY fiscal_year) AS a
       ON a.fiscal_year = e.fiscal_year
ORDER BY e.fiscal_year;
GO

/* FIRST LOOK: FEMA public assistance dollars by disaster and fiscal year ($ millions) */
SELECT disaster_label,
       ROUND(SUM(CASE WHEN fiscal_year = 2019 THEN obligation ELSE 0 END) / 1000000.0, 0) AS fy2019,
       ROUND(SUM(CASE WHEN fiscal_year = 2020 THEN obligation ELSE 0 END) / 1000000.0, 0) AS fy2020,
       ROUND(SUM(CASE WHEN fiscal_year = 2021 THEN obligation ELSE 0 END) / 1000000.0, 0) AS fy2021,
       ROUND(SUM(CASE WHEN fiscal_year = 2022 THEN obligation ELSE 0 END) / 1000000.0, 0) AS fy2022,
       ROUND(SUM(CASE WHEN fiscal_year = 2023 THEN obligation ELSE 0 END) / 1000000.0, 0) AS fy2023,
       ROUND(SUM(CASE WHEN fiscal_year = 2024 THEN obligation ELSE 0 END) / 1000000.0, 0) AS fy2024,
       ROUND(SUM(CASE WHEN fiscal_year = 2025 THEN obligation ELSE 0 END) / 1000000.0, 0) AS fy2025,
       ROUND(SUM(obligation) / 1000000.0, 0) AS total
FROM dbo.vw_prime_disaster
WHERE program_number = N'97.036'
GROUP BY disaster_label
ORDER BY SUM(obligation) DESC;
GO