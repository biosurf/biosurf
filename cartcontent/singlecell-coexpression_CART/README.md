# HER2/ERBB2 Subclonal co-expression

Per-cell analysis of **HER2 (ERBB2) transcript isoform targetability** across three
SMART-seq2 single-cell RNA-seq datasets. For every malignant cell from a primary tumour,
each expressed ERBB2 isoform is classified by whether its protein product is predicted to
reach the **cell membrane** and whether it retains the **Trastuzumab** or **Pertuzumab**
binding epitope — yielding three categories per cell:

| Category | Meaning |
|---|---|
| **Membrane epi+** | Membrane-localised isoform that retains the drug epitope — targetable |
| **Secreted epi+** | Extracellular/secreted isoform retaining the epitope — potential decoy/antigen sink |
| **Non-targetable** | Isoform lacking membrane localisation, the epitope, or both |

## Datasets

| GEO | Cancer | Source | Cells quantified | Cells analysed |
|---|---|---|---|---|
| GSE84465 | Glioblastoma | Darmanis et al. | 3589 | **913** |
| GSE158631 | Stomach adenocarcinoma | Jeong et al. | 94 | **60** |
| GSE75688 | Breast cancer | Chung et al. 2017 | 563 | **171** |

Analysed cells are QC-passing **malignant cells from primary tumour samples** (selection
recipe below). Quantification used **kallisto** against **GENCODE v23**.

## Quick start

Requires R ≥ 4.5 with `readr`, `dplyr`, `tidyr`, `stringr`, `tibble`, `data.table`,
`pheatmap`, `gridExtra`, `grid`, `forcats`. Optionally `inkscape` on `PATH` for
text-preserving SVG export (a cairo fallback is used if absent).

```bash
cd singlecell-coexpression_CART

Rscript scripts/primary_malignant_cell_selection.R   # cohort reconstruction + audit tables
Rscript scripts/build_erbb2_matrices.R               # per-dataset ERBB2 count matrices
Rscript scripts/generate_heatmaps.R                  # figures + expression report
```

Everything needed is in this repository — **no external data downloads are required**.
Steps 1 and 2 are independent (both re-derive the cohort from source metadata), so step 2
can be run without step 1. Step 3 consumes step 2's output.

## Pipeline

```
  inputs/metadata/            inputs/qc_processed/
  (SRA metadata, malignancy)  (per-cell QC metrics)
            │                          │
            └──────────┬───────────────┘
                       ▼
        primary_malignant_cell_selection.R          [lib_selection.R]
                       │
                       ├──► inputs/selected_cells/*/selected_srr.txt
                       └──► outputs/tables/  (audit + stepwise counts)

  inputs/erbb2_abundance/    inputs/transcript_annotations/
  (ERBB2 est_counts)         (erbb2_P_T_presence — defines the 12-tx panel)
            │                          │
            └──────────┬───────────────┘
                       ▼
             build_erbb2_matrices.R                 [lib_selection.R]
                       │
                       └──► inputs/selected_cells/*/ERBB2_PATIENT_COUNTS_{matrix,annotation}.tsv
                                          │
  inputs/transcript_annotations/          │
  (deeploc2-1 + erbb2_P_T_presence)       │
            └──────────┬─────────────────-┘
                       ▼
               generate_heatmaps.R
                       │
                       └──► outputs/heatmaps/  (4 panels × png/pdf/svg/ai + report)
```

## Repository layout

```
inputs/
  metadata/                    source annotation, one set per dataset
  qc_processed/                per-cell QC metrics + the reference cohort
  erbb2_abundance/             ERBB2 rows of the kallisto transcript abundance table
  transcript_annotations/      isoform localisation + drug-epitope reference tables
  selected_cells/              GENERATED — cohort SRR lists + ERBB2 count matrices
outputs/
  tables/                      GENERATED — selection audit trail
  heatmaps/                    GENERATED — figures + expression statistics report
  logs/                        GENERATED — run logs
scripts/                       see "Scripts" below
```

## Scripts

