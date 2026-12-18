/* ============================================================
   FEMA Florida grants project: step 2, load the CSV files
   Loads the 14 CSV files (7 fiscal years of prime transactions and
   7 of subawards) into the two staging tables, then checks the row
   counts against the expected values.

   Settings (see the SETTINGS block below):
     @folder        folder holding the CSV files
     @prime_prefix  start of the prime file names
     @sub_prefix    start of the subaward file names
   With the defaults, the files are named like:
     C:\FemaData\prime_fy2019.csv  ...  C:\FemaData\prime_fy2025.csv
     C:\FemaData\sub_fy2019.csv    ...  C:\FemaData\sub_fy2025.csv

   Safe to run again: it empties both tables first, so nothing loads twice.
   Uses FORMAT = 'CSV' with a quote character and UTF-8 code page.
   ============================================================ */

USE FemaFlorida;
GO

/* ---------------- SETTINGS: change these if needed ---------------- */
DECLARE @folder       NVARCHAR(260) = N'C:\FemaData\';
DECLARE @prime_prefix NVARCHAR(100) = N'prime_fy';
DECLARE @sub_prefix   NVARCHAR(100) = N'sub_fy';
DECLARE @first_year   INT = 2019;
DECLARE @last_year    INT = 2025;
/* ------------------------------------------------------------------ */

TRUNCATE TABLE dbo.stg_prime_transactions;
TRUNCATE TABLE dbo.stg_subawards;

DECLARE @year INT = @first_year;
DECLARE @sql  NVARCHAR(MAX);

WHILE @year <= @last_year
BEGIN
    /* Prime transactions file for this year */
    SET @sql = N'BULK INSERT dbo.stg_prime_transactions FROM '''
             + @folder + @prime_prefix + CAST(@year AS NVARCHAR(4)) + N'.csv'''
             + N' WITH (FORMAT = ''CSV'', FIRSTROW = 2, FIELDQUOTE = ''"'','
             + N' CODEPAGE = ''65001'', TABLOCK);';
    PRINT 'Loading prime FY' + CAST(@year AS NVARCHAR(4)) + ' ...';
    EXEC sys.sp_executesql @sql;

    /* Subawards file for this year */
    SET @sql = N'BULK INSERT dbo.stg_subawards FROM '''
             + @folder + @sub_prefix + CAST(@year AS NVARCHAR(4)) + N'.csv'''
             + N' WITH (FORMAT = ''CSV'', FIRSTROW = 2, FIELDQUOTE = ''"'','
             + N' CODEPAGE = ''65001'', TABLOCK);';
    PRINT 'Loading subawards FY' + CAST(@year AS NVARCHAR(4)) + ' ...';
    EXEC sys.sp_executesql @sql;

    SET @year = @year + 1;
END;

PRINT 'All files loaded. Now run the checks below.';
GO

/* ---------------- CHECK 1: prime rows per fiscal year ---------------- */
SELECT e.fiscal_year,
       e.expected_rows,
       ISNULL(a.actual_rows, 0) AS actual_rows,
       CASE WHEN ISNULL(a.actual_rows, 0) = e.expected_rows THEN 'OK' ELSE 'MISMATCH' END AS status
FROM (VALUES ('2019',11918),('2020',3086),('2021',2829),('2022',2623),
             ('2023',2693),('2024',3974),('2025',5821)) AS e(fiscal_year, expected_rows)
LEFT JOIN (SELECT action_date_fiscal_year AS fiscal_year, COUNT(*) AS actual_rows
           FROM dbo.stg_prime_transactions
           GROUP BY action_date_fiscal_year) AS a
       ON a.fiscal_year = e.fiscal_year
ORDER BY e.fiscal_year;
GO

/* ---------------- CHECK 2: subaward rows per fiscal year ---------------- */
SELECT e.fiscal_year,
       e.expected_rows,
       ISNULL(a.actual_rows, 0) AS actual_rows,
       CASE WHEN ISNULL(a.actual_rows, 0) = e.expected_rows THEN 'OK' ELSE 'MISMATCH' END AS status
FROM (VALUES ('2019',523),('2020',342),('2021',510),('2022',560),
             ('2023',671),('2024',1973),('2025',2709)) AS e(fiscal_year, expected_rows)
LEFT JOIN (SELECT subaward_action_date_fiscal_year AS fiscal_year, COUNT(*) AS actual_rows
           FROM dbo.stg_subawards
           GROUP BY subaward_action_date_fiscal_year) AS a
       ON a.fiscal_year = e.fiscal_year
ORDER BY e.fiscal_year;
GO

/* ---------------- CHECK 3: grand totals ---------------- */
SELECT 'prime'      AS table_name, COUNT(*) AS total_rows, 32944 AS expected FROM dbo.stg_prime_transactions
UNION ALL
SELECT 'subawards'  AS table_name, COUNT(*) AS total_rows, 7288  AS expected FROM dbo.stg_subawards;
GO
