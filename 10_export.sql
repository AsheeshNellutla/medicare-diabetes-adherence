-- 10_export.sql
-- Export analysis tables to CSV for Python and Power BI.

COPY cohort      TO '/Users/asheesh/Desktop/claims-project/outputs/cohort.csv'      (HEADER);
COPY persistence TO '/Users/asheesh/Desktop/claims-project/outputs/persistence.csv' (HEADER);
COPY escalation  TO '/Users/asheesh/Desktop/claims-project/outputs/escalation.csv'  (HEADER);
COPY pdc         TO '/Users/asheesh/Desktop/claims-project/outputs/pdc.csv'         (HEADER);
COPY attrition   TO '/Users/asheesh/Desktop/claims-project/outputs/attrition.csv'   (HEADER);