| Script | Role |
|---|---|
| `lib_selection.R` | **Library, not run directly.** Shared paths, dataset config, and the `select_cells()` selection recipe. Sourced by the two R scripts below. |
| `primary_malignant_cell_selection.R` | Re-derives the malignant primary-tumour cohort from metadata + QC metrics; writes the SRR lists and the full per-cell audit trail. |
| `build_erbb2_matrices.R` | Extracts the 12 ERBB2 panel transcripts × selected cells from the abundance slices; writes the count matrices used for plotting.|
| `generate_heatmaps.R` | Builds the four combined-panel heatmaps and the expression statistics report. Accepts `--labels` to add A/B/C panel letters. |
| `build_breast_malignant_annotation.py` | **Run once; its output is already committed.** Rebuilds `GSE75688_malignant_annotation.csv` by joining the local SRA metadata to two GEO supplementary files. Requires outbound HTTPS to `ftp.ncbi.nlm.nih.gov`. |

## File reference

### `inputs/metadata/` — source annotation

All five cover the **complete** cell universe of their dataset, not a filtered subset.

### `inputs/qc_processed/<GSE>/` — quality control

QC thresholds applied upstream: **≥ 200 detected genes**, **mitochondrial fraction ≤ 15 %**,
and **total counts ≥ the 5th percentile computed within each group** (not globally — this
is why the QC gate takes the union across groupings).

### `inputs/erbb2_abundance/<GSE>/transcript_abundance_ERBB2.tsv`

The ERBB2 rows extracted from the post-kallisto
merged transcript abundance table, carrying `<SRR>_TPM` and `<SRR>_counts` columns for
every cell in the dataset. `build_erbb2_matrices.R` reads `est_counts` from here.

These slices exist so the repository is self-contained.

### `inputs/transcript_annotations/`

| File | Rows | Description |
|---|---|---|
| `erbb2_P_T_presence_by_transcript.csv` | 12 | **Defines the analysis panel and the figure row order.** Per transcript, whether each Pertuzumab (`P1,P2`) and Trastuzumab (`T1,T2,T3`) epitope sub-region is present, plus the `Pertuzumab`/`Trastuzumab` summary calls used for classification. Curated by hand. |
| `deeploc2-1_result_ERBB2.csv` | 12 | Raw DeepLoc 2.1 output per ERBB2 protein isoform. `generate_heatmaps.R` maps `Localizations` containing `Cell membrane` → **Membrane**, `Extracellular` → **Secreted**, otherwise **Other**. |
| `Homo_sapiens_Gene_Summary_ERBB2_V23.csv` | 22 | Ensembl transcript table for ERBB2 in GENCODE v23 (length, biotype, protein, CCDS). Reference/provenance only. |

### `inputs/selected_cells/<GSE>/` — generated

| File | Description |
|---|---|
| `selected_srr.txt` | The final SRR list (913 / 60 / 171 lines). Written by `primary_malignant_cell_selection.R` as a human-readable record; no script consumes it. |
| `ERBB2_PATIENT_COUNTS_matrix.tsv` | 12 transcripts × selected cells, kallisto `est_counts`. Columns are `<SRR>_counts`, ordered by (patient, SRR); rows follow the panel order. |
| `ERBB2_PATIENT_COUNTS_annotation.tsv` | `sample → label` map assigning each cell column to its patient, used for heatmap column grouping. |

### `outputs/`

| Path | Description |
|---|---|
| `tables/<GSE>_selection_audit.csv` | Per-cell flags across the **entire** quantified universe — `is_quantified`, `pass_qc`, `is_primary`, `malignant_call`, `selected` — so any cell's inclusion or exclusion can be traced. |
| `tables/selection_stepwise_counts.csv` | Cell and sample counts after each filter step, for all three datasets. |
| `heatmaps/Combined_Panel_{Pertuzumab,Trastuzumab}_SharedLegend_{all_cells,expressed_only}.{png,pdf,svg,ai}` | The four combined panels in four formats. |
| `heatmaps/ERBB2_expression_report.{csv,txt}` | Per-dataset expression and targetability statistics. |
| `logs/` | Run logs. |


## Data availability

Raw sequencing data are not redistributed here. FASTQ/SRA data are available from GEO under
accessions **GSE84465**, **GSE158631** and **GSE75688**.