-- 03_profile.sql

-- Check fill dates, enrollment codes, and diagnoses before writing cohort rules.

-- 1. Date range of Part D fills.
-- Dates are stored as text like '25-Mar-2015';
-- strptime converts them to real dates.
SELECT
    MIN(strptime(SRVC_DT, '%d-%b-%Y')::DATE) AS first_fill,
    MAX(strptime(SRVC_DT, '%d-%b-%Y')::DATE) AS last_fill
FROM pde;

-- 2. Values in the monthly Part D contract columns.
-- Shows which codes mean "enrolled" vs "not enrolled".
-- UNPIVOT turns the 12 monthly columns into rows.
SELECT contract_id, COUNT(*) AS months
FROM (
    UNPIVOT (SELECT PTD_CNTRCT_ID_01, PTD_CNTRCT_ID_02, PTD_CNTRCT_ID_03,
                    PTD_CNTRCT_ID_04, PTD_CNTRCT_ID_05, PTD_CNTRCT_ID_06,
                    PTD_CNTRCT_ID_07, PTD_CNTRCT_ID_08, PTD_CNTRCT_ID_09,
                    PTD_CNTRCT_ID_10, PTD_CNTRCT_ID_11, PTD_CNTRCT_ID_12
             FROM beneficiary)
    ON COLUMNS(*) INTO NAME month_col VALUE contract_id
)
GROUP BY contract_id
ORDER BY months DESC
LIMIT 20;

-- Where are the blank (NULL) Part D months?
-- Counts NULL monthly contract values by enrollment year.
SELECT
    BENE_ENROLLMT_REF_YR AS year,
    COUNT(*) AS patients,
    SUM( (PTD_CNTRCT_ID_01 IS NULL)::INT + (PTD_CNTRCT_ID_02 IS NULL)::INT
       + (PTD_CNTRCT_ID_03 IS NULL)::INT + (PTD_CNTRCT_ID_04 IS NULL)::INT
       + (PTD_CNTRCT_ID_05 IS NULL)::INT + (PTD_CNTRCT_ID_06 IS NULL)::INT
       + (PTD_CNTRCT_ID_07 IS NULL)::INT + (PTD_CNTRCT_ID_08 IS NULL)::INT
       + (PTD_CNTRCT_ID_09 IS NULL)::INT + (PTD_CNTRCT_ID_10 IS NULL)::INT
       + (PTD_CNTRCT_ID_11 IS NULL)::INT + (PTD_CNTRCT_ID_12 IS NULL)::INT
       ) AS null_months
FROM beneficiary
GROUP BY year
ORDER BY year;


-- 3. Build one long diagnosis table from all three claim types:
-- one row per patient, claim date, and diagnosis code.
-- Reused by every later step that needs diagnoses.
CREATE OR REPLACE TABLE dx_long AS
SELECT BENE_ID, strptime(CLM_FROM_DT, '%d-%b-%Y')::DATE AS dx_date,
       TRIM(dx_code) AS dx_code, 'carrier' AS source
FROM (UNPIVOT (SELECT BENE_ID, CLM_FROM_DT,
                      COLUMNS('^(PRNCPAL_DGNS_CD|ICD_DGNS_CD[0-9]+|LINE_ICD_DGNS_CD)$')
               FROM carrier)
      ON COLUMNS('DGNS') INTO NAME dx_col VALUE dx_code)
UNION ALL
SELECT BENE_ID, strptime(CLM_FROM_DT, '%d-%b-%Y')::DATE,
       TRIM(dx_code), 'outpatient'
FROM (UNPIVOT (SELECT BENE_ID, CLM_FROM_DT,
                      COLUMNS('^(PRNCPAL_DGNS_CD|ICD_DGNS_CD[0-9]+)$')
               FROM outpatient)
      ON COLUMNS('DGNS') INTO NAME dx_col VALUE dx_code)
UNION ALL
SELECT BENE_ID, strptime(CLM_FROM_DT, '%d-%b-%Y')::DATE,
       TRIM(dx_code), 'inpatient'
FROM (UNPIVOT (SELECT BENE_ID, CLM_FROM_DT,
                      COLUMNS('^(PRNCPAL_DGNS_CD|ICD_DGNS_CD[0-9]+)$')
               FROM inpatient)
      ON COLUMNS('DGNS') INTO NAME dx_col VALUE dx_code);

-- Remove blank codes left over from empty diagnosis slots.
DELETE FROM dx_long WHERE dx_code IS NULL OR dx_code = '';


-- 4. How many patients have a type 2 diabetes diagnosis?
-- E11 covers all type 2 diabetes codes (stored without the decimal).
-- E10 (type 1) is counted separately, since type 1 patients are
-- usually excluded from type 2 studies.
SELECT
    COUNT(DISTINCT CASE WHEN dx_code LIKE 'E11%' THEN BENE_ID END) AS t2d_patients,
    COUNT(DISTINCT CASE WHEN dx_code LIKE 'E10%' THEN BENE_ID END) AS t1d_patients,
    COUNT(DISTINCT BENE_ID) AS patients_with_any_dx
FROM dx_long;


