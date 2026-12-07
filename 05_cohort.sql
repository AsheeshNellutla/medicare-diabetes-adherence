-- 05_cohort.sql

-- Build the type 2 diabetes new-user cohort.
-- Scope: metformin vs insulin. Other classes (SGLT2, GLP-1, etc.) are not in the synthetic data and are left as future scope.


-- 1. Type 2 diabetes patients by the majority rule
-- (more E11 diagnosis days than E10 days; see 03_profile.sql).
CREATE OR REPLACE TABLE t2d_patients AS
SELECT BENE_ID,
       MIN(dx_date) FILTER (WHERE dx_code LIKE 'E11%') AS first_t2d_dx
FROM dx_long
GROUP BY BENE_ID
HAVING COUNT(DISTINCT CASE WHEN dx_code LIKE 'E11%' THEN dx_date END)
     > COUNT(DISTINCT CASE WHEN dx_code LIKE 'E10%' THEN dx_date END);

-- 2. All diabetes drug fills, with dates and days supply as real types.
-- One row per fill per drug class.
CREATE OR REPLACE TABLE dm_fills AS
SELECT p.BENE_ID,
       p.PDE_ID,
       strptime(p.SRVC_DT, '%d-%b-%Y')::DATE AS fill_date,
       TRY_CAST(p.DAYS_SUPLY_NUM AS INTEGER) AS days_supply,
       d.drug_class
FROM pde p
JOIN (SELECT DISTINCT ndc11, drug_class FROM diabetes_ndc) d
  ON p.PROD_SRVC_ID = d.ndc11;


-- Check: type 2 patients, diabetes fills, and the overlap.
SELECT
    (SELECT COUNT(*) FROM t2d_patients) AS t2d_patients,
    (SELECT COUNT(*) FROM dm_fills) AS dm_fills,
    (SELECT COUNT(DISTINCT BENE_ID) FROM dm_fills
      WHERE BENE_ID IN (SELECT BENE_ID FROM t2d_patients)) AS t2d_with_fills;

-- Attrition step 1: 3,281 type 2 patients; 1,791 have at least
-- one metformin or insulin fill.


-- 3. Index date = first metformin or insulin fill.
-- index_class = drug filled that day ('both' if both on the same day).
CREATE OR REPLACE TABLE index_fill AS
WITH first_date AS (
    SELECT f.BENE_ID, MIN(f.fill_date) AS index_date
    FROM dm_fills f
    JOIN t2d_patients t ON f.BENE_ID = t.BENE_ID
    GROUP BY f.BENE_ID
)
SELECT fd.BENE_ID,
       fd.index_date,
       CASE WHEN COUNT(DISTINCT f.drug_class) > 1 THEN 'both'
            ELSE ANY_VALUE(f.drug_class) END AS index_class
FROM first_date fd
JOIN dm_fills f
  ON f.BENE_ID = fd.BENE_ID AND f.fill_date = fd.index_date
GROUP BY fd.BENE_ID, fd.index_date;

-- Patients by starting drug, overall and inside the index window.
SELECT index_class,
       COUNT(*) AS patients,
       COUNT(*) FILTER (WHERE index_date BETWEEN DATE '2015-09-08'
                                             AND DATE '2022-03-03') AS in_window
FROM index_fill
GROUP BY index_class
ORDER BY patients DESC;

-- Attrition step 2: 1,194 index in window (Sep 2015 - Mar 2022):
-- insulin 855, metformin 315, both same day 24.
-- Insulin-first share is unlike real practice (metformin is first-line);
-- likely a synthetic artifact. 'Both' group excluded from comparisons.


-- 4. Continuous Part D enrollment check: 6 months before the index
-- month through 11 months after (18 months), all with a Z contract.
-- Months are numbered as yr*12 + mo so ranges are simple to compare.
CREATE OR REPLACE TABLE index_enroll AS
SELECT i.BENE_ID,
       COUNT(*) FILTER (WHERE e.contract_id LIKE 'Z%') AS enrolled_months
FROM index_fill i
LEFT JOIN enroll_month e
  ON e.BENE_ID = i.BENE_ID
 AND (e.yr * 12 + e.mo)
     BETWEEN (year(i.index_date) * 12 + month(i.index_date)) - 6
         AND (year(i.index_date) * 12 + month(i.index_date)) + 11
WHERE i.index_date BETWEEN DATE '2015-09-08' AND DATE '2022-03-03'
GROUP BY i.BENE_ID;


-- How many in-window patients have all 18 months enrolled?
SELECT i.index_class,
       COUNT(*) AS in_window,
       COUNT(*) FILTER (WHERE ie.enrolled_months = 18) AS continuously_enrolled
FROM index_fill i
JOIN index_enroll ie ON i.BENE_ID = ie.BENE_ID
GROUP BY i.index_class
ORDER BY in_window DESC;

-- Attrition step 3: 760 continuously enrolled in Part D for
-- 6 months before through 11 months after the index month:
-- insulin 569, metformin 185, both 6.


-- 5. Final cohort: type 2, index in window, continuously enrolled,
-- starting on metformin or insulin alone ('both' excluded, n=6).
CREATE OR REPLACE TABLE cohort AS
SELECT i.BENE_ID,
       i.index_date,
       i.index_class,
       i.index_date + INTERVAL 365 DAY AS followup_end
FROM index_fill i
JOIN index_enroll ie ON i.BENE_ID = ie.BENE_ID
WHERE ie.enrolled_months = 18
  AND i.index_class IN ('biguanide', 'insulin');


-- 6. Attrition table: patients remaining after each cohort rule.
CREATE OR REPLACE TABLE attrition AS
SELECT 1 AS step, 'Type 2 diabetes (majority rule)' AS rule,
       (SELECT COUNT(*) FROM t2d_patients) AS patients
UNION ALL
SELECT 2, 'At least one metformin or insulin fill',
       (SELECT COUNT(*) FROM index_fill)
UNION ALL
SELECT 3, 'Index date Sep 2015 - Mar 2022',
       (SELECT COUNT(*) FROM index_fill
        WHERE index_date BETWEEN DATE '2015-09-08' AND DATE '2022-03-03')
UNION ALL
SELECT 4, 'Continuous Part D enrollment (-6 to +11 months)',
       (SELECT COUNT(*) FROM index_enroll WHERE enrolled_months = 18)
UNION ALL
SELECT 5, 'Single starting drug (metformin or insulin)',
       (SELECT COUNT(*) FROM cohort);

SELECT * FROM attrition ORDER BY step;

-- Final cohort: 754 patients (metformin 185, insulin 569).
-- Attrition: 3,281 -> 1,791 -> 1,194 -> 760 -> 754.

-- Type 2 diabetes (majority rule)	3281
-- At least one metformin or insulin fill	1791
-- Index date Sep 2015 - Mar 2022	1194
-- Continuous Part D enrollment (-6 to +11 months)	760
-- Single starting drug (metformin or insulin)	754

