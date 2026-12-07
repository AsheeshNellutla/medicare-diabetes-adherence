"""
Look up NDCs not found in the FDA directory using the NLM RxNav API.
RxNav keeps the history of discontinued NDCs, so it covers older drugs.

Input:  data/unmatched_ndcs.csv   (one column: ndc11)
Output: data/rxnav_ndcs.csv       (ndc11, status, rxcui, concept_name)

Results are written row by row, so if the script stops,
rerunning it skips codes already looked up.
"""
import csv
import os
import time
import requests

BASE = os.path.expanduser("~/Desktop/claims-project/data")
IN_FILE = os.path.join(BASE, "unmatched_ndcs.csv")
OUT_FILE = os.path.join(BASE, "rxnav_ndcs.csv")
URL = "https://rxnav.nlm.nih.gov/REST/ndcstatus.json"

# Read the codes as text, so leading zeros are kept
with open(IN_FILE) as f:
    ndcs = [row["ndc11"] for row in csv.DictReader(f)]

# Skip codes already in the output file (resume after interruption)
done = set()
if os.path.exists(OUT_FILE):
    with open(OUT_FILE) as f:
        done = {row["ndc11"] for row in csv.DictReader(f)}

write_header = not os.path.exists(OUT_FILE)
session = requests.Session()

with open(OUT_FILE, "a", newline="") as f:
    writer = csv.writer(f)
    if write_header:
        writer.writerow(["ndc11", "status", "rxcui", "concept_name"])

    for i, ndc in enumerate(ndcs, 1):
        if ndc in done:
            continue

        # Up to 3 attempts per code, in case of a network hiccup
        data = {}
        for attempt in range(3):
            try:
                r = session.get(URL, params={"ndc": ndc}, timeout=10)
                if r.status_code == 200:
                    data = r.json().get("ndcStatus", {}) or {}
                    break
            except requests.RequestException:
                pass
            time.sleep(2)

        writer.writerow([
            ndc,
            data.get("status", ""),
            data.get("rxcui", ""),
            data.get("conceptName", ""),
        ])
        f.flush()

        # Stay under RxNav's limit of 20 requests per second
        time.sleep(0.06)

        if i % 500 == 0:
            print(f"{i} / {len(ndcs)} done")

print("Finished.")
