# lib_selection.R
# -----------------------------------------------------------------------------
# Shared configuration + the reconstructed "malignant primary-tumor cell"
# selection recipe for the HER2 subclonal co-expression analysis.
#
# Datasets:
#   GSE84465  Glioblastoma            (Darmanis et al.)
#   GSE158631 Stomach adenocarcinoma  (Jeong et al.)
#   GSE75688  Breast cancer           (Chung et al. 2017)
#
# Selection recipe (EXACT reproduction of the reference cohorts 913/60/171),
# derived only from upstream inputs (metadata + qc_metrics), independent of the
# reference qc_processed table so the reproduction can be asserted as a check.
# -----------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(readr); library(dplyr); library(stringr); library(tidyr); library(tibble)
})

# ---- paths -------------------------------------------------------------------
.script_path <- function() {
  a <- commandArgs(FALSE)
  f <- sub("^--file=", "", a[grep("^--file=", a)])
  if (length(f)) normalizePath(f) else NA_character_
}
REPO <- {
  sp <- .script_path()
  if (!is.na(sp)) normalizePath(file.path(dirname(sp), "..")) else normalizePath(getwd())
}
INPUTS  <- file.path(REPO, "inputs")
OUTPUTS <- file.path(REPO, "outputs")

DATASETS <- c("GSE84465", "GSE158631", "GSE75688")
DATASET_LABEL <- c(GSE84465 = "Glioblastoma",
                   GSE158631 = "Stomach adenocarcinoma",
                   GSE75688  = "Breast cancer")

# ---- small helpers -----------------------------------------------------------
read_meta <- function(path) readr::read_csv(path, col_types = cols(.default = "c"), show_col_types = FALSE)

# QC gate: a cell passes QC if it is stage=="After" in ANY qc grouping (the union
# reproduces the reference counts exactly; per-group depth 5th-pct varies slightly).
qc_pass_set <- function(gse) {
  qm <- read_meta(file.path(INPUTS, "qc_processed", gse, "qc_metrics_all_groups.csv"))
  unique(qm$srr_code[qm$stage == "After"])
}

# quantified universe = every cell that entered QC (any stage / group)
qc_all_set <- function(gse) {
  qm <- read_meta(file.path(INPUTS, "qc_processed", gse, "qc_metrics_all_groups.csv"))
  unique(qm$srr_code)
}

# reference cohort (ground truth to reproduce) = distinct srr in qc_processed
reference_cohort <- function(gse) {
  qp <- read_meta(file.path(INPUTS, "qc_processed", gse, "qc_processed_all_groups.csv"))
  unique(qp$srr_code)
}

# the ERBB2 v23 transcripts actually used (panel is DEFINED by the epitope reference table)
erbb2_transcripts <- function() {
  ep <- read_meta(file.path(INPUTS, "transcript_annotations",
                            "erbb2_P_T_presence_by_transcript.csv"))
  unique(ep$ensembl_transcript_id)
}

