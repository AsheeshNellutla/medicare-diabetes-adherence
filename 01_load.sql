-- 01_load.sql

-- Load CMS Synthetic Medicare Claims files into DuckDB. All files are pipe-delimited (|) with a header row.
-- Every column is loaded as text (all_varchar) so codes keep their leading zeros; dates and numbers are converted later.


-- Beneficiary enrollment: one row per patient per year.
-- The * pattern stacks all yearly files into one table; union_by_name aligns columns by name across years;
-- filename records which year's file each row came from.

CREATE OR REPLACE TABLE beneficiary AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/beneficiary_*.csv',
    delim='|', header=true, union_by_name=true,
    filename=true, sample_size=-1, all_varchar=true);

-- Part D prescription drug events: one row per pharmacy fill.
-- Source for drug codes, fill dates, and days supply.

CREATE OR REPLACE TABLE pde AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/pde.csv',
    delim='|', header=true, sample_size=-1, all_varchar=true);

-- Carrier claims: physician and supplier services.
-- Main source of outpatient diagnosis codes.
CREATE OR REPLACE TABLE carrier AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/carrier.csv',
    delim='|', header=true, sample_size=-1, all_varchar=true);

-- Outpatient facility claims (e.g., hospital outpatient departments).
CREATE OR REPLACE TABLE outpatient AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/outpatient.csv',
    delim='|', header=true, sample_size=-1, all_varchar=true);

-- Inpatient hospital stays.
CREATE OR REPLACE TABLE inpatient AS
SELECT * FROM read_csv('/Users/asheesh/Desktop/claims-project/data/inpatient.csv',
    delim='|', header=true, sample_size=-1, all_varchar=true);



