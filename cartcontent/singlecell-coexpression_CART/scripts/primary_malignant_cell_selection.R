#!/usr/bin/env Rscript
# primary_malignant_cell_selection.R
# -----------------------------------------------------------------------------
# Re-derives the cell selection: malignant tumour cells derived from
# PRIMARY tumour samples (not merely any cell from primary-tumour tissue).
#
# Reads upstream inputs (per-dataset SRA metadata + qc_metrics_all_groups.csv
# + GSE75688 malignant annotation) and re-derives the cohort from scratch. 
# Writes:
#   outputs/tables/<GSE>_selection_audit.csv        per-cell flags (full universe)
#   outputs/tables/selection_stepwise_counts.csv    before/after each filter (cells & samples)
#   inputs/selected_cells/<GSE>/selected_srr.txt     final SRR list per dataset
#   outputs/logs/primary_malignant_cell_selection.log
# -----------------------------------------------------------------------------
suppressPackageStartupMessages(library(dplyr))
args_self <- sub("^--file=", "", commandArgs(FALSE)[grep("^--file=", commandArgs(FALSE))])
source(file.path(dirname(args_self), "lib_selection.R"))

dir.create(file.path(OUTPUTS, "tables"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(OUTPUTS, "logs"),   recursive = TRUE, showWarnings = FALSE)
logf <- file.path(OUTPUTS, "logs", "primary_malignant_cell_selection.log")
log_con <- file(logf, open = "wt")
say <- function(...) { msg <- sprintf(...); cat(msg, "\n"); cat(msg, "\n", file = log_con) }

say("== primary_malignant_cell_selection.R ==")
say("run at    = %s", format(Sys.time()))
say("")

all_steps <- list()
failures  <- character(0)

for (gse in DATASETS) {
  say("---- %s (%s) ----", gse, DATASET_LABEL[gse])
  res  <- select_cells(gse)
  steps<- selection_steps(res)
  all_steps[[gse]] <- steps

  # per-cell audit table
  audit_path <- file.path(OUTPUTS, "tables", paste0(gse, "_selection_audit.csv"))
  readr::write_csv(res$audit, audit_path)

  # final selected SRR list
  dir.create(file.path(INPUTS, "selected_cells", gse), recursive = TRUE, showWarnings = FALSE)
  srr_path <- file.path(INPUTS, "selected_cells", gse, "selected_srr.txt")
  writeLines(sort(unique(res$selected)), srr_path)

  # print the stepwise table
  for (i in seq_len(nrow(steps)))
    say("  %-18s %-58s cells=%-6d samples=%d",
        steps$step[i], steps$criterion[i], steps$n_cells[i], steps$n_samples[i])

  # ---- assertion: reconstruction == reference cohort ----
  reference <- reference_cohort(gse)
  got       <- unique(res$selected)
  only_recon     <- setdiff(got, reference)
  only_reference <- setdiff(reference, got)
  if (length(only_recon) == 0 && length(only_reference) == 0) {
    say("  [OK] reconstruction reproduces reference cohort EXACTLY (n=%d)", length(got))
  } else {
    say("  [FAIL] mismatch vs reference: reconstructed=%d reference=%d only_in_recon=%d only_in_reference=%d",
        length(got), length(reference), length(only_recon), length(only_reference))
    failures <- c(failures, gse)
  }
  say("")
}

steps_all <- dplyr::bind_rows(all_steps)
readr::write_csv(steps_all, file.path(OUTPUTS, "tables", "selection_stepwise_counts.csv"))
say("wrote outputs/tables/selection_stepwise_counts.csv")

close(log_con)
if (length(failures)) {
  stop("Selection reconstruction did NOT reproduce reference cohort for: ",
       paste(failures, collapse = ", "),
       " — see ", logf)
}
cat("\nSELECTION RECONSTRUCTION OK for all datasets.\n")
