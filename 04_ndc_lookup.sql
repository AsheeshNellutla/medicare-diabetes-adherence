-- 04_ndc_lookup.sql

-- Load the FDA NDC Directory and build a lookup from 11-digit claims NDCs to drug names and classes.


-- 1. Load FDA product and package files (tab-separated).
-- product.txt: one row per drug product (names, ingredients, class).
-- package.txt: one row per package, with the full NDC code.
CREATE OR REPLACE TABLE fda_product AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/product.txt',
    delim='\t', header=true, all_varchar=true,
    quote='', ignore_errors=true);

CREATE OR REPLACE TABLE fda_package AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/package.txt',
    delim='\t', header=true, all_varchar=true,
    quote='', ignore_errors=true);


-- Row counts, to confirm both files loaded.
SELECT 'product' AS tbl, COUNT(*) AS row_count FROM fda_product
UNION ALL SELECT 'package', COUNT(*) FROM fda_package;


-- 2. Sample package rows: check the NDC format (hyphenated, 10 digits).
SELECT PRODUCTID, NDCPACKAGECODE, PACKAGEDESCRIPTION
FROM fda_package
LIMIT 5;


-- 3. NDC lookup: 11-digit claims NDC -> drug names and class.
-- FDA NDCs are 10 digits in 4-4-2, 5-3-2, or 5-4-1 layouts.
-- Claims use 11 digits (5-4-2), so each segment is left-padded
-- with zeros to 5, 4, and 2 digits.
-- Example: 0002-0152-01 -> 00002015201
CREATE OR REPLACE TABLE ndc_lookup AS
SELECT DISTINCT
    lpad(split_part(pk.NDCPACKAGECODE, '-', 1), 5, '0')
 || lpad(split_part(pk.NDCPACKAGECODE, '-', 2), 4, '0')
 || lpad(split_part(pk.NDCPACKAGECODE, '-', 3), 2, '0') AS ndc11,
    pr.PROPRIETARYNAME    AS brand_name,
    pr.NONPROPRIETARYNAME AS generic_name,
    pr.SUBSTANCENAME      AS ingredients,
    pr.PHARM_CLASSES      AS pharm_classes
FROM fda_package pk
JOIN fda_product pr ON pk.PRODUCTID = pr.PRODUCTID;

-- Check: every converted NDC should be exactly 11 digits.
SELECT LENGTH(ndc11) AS len, COUNT(*) AS n
FROM ndc_lookup
GROUP BY len;


-- 4. Coverage check: how many PDE drug codes and fills
-- can be matched to the FDA lookup?
SELECT
    COUNT(DISTINCT p.PROD_SRVC_ID) AS distinct_ndcs,
    COUNT(DISTINCT CASE WHEN l.ndc11 IS NOT NULL
                        THEN p.PROD_SRVC_ID END) AS matched_ndcs,
    COUNT(*) AS fills,
    COUNT(*) FILTER (WHERE l.ndc11 IS NOT NULL) AS matched_fills
FROM pde p
LEFT JOIN (SELECT DISTINCT ndc11 FROM ndc_lookup) l
  ON p.PROD_SRVC_ID = l.ndc11;


-- 5. Load the FDA excluded files (products removed from the main
-- directory, including many expired/discontinued listings).
CREATE OR REPLACE TABLE fda_product_excl AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/Products_excluded.txt',
    delim='\t', header=true, all_varchar=true,
    quote='', ignore_errors=true);

CREATE OR REPLACE TABLE fda_package_excl AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/Packages_excluded.txt',
    delim='\t', header=true, all_varchar=true,
    quote='', ignore_errors=true);

-- 6. Rebuild the lookup from current + excluded listings combined.
-- Same 11-digit conversion as before (pad segments to 5-4-2).
CREATE OR REPLACE TABLE ndc_lookup AS
SELECT DISTINCT
    lpad(split_part(pk.NDCPACKAGECODE, '-', 1), 5, '0')
 || lpad(split_part(pk.NDCPACKAGECODE, '-', 2), 4, '0')
 || lpad(split_part(pk.NDCPACKAGECODE, '-', 3), 2, '0') AS ndc11,
    pr.PROPRIETARYNAME    AS brand_name,
    pr.NONPROPRIETARYNAME AS generic_name,
    pr.SUBSTANCENAME      AS ingredients,
    pr.PHARM_CLASSES      AS pharm_classes,
    pk.source
FROM (SELECT *, 'current'  AS source FROM fda_package
      UNION ALL BY NAME
      SELECT *, 'excluded' AS source FROM fda_package_excl) pk
JOIN (SELECT * FROM fda_product
      UNION ALL BY NAME
      SELECT * FROM fda_product_excl) pr
  ON pk.PRODUCTID = pr.PRODUCTID;


SELECT
    COUNT(DISTINCT p.PROD_SRVC_ID) AS distinct_ndcs,
    COUNT(DISTINCT CASE WHEN l.ndc11 IS NOT NULL
                        THEN p.PROD_SRVC_ID END) AS matched_ndcs,
    COUNT(*) AS fills,
    COUNT(*) FILTER (WHERE l.ndc11 IS NOT NULL) AS matched_fills
FROM pde p
LEFT JOIN (SELECT DISTINCT ndc11 FROM ndc_lookup) l
  ON p.PROD_SRVC_ID = l.ndc11;


-- 7. Export PDE drug codes not found in the FDA lookup,
-- to look up through the NLM RxNav API.
COPY (
    SELECT DISTINCT p.PROD_SRVC_ID AS ndc11
    FROM pde p
    LEFT JOIN (SELECT DISTINCT ndc11 FROM ndc_lookup) l
      ON p.PROD_SRVC_ID = l.ndc11
    WHERE l.ndc11 IS NULL
) TO '/Users/asheesh/Desktop/claims-project/data/unmatched_ndcs.csv'
  (HEADER, DELIMITER ',');



