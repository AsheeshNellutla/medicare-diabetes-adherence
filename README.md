# Medicare Claims Analytics: Diabetes Adherence, Persistence & Therapy Escalation

When Medicare patients start Type 2 diabetes treatment, do they keep taking their medication? And how many who start on metformin eventually need insulin?

This project builds a claims analytics pipeline on CMS synthetic Medicare data to answer those questions, using the same methods I'd use on real claims.

> **Note on the data:** CMS synthetic claims follow the real Medicare file layouts, so the pipeline carries over directly to real data. The numbers themselves come from simulated patients, so I treat them as practice results, not clinical findings.

## Data

- **Source:** CMS synthetic Medicare data (beneficiary, Part D prescription drug events, and carrier, inpatient, and outpatient claims), beneficiary files for 2015–2025
- **Volume:** ~515K Part D prescription fills and ~1.75M medical claim records
- **Drug reference sources:** FDA National Drug Code (NDC) directory (current and excluded listings) and the NLM RxNav API

The raw data and the DuckDB database are not included in this repo (see [Reproducing](#reproducing)).

## Getting the foundations right

Three things had to be correct before any analysis.

**1. Who counts as a new patient.** I only wanted people *starting* treatment, so the cohort requires six months with no diabetes fills before the first one (a washout period). Patients also had to be continuously enrolled in a Part D plan; otherwise someone who switched insurance would look like they stopped their medication. This took the group from about 3,300 diabetes patients to 754.

**2. What each drug is.** Claims carry NDC codes, not drug names, and most of the codes in this data had been discontinued. The FDA's current directory matched only 14% of fills. Combining the FDA's excluded/older listings with RxNav, which tracks retired NDCs, raised coverage to 81%.

**3. What the data actually means.** About a third of enrollment months had a blank Part D contract field. Instead of guessing, I checked whether anyone filled prescriptions during those months. No one did, so blank was treated as not covered.

## Measures

| Measure | Definition |
|---|---|
| **Adherence (PDC)** | Proportion of Days Covered: share of the follow-up year the patient had medication on hand |
| **Persistence** | Time on therapy before a supply gap; discontinuation evaluated at 60-day and 90-day gap thresholds |
| **Therapy escalation** | Time from metformin start to first insulin fill |

## Results (synthetic data)

- **Escalation:** about 4% of metformin starters moved to insulin within one year, and about 11% within three years.
- **Persistence, and an anomaly worth checking:** insulin patients initially looked significantly less likely to stay on their drug. Breaking it down by time showed the entire difference sat in the first 90 days. Most metformin patients were dispensed a 90-day supply, while many insulin patients received 7- or 28-day supplies, so they ran out sooner. The gap came from how the drugs were dispensed, not from how patients behaved.

## Pipeline

```
Raw CMS files ──► beneficiary, pde, carrier, inpatient, outpatient
                     │
Reshaping ─────────► dx_long (diagnoses in long format)
                     enroll_month (monthly Part D enrollment)
                     │
Drug mapping ──────► fda_product / fda_package (current)
                     fda_product_excl / fda_package_excl (excluded)
                     rxnav_ndcs (RxNav status for retired NDCs)
                     ndc_lookup ──► drug_ref ──► diabetes_ndc
                     │
Cohort ────────────► t2d_patients ──► dm_fills ──► index_fill
                     index_enroll ──► cohort  (+ attrition log)
                     │
Outcomes ──────────► persistence, escalation, PDC
```

The `attrition` table records each cohort rule and how many patients remained after it.

## Tech stack

- **SQL (DuckDB, run from Python):** data loading, cohort construction, outcome tables
- **Python / Jupyter:** analysis and RxNav API calls
- **NLM RxNav API:** status lookups for discontinued NDCs

## Repository structure

```
├── sql/                   # cohort, drug mapping, and outcome queries
├── notebooks/
│   ├── Analysis.ipynb     # analysis and results
│   └── rxnav_lookup.py    # RxNav API lookups for discontinued NDCs
├── outputs/               # charts and summary tables
├── data/                  # not tracked; see Reproducing
├── requirements.txt
└── README.md
```

## Reproducing

1. Download the CMS synthetic Medicare files (beneficiary, Part D events, carrier, inpatient, outpatient) and the FDA NDC directory files (current and excluded) into `data/`.
2. Install dependencies: `pip install -r requirements.txt`
3. Run `notebooks/rxnav_lookup.py` to fetch RxNav status for NDCs not found in the FDA files.
4. Run `notebooks/Analysis.ipynb` top to bottom. It builds the DuckDB database, the cohort, and the outcome tables.

## What would change with real claims

- Much larger cohorts, and therefore more statistical power
- Many more drug classes
- Real coding noise instead of synthetic artifacts
- With open claims, incomplete capture: you don't see every fill a patient makes, which directly affects PDC

## Hardest part

Drug mapping. The current FDA directory covered only 14% of fills, and finding sources for discontinued NDCs took three steps. It's also where a mistake would quietly corrupt everything downstream, so it had to be right.
