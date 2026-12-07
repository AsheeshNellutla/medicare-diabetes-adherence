-- 02_explore.sql

-- First look at the loaded data: sizes, patients, columns.


-- Row count per table, to confirm every file loaded.
-- Results (Nov 2026 run): beneficiary 86,917 | pde 515,520 |
-- carrier 1,121,004 | outpatient 575,092 | inpatient 58,066
SELECT 'beneficiary' AS tbl, COUNT(*) AS row_count FROM beneficiary
UNION ALL SELECT 'pde', COUNT(*) FROM pde
UNION ALL SELECT 'carrier', COUNT(*) FROM carrier
UNION ALL SELECT 'outpatient', COUNT(*) FROM outpatient
UNION ALL SELECT 'inpatient', COUNT(*) FROM inpatient;

-- Number of distinct patients across all years.
-- Beneficiary has one row per patient per year, so this
-- is much lower than its row count.
SELECT COUNT(DISTINCT BENE_ID) AS total_unique_patients
FROM beneficiary;

-- Rows and distinct patients per yearly file.
-- In each year, rows should equal patients.
SELECT
    filename,
    COUNT(*) AS rows,
    COUNT(DISTINCT BENE_ID) AS patients
FROM beneficiary
GROUP BY filename
ORDER BY filename;

-- Column names in each table, used to find the fields needed for the cohort (IDs, dates, drug codes, 
-- days supply, diagnosis codes, enrollment).

DESCRIBE pde;
DESCRIBE beneficiary;
DESCRIBE carrier;

-- Sample rows, to see actual date and code formats.
SELECT * FROM pde LIMIT 5;

-- PDE column names in order, to match against the sample rows.
SELECT column_name
FROM information_schema.columns
WHERE table_name = 'pde'
ORDER BY ordinal_position;


-- Beneficiary and carrier columns needed for the cohort.
SELECT table_name, column_name
FROM information_schema.columns
WHERE table_name IN ('beneficiary', 'carrier')
  AND (
       column_name LIKE '%DGNS%'   -- diagnosis codes
    OR column_name LIKE '%_DT'     -- dates
    OR column_name LIKE '%PTD%'    -- Part D enrollment
    OR column_name LIKE '%YR%'     -- enrollment year
  )
ORDER BY table_name, column_name;