-- 8. Load RxNav results for NDCs not found in the FDA files.
-- Status: OBSOLETE/ACTIVE = identified; ALIEN/UNKNOWN = not identified.
-- Result: 4,290 OBSOLETE, 410 ACTIVE, 242 ALIEN, 2,470 UNKNOWN.
CREATE OR REPLACE TABLE rxnav_ndcs AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/rxnav_ndcs.csv',
    header=true, all_varchar=true);


-- 9. Combined coverage: FDA lookup + RxNav (codes with a drug name).
SELECT
    COUNT(*) AS fills,
    COUNT(*) FILTER (WHERE f.ndc11 IS NOT NULL) AS fda_matched,
    COUNT(*) FILTER (WHERE f.ndc11 IS NULL AND r.concept_name IS NOT NULL
                       AND r.concept_name <> '') AS rxnav_matched,
    COUNT(*) FILTER (WHERE f.ndc11 IS NULL AND (r.concept_name IS NULL
                       OR r.concept_name = '')) AS unidentified
FROM pde p
LEFT JOIN (SELECT DISTINCT ndc11 FROM ndc_lookup) f
  ON p.PROD_SRVC_ID = f.ndc11
LEFT JOIN rxnav_ndcs r
  ON p.PROD_SRVC_ID = r.ndc11;

-- Result: 515,520 fills. FDA matched 262,288 (50.9%), RxNav matched
-- 154,348 (29.9%), 98,884 (19.2%) unidentified (RxNav UNKNOWN/ALIEN,
-- likely synthetic codes). Unidentified fills are a documented
-- limitation; adherence may be slightly understated if any are
-- diabetes drugs.



-- 10. One drug reference table: one row per NDC with a searchable
-- drug name, from the FDA lookup first, then RxNav.
-- Lowercased so name searches are simpler.
CREATE OR REPLACE TABLE drug_ref AS
SELECT ndc11,
       lower(ANY_VALUE(coalesce(generic_name, '') || ' | '
                    || coalesce(ingredients, '') || ' | '
                    || coalesce(brand_name, ''))) AS drug_text,
       'fda' AS source
FROM ndc_lookup
GROUP BY ndc11
UNION ALL
SELECT r.ndc11, lower(r.concept_name), 'rxnav'
FROM rxnav_ndcs r
WHERE r.concept_name IS NOT NULL AND r.concept_name <> ''
  AND r.ndc11 NOT IN (SELECT ndc11 FROM ndc_lookup);


SELECT source, COUNT(*) AS ndcs FROM drug_ref GROUP BY source;


-- 11. Diabetes drug classes, matched by ingredient name.
-- One row per NDC per class; combination products get two rows
-- (e.g., sitagliptin/metformin = DPP-4 + biguanide).
CREATE OR REPLACE TABLE diabetes_ndc AS
WITH classes(drug_class, pattern) AS (
    VALUES
    ('biguanide',      '%metformin%'),
    ('sulfonylurea',   '%glipizide%'),
    ('sulfonylurea',   '%glyburide%'),
    ('sulfonylurea',   '%glimepiride%'),
    ('dpp4',           '%sitagliptin%'),
    ('dpp4',           '%saxagliptin%'),
    ('dpp4',           '%linagliptin%'),
    ('dpp4',           '%alogliptin%'),
    ('sglt2',          '%canagliflozin%'),
    ('sglt2',          '%dapagliflozin%'),
    ('sglt2',          '%empagliflozin%'),
    ('sglt2',          '%ertugliflozin%'),
    ('glp1',           '%exenatide%'),
    ('glp1',           '%liraglutide%'),
    ('glp1',           '%dulaglutide%'),
    ('glp1',           '%semaglutide%'),
    ('glp1',           '%lixisenatide%'),
    ('glp1',           '%albiglutide%'),
    ('glp1',           '%tirzepatide%'),
    ('tzd',            '%pioglitazone%'),
    ('tzd',            '%rosiglitazone%'),
    ('meglitinide',    '%repaglinide%'),
    ('meglitinide',    '%nateglinide%'),
    ('agi',            '%acarbose%'),
    ('agi',            '%miglitol%'),
    ('insulin',        '%insulin%')
)
SELECT DISTINCT d.ndc11, c.drug_class, d.drug_text
FROM drug_ref d
JOIN classes c ON d.drug_text LIKE c.pattern
-- Exclude supplies that mention insulin but aren't drugs
WHERE d.drug_text NOT LIKE '%syringe%'
  AND d.drug_text NOT LIKE '%needle%';


-- Fills and patients per diabetes drug class in the PDE data.
SELECT d.drug_class,
       COUNT(*) AS fills,
       COUNT(DISTINCT p.BENE_ID) AS patients
FROM pde p
JOIN diabetes_ndc d ON p.PROD_SRVC_ID = d.ndc11
GROUP BY d.drug_class
ORDER BY fills DESC;


-- 12. Sanity check: which drug names were tagged as diabetes drugs,
-- and how many fills each has.
SELECT d.drug_class, d.drug_text, COUNT(*) AS fills
FROM pde p
JOIN diabetes_ndc d ON p.PROD_SRVC_ID = d.ndc11
GROUP BY d.drug_class, d.drug_text
ORDER BY d.drug_class, fills DESC;


-- Result: only two diabetes classes appear in the data:
-- metformin (12,639 fills, 538 patients) and insulin (18,791 fills,
-- 1,427 patients; mostly Humulin 70/30). Matches checked manually.
-- No sulfonylureas, DPP-4s, SGLT2s, or GLP-1s, consistent with the
-- synthetic generator's simplified diabetes treatment path.


