-- 07_adherence.sql

-- Proportion of Days Covered (PDC) in the 12-month follow-up.


-- 1. PDC per patient, for their starting drug.
-- Follow-up = index date through 364 days after (365 days).
-- Each fill covers fill_date .. fill_date + days_supply - 1;
-- days past the end of follow-up are not counted.
-- Overlapping fills count each day once (simple method; the PQA
-- method shifts overlapping supply forward, which would raise PDC
-- slightly. Overlaps are rare here given the long refill gaps).
CREATE OR REPLACE TABLE pdc AS
WITH fu_fills AS (
    SELECT c.BENE_ID, c.followup_end, f.fill_date, f.days_supply
    FROM cohort c
    JOIN dm_fills f
      ON f.BENE_ID = c.BENE_ID
     AND f.drug_class = c.index_class
     AND f.fill_date >= c.index_date
     AND f.fill_date <  c.followup_end
),
covered_days AS (
    SELECT DISTINCT BENE_ID, covered_day
    FROM (
        SELECT BENE_ID, followup_end,
               fill_date + CAST(UNNEST(range(days_supply)) AS INTEGER) AS covered_day
        FROM fu_fills
    )
    WHERE covered_day < followup_end
)
SELECT c.BENE_ID,
       c.index_class,
       COUNT(d.covered_day) AS days_covered,
       ROUND(COUNT(d.covered_day) / 365.0, 3) AS pdc,
       COUNT(d.covered_day) / 365.0 >= 0.8 AS adherent
FROM cohort c
LEFT JOIN covered_days d ON d.BENE_ID = c.BENE_ID
GROUP BY c.BENE_ID, c.index_class;

-- 2. PDC summary by starting drug.
SELECT index_class,
       COUNT(*) AS patients,
       ROUND(AVG(pdc), 3) AS mean_pdc,
       MEDIAN(pdc) AS median_pdc,
       COUNT(*) FILTER (WHERE adherent) AS adherent_patients,
       ROUND(100.0 * COUNT(*) FILTER (WHERE adherent) / COUNT(*), 1) AS pct_adherent
FROM pdc
GROUP BY index_class
ORDER BY index_class;

-- Result: mean PDC 0.316 metformin (n=185), 0.293 insulin (n=569);
-- median 0.247 (= 90 of 365 days) for both. Adherent (PDC >= 0.8):
-- 1.6% metformin, 0.7% insulin. Far below real-world levels; reflects
-- the synthetic data's fill pattern, not clinical behavior.

-- 3. PDC distribution in bands, by starting drug.
SELECT index_class,
       CASE WHEN pdc < 0.2 THEN '1: <20%'
            WHEN pdc < 0.4 THEN '2: 20-39%'
            WHEN pdc < 0.6 THEN '3: 40-59%'
            WHEN pdc < 0.8 THEN '4: 60-79%'
            ELSE '5: 80%+' END AS pdc_band,
       COUNT(*) AS patients
FROM pdc
GROUP BY index_class, pdc_band
ORDER BY index_class, pdc_band;

-- The bands add up (185 and 569), and they show something the averages hid: no metformin patient falls below 20%, 
-- but 89 insulin patients do. The likely reason is supply size. A single 90-day metformin fill already covers 25% of the year, 
-- while insulin is often dispensed in shorter supplies, so one insulin fill can leave a patient under 20%. 
-- That’s worth checking later, because it means part of the metformin-versus-insulin difference comes from how each drug is dispensed, 
-- not only from patient behavior.

-- Result: metformin 147 of 185 (79%) at 20-39%, none under 20%;
-- insulin 354 of 569 (62%) at 20-39%, 89 under 20%. Likely reflects
-- larger metformin supplies (one 90-day fill = 25% PDC).

