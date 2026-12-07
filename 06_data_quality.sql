-- 06_data_quality.sql

-- Check cohort fills in the 12-month follow-up for issues
-- that would distort adherence and persistence.


-- 1. Summary of potential problems in follow-up fills.
SELECT
    COUNT(*) AS fills,
    COUNT(*) FILTER (WHERE f.days_supply IS NULL)  AS missing_days_supply,
    COUNT(*) FILTER (WHERE f.days_supply <= 0)     AS zero_or_negative,
    COUNT(*) FILTER (WHERE f.days_supply > 90)     AS over_90_days,
    MIN(f.days_supply) AS min_days,
    MEDIAN(f.days_supply) AS median_days,
    MAX(f.days_supply) AS max_days
FROM cohort c
JOIN dm_fills f
  ON f.BENE_ID = c.BENE_ID
 AND f.drug_class = c.index_class
 AND f.fill_date BETWEEN c.index_date AND c.followup_end;

-- Result: 1,679 follow-up fills; days supply complete, range 1-90,
-- median 49. Only ~2.2 fills per patient per year, which suggests
-- low adherence; checked further below.


-- 2. Duplicates, deaths, and fill counts in follow-up.
WITH fu AS (
    SELECT c.BENE_ID, f.fill_date
    FROM cohort c
    JOIN dm_fills f
      ON f.BENE_ID = c.BENE_ID
     AND f.drug_class = c.index_class
     AND f.fill_date BETWEEN c.index_date AND c.followup_end
),
per_patient AS (
    SELECT BENE_ID,
           COUNT(*) AS fills,
           COUNT(*) - COUNT(DISTINCT fill_date) AS same_day_duplicates
    FROM fu
    GROUP BY BENE_ID
),
deaths AS (
    SELECT DISTINCT c.BENE_ID
    FROM cohort c
    JOIN beneficiary b ON b.BENE_ID = c.BENE_ID
    WHERE strptime(b.BENE_DEATH_DT, '%d-%b-%Y')::DATE
          BETWEEN c.index_date AND c.followup_end
)
SELECT
    (SELECT SUM(same_day_duplicates) FROM per_patient) AS duplicate_fills,
    (SELECT COUNT(*) FROM deaths) AS died_in_followup,
    (SELECT COUNT(*) FILTER (WHERE fills = 1) FROM per_patient) AS one_fill,
    (SELECT COUNT(*) FILTER (WHERE fills BETWEEN 2 AND 3) FROM per_patient) AS two_to_three,
    (SELECT COUNT(*) FILTER (WHERE fills BETWEEN 4 AND 6) FROM per_patient) AS four_to_six,
    (SELECT COUNT(*) FILTER (WHERE fills > 6) FROM per_patient) AS over_six;


-- 3. What happens to one-fill patients after their index fill?
-- Checks whether they filled the other drug in follow-up (switch),
-- refilled their own drug after follow-up ended, or never filled again.
WITH one_fill AS (
    SELECT c.BENE_ID, c.index_class, c.index_date, c.followup_end
    FROM cohort c
    JOIN dm_fills f
      ON f.BENE_ID = c.BENE_ID
     AND f.drug_class = c.index_class
     AND f.fill_date BETWEEN c.index_date AND c.followup_end
    GROUP BY c.BENE_ID, c.index_class, c.index_date, c.followup_end
    HAVING COUNT(*) = 1
)
SELECT
    o.index_class,
    COUNT(*) AS one_fill_patients,
    COUNT(*) FILTER (WHERE EXISTS (
        SELECT 1 FROM dm_fills f
        WHERE f.BENE_ID = o.BENE_ID AND f.drug_class <> o.index_class
          AND f.fill_date > o.index_date AND f.fill_date <= o.followup_end
    )) AS other_drug_in_followup,
    COUNT(*) FILTER (WHERE EXISTS (
        SELECT 1 FROM dm_fills f
        WHERE f.BENE_ID = o.BENE_ID AND f.drug_class = o.index_class
          AND f.fill_date > o.followup_end
    )) AS same_drug_after_followup,
    COUNT(*) FILTER (WHERE NOT EXISTS (
        SELECT 1 FROM dm_fills f
        WHERE f.BENE_ID = o.BENE_ID AND f.fill_date > o.index_date
    )) AS never_filled_again
FROM one_fill o
GROUP BY o.index_class;


-- Result: 403 of 754 (53%) had only one fill of their starting drug
-- in follow-up. None switched to the other drug; 366 (91%) refilled
-- the same drug after follow-up ended; 37 never filled again.
-- Suggests long gaps between fills (likely tied to annual visits in
-- the synthetic generator) rather than true discontinuation.


-- 4. Gap between consecutive fills of the same drug, all cohort
-- patients, whole data period. Compares gap to the days supplied.
WITH ordered AS (
    SELECT f.BENE_ID, f.fill_date, f.days_supply,
           LEAD(f.fill_date) OVER (PARTITION BY f.BENE_ID
                                   ORDER BY f.fill_date) AS next_fill
    FROM cohort c
    JOIN dm_fills f
      ON f.BENE_ID = c.BENE_ID AND f.drug_class = c.index_class
)
SELECT
    COUNT(*) AS gaps,
    MEDIAN(next_fill - fill_date) AS median_gap_days,
    MEDIAN(days_supply) AS median_days_supply,
    COUNT(*) FILTER (WHERE next_fill - fill_date <= days_supply + 30) AS refilled_on_time,
    COUNT(*) FILTER (WHERE next_fill - fill_date BETWEEN 330 AND 400) AS about_one_year
FROM ordered
WHERE next_fill IS NOT NULL;

-- Result: 5,270 refill gaps. Median gap 84 days vs median supply
-- 28 days; 48% of refills on time (within 30 days of running out),
-- 13% after about a year. Refilling is irregular rather than annual,
-- so adherence and persistence will be low but vary between patients.

-- Days supply of the index (first) fill, by starting drug.
SELECT c.index_class,
       f.days_supply,
       COUNT(*) AS patients
FROM cohort c
JOIN dm_fills f
  ON f.BENE_ID = c.BENE_ID
 AND f.drug_class = c.index_class
 AND f.fill_date = c.index_date
GROUP BY c.index_class, f.days_supply
ORDER BY c.index_class, patients DESC;

-- Result: index fill was 90 days for 87% of metformin starters
-- (161/185) vs 56% of insulin starters (319/569); 16% of insulin
-- starters (93) received only 7 days. Explains the early insulin
-- drop in the persistence curves (see notebook).