-- 4b. How many patients have both type 1 and type 2 codes?
-- Decides whether excluding type 1 patients shrinks the cohort too much.
SELECT
    COUNT(*) FILTER (WHERE has_e11 AND NOT has_e10) AS t2d_only,
    COUNT(*) FILTER (WHERE has_e11 AND has_e10)     AS both,
    COUNT(*) FILTER (WHERE has_e10 AND NOT has_e11) AS t1d_only
FROM (
    SELECT BENE_ID,
           BOOL_OR(dx_code LIKE 'E11%') AS has_e11,
           BOOL_OR(dx_code LIKE 'E10%') AS has_e10
    FROM dx_long
    GROUP BY BENE_ID
);


-- 4c. Majority rule for patients with both type 1 and type 2 codes:
-- classify as type 2 if they have more E11 diagnosis days than E10 days.
-- Counting distinct dates avoids overweighting claims with repeated codes.
SELECT
    COUNT(*) FILTER (WHERE e11_days > e10_days)  AS t2d_by_majority,
    COUNT(*) FILTER (WHERE e11_days <= e10_days) AS excluded,
    COUNT(*) AS total_with_e11
FROM (
    SELECT BENE_ID,
           COUNT(DISTINCT CASE WHEN dx_code LIKE 'E11%' THEN dx_date END) AS e11_days,
           COUNT(DISTINCT CASE WHEN dx_code LIKE 'E10%' THEN dx_date END) AS e10_days
    FROM dx_long
    GROUP BY BENE_ID
    HAVING e11_days > 0
);


-- Result: 3,286 patients have an E11 (type 2) code; 2,086 also have
-- an E10 (type 1) code, and no patient has E10 alone. This pattern is
-- unlike real data and suggests E10 codes are a synthetic artifact.
-- Excluding all E10 patients would drop 63% of the cohort, so the
-- majority rule is used instead: type 2 if E11 diagnosis days > E10 days.
-- Result: 3,281 kept, 5 excluded.


-- 5. One row per patient per month with their Part D contract value.
-- CROSS JOIN with months 1-12 creates 12 rows per patient-year;
-- the list [...][mo] picks that month's contract column.
-- Blank (NULL) months are kept so we can study them.
-- Reused later for the continuous-enrollment check.
CREATE OR REPLACE TABLE enroll_month AS
SELECT
    b.BENE_ID,
    b.BENE_ENROLLMT_REF_YR::INT AS yr,
    m.mo,
    [b.PTD_CNTRCT_ID_01, b.PTD_CNTRCT_ID_02, b.PTD_CNTRCT_ID_03,
     b.PTD_CNTRCT_ID_04, b.PTD_CNTRCT_ID_05, b.PTD_CNTRCT_ID_06,
     b.PTD_CNTRCT_ID_07, b.PTD_CNTRCT_ID_08, b.PTD_CNTRCT_ID_09,
     b.PTD_CNTRCT_ID_10, b.PTD_CNTRCT_ID_11, b.PTD_CNTRCT_ID_12][m.mo] AS contract_id
FROM beneficiary b
CROSS JOIN (SELECT UNNEST(range(1, 13)) AS mo) m;




SELECT COUNT(*) FROM enroll_month;


-- 6. Which enrollment status do Part D fills fall in?
-- Matches each fill to the patient's contract value for that month.
-- If many fills land in NULL months, NULL can't mean "not covered".
SELECT
    CASE WHEN e.contract_id LIKE 'Z%'   THEN 'Z (plan)'
         WHEN e.contract_id = '0'       THEN '0'
         WHEN e.BENE_ID IS NOT NULL     THEN 'NULL'
         ELSE 'no beneficiary row' END AS enrollment_status,
    COUNT(*) AS fills
FROM pde p
LEFT JOIN enroll_month e
  ON p.BENE_ID = e.BENE_ID
 AND year(strptime(p.SRVC_DT, '%d-%b-%Y'))  = e.yr
 AND month(strptime(p.SRVC_DT, '%d-%b-%Y')) = e.mo
GROUP BY enrollment_status
ORDER BY fills DESC;


-- Result: 512,230 fills (99.4%) in Z-coded months, 3,290 (0.6%)
-- in '0' months, none in NULL months. NULL therefore means not
-- enrolled. Rule: a month is enrolled only if contract_id LIKE 'Z%'.
-- The 3,290 fills in '0' months are noted as a data quality issue.


-- The 5 patients removed by the majority rule:
-- E10 (type 1) diagnosis days >= E11 (type 2) days.
SELECT BENE_ID,
       COUNT(DISTINCT CASE WHEN dx_code LIKE 'E11%' THEN dx_date END) AS e11_days,
       COUNT(DISTINCT CASE WHEN dx_code LIKE 'E10%' THEN dx_date END) AS e10_days
FROM dx_long
GROUP BY BENE_ID
HAVING e11_days > 0
   AND e11_days <= e10_days
ORDER BY e10_days DESC;

-- Result: all 5 excluded patients are ties (1 E11 day, 1 E10 day).
-- None shows a type 1 majority; excluded because the diagnosis is
-- ambiguous. Impact on the cohort is negligible (5 of 3,286).

