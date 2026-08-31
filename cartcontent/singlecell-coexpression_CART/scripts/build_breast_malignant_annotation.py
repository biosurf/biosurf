#!/usr/bin/env python3
"""
Build a per-cell malignancy annotation for GSE75688 (breast cancer, Chung et al. 2017).

The SRA-derived metadata for GSE75688 carries only a SITE label
('primary breast cancer' / 'metastatic breast cancer') and no tumour/immune/stromal
classification. The original study DID classify every single cell by inferred CNV.
That per-cell label is published at GEO in GSE75688_final_sample_information.txt,
keyed by the cell title (e.g. 'BC01_02'), not by SRR.

This script reconstructs the SRR -> malignancy bridge:
    SRR (Run)            <- user SRA metadata
      -> GSM (Sample Name)   <- user SRA metadata
      -> cell title (BCxx_yy) <- GEO series matrix (!Sample_geo_accession / !Sample_title)
      -> malignant (index)    <- GSE75688_final_sample_information.txt

Output CSV columns: srr_code, gsm, cell_title, sample_type(SC/Bulk),
                    malignant(Tumor/nonTumor), fine_type(Tumor/Immune/Stromal), site

Usage:
    python3 build_breast_malignant_annotation.py \
        --metadata /path/GSE75688_metadata.csv \
        --out      /path/GSE75688_malignant_annotation.csv
(Downloads the two GEO files automatically; needs outbound HTTPS to ncbi.nlm.nih.gov.)
"""
import argparse, csv, gzip, io, os, sys, urllib.request

SERIES_URL = "https://ftp.ncbi.nlm.nih.gov/geo/series/GSE75nnn/GSE75688/matrix/GSE75688_series_matrix.txt.gz"
INFO_URL   = "https://ftp.ncbi.nlm.nih.gov/geo/series/GSE75nnn/GSE75688/suppl/GSE75688_final_sample_information.txt.gz"


def fetch_text(url):
    with urllib.request.urlopen(url, timeout=60) as r:
        return gzip.decompress(r.read()).decode("utf-8", "replace")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--metadata", required=True, help="user GSE75688_metadata.csv (has Run + Sample Name)")
    ap.add_argument("--out", required=True, help="output annotation CSV")
    a = ap.parse_args()

    # 1) user metadata: SRR -> GSM, and SRR -> site
    um = list(csv.DictReader(open(a.metadata)))
    srr2gsm  = {r["Run"]: r["Sample Name"] for r in um}
    srr2site = {r["Run"]: r["cell_type"]   for r in um}  # 'primary/metastatic breast cancer'

    # 2) GEO series matrix: GSM -> cell title
    series = fetch_text(SERIES_URL)
    titles = geos = None
    for ln in series.splitlines():
        if ln.startswith("!Sample_title"):
            titles = [x.strip('"') for x in ln.rstrip("\n").split("\t")[1:]]
        elif ln.startswith("!Sample_geo_accession"):
            geos = [x.strip('"') for x in ln.rstrip("\n").split("\t")[1:]]
    gsm2title = dict(zip(geos, titles))

    # 3) GEO per-cell labels: cell title -> (type, index, index2)
    info = {}
    rd = csv.DictReader(io.StringIO(fetch_text(INFO_URL)), delimiter="\t")
    for r in rd:
        info[r["sample"]] = (r["type"], r["index"], r["index2"])

    # 4) join
    rows = []
    for srr, gsm in srr2gsm.items():
        title = gsm2title.get(gsm, "")
        typ, idx, idx2 = info.get(title, ("NA", "NA", "NA"))
        rows.append(dict(srr_code=srr, gsm=gsm, cell_title=title,
                         sample_type=typ, malignant=idx, fine_type=idx2,
                         site=srr2site[srr]))

    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with open(a.out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["srr_code", "gsm", "cell_title",
                                          "sample_type", "malignant", "fine_type", "site"])
        w.writeheader(); w.writerows(rows)

    n_mal = sum(1 for r in rows if r["sample_type"] == "SC" and r["malignant"] == "Tumor")
    print(f"[OK] wrote {a.out}: {len(rows)} samples; "
          f"{n_mal} malignant single cells (any site).", file=sys.stderr)


if __name__ == "__main__":
    main()
