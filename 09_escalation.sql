-- 09_escalation.sql

-- Escalation from metformin to insulin among metformin starters.


-- 1. First insulin fill after the index date, per metformin starter.
-- Looks across all available data, not just the 12-month follow-up,
-- so escalation is reported at 12 months and overall.
CREATE OR REPLACE TABLE escalation AS
SELECT c.BENE_ID,
       c.index_date,
       MIN(f.fill_date) AS first_insulin_date,
       MIN(f.fill_date) - c.index_date AS days_to_insulin
FROM cohort c
LEFT JOIN dm_fills f
  ON f.BENE_ID = c.BENE_ID
 AND f.drug_class = 'insulin'
 AND f.fill_date > c.index_date
WHERE c.index_class = 'biguanide'
GROUP BY c.BENE_ID, c.index_date;

-- 2. Summary: how many escalated, and how quickly.
SELECT
    COUNT(*) AS metformin_starters,
    COUNT(*) FILTER (WHERE days_to_insulin <= 365) AS escalated_12mo,
    COUNT(first_insulin_date) AS escalated_ever,
    MEDIAN(days_to_insulin) AS median_days_to_insulin
FROM escalation;


-- Result: of 185 metformin starters, 7 (3.8%) started insulin within
-- 12 months; 31 (16.8%) at any point in the data; median 742 days
-- among those who escalated. The 'ever' figure is biased by unequal
-- follow-up length; to be estimated properly with a cumulative
-- incidence curve in Python.
