#!/usr/bin/env Rscript
# build_erbb2_matrices.R
# -----------------------------------------------------------------------------
# Rebuilds the per-dataset ERBB2 PATIENT COUNTS matrices END-TO-END from the
# reconstructed malignant primary-tumour selection (canonical = reconstruction).
#
# For each dataset it:
#   1. reads the selected SRR list (from primary_malignant_cell_selection.R),
#   2. extracts the ERBB2 v23 panel transcripts x selected cells from the per-dataset
#      ERBB2 abundance slice in inputs/erbb2_abundance/ (est_counts). The slice is the
#      ERBB2 rows of the post-kallisto merged transcript-abundance table, carrying all
#      quantified cells, so no external multi-GB data is needed to rebuild the matrices.
#   3. writes inputs/selected_cells/<GSE>/ERBB2_PATIENT_COUNTS_{matrix,annotation}.tsv,
#   4. asserts the rebuilt cell set reproduces the reference malignant cohort recorded
#      in qc_processed_all_groups.csv. Any mismatch is reported and raised as an error.
#
# Transcript row order follows the panel definition in
# inputs/transcript_annotations/erbb2_P_T_presence_by_transcript.csv.
#
# Writes ONLY inputs/selected_cells/<GSE>/ERBB2_PATIENT_COUNTS_{matrix,annotation}.tsv;
# checks are reported to stdout and the script exits non-zero on any failure.
# -----------------------------------------------------------------------------
suppressPackageStartupMessages({ library(dplyr); library(tidyr); library(readr) })
args_self <- sub("^--file=", "", commandArgs(FALSE)[grep("^--file=", commandArgs(FALSE))])
source(file.path(dirname(args_self), "lib_selection.R"))

say <- function(...) cat(sprintf(...), "\n")

ids <- erbb2_transcripts()
say("== build_erbb2_matrices.R ==  %s", format(Sys.time()))
say("ERBB2 transcripts (n=%d): %s", length(ids), paste(ids, collapse = ", "))
say("")

extract_erbb2 <- function(merged) {
  # target_id in the merged file is the full GENCODE header
  # (e.g. "ENST00000578199.5|ENSG00000141736.13|OTT...|..."); the panel and
  # annotation tables use the bare accession, so we match on a word boundary then strip.
  hdr <- strsplit(readLines(merged, n = 1L), "\t", fixed = TRUE)[[1]]
  pat <- paste0("^(", paste(ids, collapse = "|"), ")\\b")
  tmp <- tempfile(fileext = ".tsv")
  st  <- system2("grep", c("-P", shQuote(pat), shQuote(merged)), stdout = tmp)
  sub <- read.table(tmp, sep = "\t", header = FALSE, quote = "",
                    stringsAsFactors = FALSE, check.names = FALSE)
  unlink(tmp)
  colnames(sub) <- hdr
  sub$target_id <- stringr::str_extract(sub$target_id, "^ENST[0-9]+")  # bare accession
  sub
}

failures <- character(0)

for (gse in DATASETS) {
  say("---- %s (%s) ----", gse, DATASET_LABEL[gse])
  audit <- select_cells(gse)$audit
  sel   <- audit %>% filter(selected) %>% distinct(srr_code, patient)
  sel_cols <- paste0(sel$srr_code, "_counts")
  say("selected cells: %d ; samples: %d", nrow(sel), dplyr::n_distinct(sel$patient))

  merged <- file.path(INPUTS, "erbb2_abundance", gse, "transcript_abundance_ERBB2.tsv")
  if (!file.exists(merged)) stop("missing ERBB2 abundance slice: ", merged)
  sub <- extract_erbb2(merged)

  # sanity: all panel transcripts present, all selected count-columns present
  miss_tx  <- setdiff(ids, sub$target_id)
  miss_col <- setdiff(sel_cols, colnames(sub))
  if (length(miss_tx))  { say("  [FAIL] transcripts missing from merged: %s", paste(miss_tx, collapse=",")); failures <- c(failures, gse) }
  if (length(miss_col)) { say("  [FAIL] %d selected cells missing count-columns in merged (e.g. %s)",
                              length(miss_col), paste(head(miss_col,3), collapse=",")); failures <- c(failures, gse) }

  # ---- (A) HARD requirement: rebuilt cell-set reproduces the reference malignant cohort
  reference_srr <- reference_cohort(gse)
  rebuilt_srr   <- sel$srr_code
  if (!setequal(rebuilt_srr, reference_srr)) {
    say("  [FAIL] rebuilt cell-set != reference malignant cohort (rebuilt=%d reference=%d)",
        length(rebuilt_srr), length(reference_srr)); failures <- c(failures, gse)
  } else {
    say("  [OK] rebuilt cell-set reproduces reference malignant cohort exactly (n=%d)", length(rebuilt_srr))
  }

  # order: transcript rows follow the panel definition; columns by (patient, srr)
  tx_order <- ids

  sel      <- sel %>% arrange(patient, srr_code)
  col_order<- paste0(sel$srr_code, "_counts")
  mat <- sub[match(tx_order, sub$target_id), c("target_id", col_order), drop = FALSE]

  # write the rebuilt matrix + annotation (canonical inputs for plotting)
  outdir <- file.path(INPUTS, "selected_cells", gse); dir.create(outdir, showWarnings = FALSE, recursive = TRUE)
  write.table(mat, file.path(outdir, "ERBB2_PATIENT_COUNTS_matrix.tsv"),
              sep = "\t", quote = FALSE, row.names = FALSE)
  anno <- tibble(sample = col_order, label = sel$patient)
  write.table(anno, file.path(outdir, "ERBB2_PATIENT_COUNTS_annotation.tsv"),
              sep = "\t", quote = FALSE, row.names = FALSE)

  say("  wrote %s/ERBB2_PATIENT_COUNTS_{matrix,annotation}.tsv (%d tx x %d cells)",
      file.path("inputs/selected_cells", gse), length(tx_order), length(col_order))
  say("")
}

if (length(failures)) stop("ERBB2 matrix rebuild cohort mismatch for: ",
                           paste(unique(failures), collapse = ", "))
cat("ERBB2 MATRIX REBUILD OK: malignant cohort reproduced (913/60/171).\n")