# -----------------------------------------------------------------------------
# select_cells(gse): returns a per-cell audit table (all quantified cells with
# annotation + boolean flags) plus the final selected srr vector.
# Every flag is derived ONLY from metadata + qc_metrics (upstream inputs).
# -----------------------------------------------------------------------------
select_cells <- function(gse) {
  qc_pass <- qc_pass_set(gse)
  quant   <- qc_all_set(gse)

  if (gse == "GSE84465") {
    m <- read_meta(file.path(INPUTS, "metadata", "GSE84465_metadata.csv"))
    df <- tibble(
      srr_code       = m$Run,
      patient        = m$Patient_ID,
      tissue         = m$tissue,
      annotation     = m$cell_type,          # author label: Neoplastic / Immune cell / OPC / ...
      is_quantified  = m$Run %in% quant,
      pass_qc        = m$Run %in% qc_pass,
      is_primary     = m$tissue == "Tumor",  # Tumor core vs Periphery
      malignant_call = ifelse(m$cell_type == "Neoplastic", "malignant", "non-malignant"),
      has_malignancy_annotation = TRUE
    )

  } else if (gse == "GSE158631") {
    m   <- read_meta(file.path(INPUTS, "metadata", "GSE158631_metadata.csv"))
    map <- read_meta(file.path(INPUTS, "metadata", "GSE158631_sample_SRR.csv"))
    pat <- setNames(map$patient, map$`Sample Name`)
    df <- tibble(
      srr_code       = m$Run,
      patient        = unname(pat[m$`Sample Name`]),
      tissue         = m$source_name,        # "tumor tissue" / "lymph node"
      annotation     = NA_character_,        # NO per-cell malignancy annotation exists
      is_quantified  = m$Run %in% quant,
      pass_qc        = m$Run %in% qc_pass,
      is_primary     = tolower(str_trim(m$source_name)) == "tumor tissue",
      malignant_call = NA_character_,        # cannot be determined -> tissue-level only
      has_malignancy_annotation = FALSE
    )

  } else if (gse == "GSE75688") {
    a <- read_meta(file.path(INPUTS, "metadata", "GSE75688_malignant_annotation.csv"))
    patient <- str_extract(a$cell_title, "^BC[0-9]+")
    is_replicate <- str_detect(coalesce(a$cell_title, ""), "BC09_Re") |
                    str_detect(coalesce(a$gsm, ""), "BC09_Re")
    df <- tibble(
      srr_code       = a$srr_code,
      patient        = patient,
      tissue         = a$site,               # "primary breast cancer" / "metastatic breast cancer"
      annotation     = a$fine_type,          # Tumor / Immune / Stromal (from inferred CNV, index2)
      is_quantified  = a$srr_code %in% quant,
      pass_qc        = a$srr_code %in% qc_pass,
      is_primary     = str_detect(tolower(coalesce(a$site, "")), "primary"),
      # malignant = single-cell (not Bulk) AND inferred-CNV Tumor AND not the BC09 replicate batch
      malignant_call = ifelse(a$sample_type == "SC" & a$malignant == "Tumor" & !is_replicate,
                              "malignant", "non-malignant"),
      has_malignancy_annotation = TRUE,
      sample_type    = a$sample_type,
      is_replicate   = is_replicate
    )
  } else stop("unknown dataset ", gse)

  df$dataset <- gse
  # replace NA logicals safely
  for (col in c("is_quantified","pass_qc","is_primary"))
    df[[col]] <- ifelse(is.na(df[[col]]), FALSE, df[[col]])

  # final selection ------------------------------------------------------------
  if (gse == "GSE158631") {
    df$selected <- df$pass_qc & df$is_primary                      # tissue-level (no malignancy annot.)
  } else {
    df$selected <- df$pass_qc & df$is_primary & (df$malignant_call == "malignant")
  }
  df$selected <- ifelse(is.na(df$selected), FALSE, df$selected)

  list(audit = df, selected = df$srr_code[df$selected])
}

# stepwise before/after counts (cells and samples) for the audit log
selection_steps <- function(res) {
  d <- res$audit; gse <- d$dataset[1]
  .f <- function(mask) { mask[is.na(mask)] <- FALSE; mask }   # NA -> FALSE (no phantom rows)
  n <- function(mask) { mask <- .f(mask); length(unique(d$srr_code[mask])) }
  s <- function(mask) { mask <- .f(mask); length(unique(na.omit(d$patient[mask]))) }
  q  <- d$is_quantified
  qc <- q & d$pass_qc
  pt <- qc & d$is_primary
  mal <- d$selected                          # authoritative final selection (NA already coerced)
  tibble(
    dataset  = gse,
    step     = c("0_quantified","1_pass_QC","2_primary_tumor","3_malignant_final"),
    criterion= c("kallisto-quantified & QC-evaluated",
                 ">=200 genes, mito<=15%, depth>=5th pct (QC 'After')",
                 switch(gse, GSE84465="tissue == Tumor",
                             GSE158631="source_name == tumor tissue",
                             GSE75688="site == primary"),
                 switch(gse, GSE84465="cell_type == Neoplastic",
                             GSE158631="N/A - no per-cell malignancy annotation (tissue-level only)",
                             GSE75688="sample_type==SC & inferred-CNV==Tumor & not BC09_Re")),
    n_cells  = c(n(q), n(qc), n(pt), n(mal)),
    n_samples= c(s(q), s(qc), s(pt), s(mal))
  )
}
