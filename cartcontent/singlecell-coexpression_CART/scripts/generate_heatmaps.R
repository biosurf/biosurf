#!/usr/bin/env Rscript
# ==============================================================================
# ERBB2 3-Category Heatmap Pipeline (Combined Panel - Shared Legend)
# Generates BOTH heatmap types (all cells & expressed-only) + Statistics Report
# ==============================================================================
#
# DESCRIPTION
# -----------
# This pipeline classifies single-cell ERBB2 (HER2) transcript expression into
# three categories based on isoform localisation (DeepLoc2) and drug-epitope
# presence (Pertuzumab / Trastuzumab):
#
#   1. Membrane epi+   – membrane-bound isoforms containing the drug epitope
#   2. Secreted epi+   – secreted isoforms containing the drug epitope
#   3. Non-targetable  – all remaining isoforms (no epitope or other localisation)
#
# For each drug it produces:
#   • A combined three-panel heatmap showing ONLY cells with detected HER2
#   • A combined three-panel heatmap showing ALL cells (including non-expressing)
#   • A summary statistics report (CSV + formatted TXT)
#
# ------------------------------------------------------------------------------
# HOW TO RUN
# ------------------------------------------------------------------------------
#
#   Run from the repository root:
#
#   # Option A - without panel labels (default):
#   Rscript scripts/generate_heatmaps.R
#
#   # Option B - with A, B, C panel labels:
#   Rscript scripts/generate_heatmaps.R --labels
#
#   # Option C - make executable first:
#   chmod +x scripts/generate_heatmaps.R
#   ./scripts/generate_heatmaps.R              # no labels
#   ./scripts/generate_heatmaps.R --labels     # with labels
#
# No other command-line arguments are needed, and no paths need editing: all
# inputs and outputs are resolved relative to this script's own location.
#
# ------------------------------------------------------------------------------
# R DEPENDENCIES
# ------------------------------------------------------------------------------
# Install any missing packages before running:
#
#   install.packages(c("dplyr", "tidyr", "readr", "stringr", "tibble",
#                      "data.table", "pheatmap", "grid", "gridExtra", "forcats"))
#
# ------------------------------------------------------------------------------
# INPUT FILES
# ------------------------------------------------------------------------------
#
# 1. Per-dataset expression matrices (one per cancer type):
#      <dataset_path>/ERBB2_PATIENT_COUNTS_matrix.tsv
#        - Tab-separated. First column "target_id" holds Ensembl transcript IDs
#          (optionally with version suffix, e.g. ENST00000584450.5).
#        - Remaining columns are cell/sample barcodes; values are read counts.
#
#      <dataset_path>/ERBB2_PATIENT_COUNTS_annotation.tsv
#        - Tab-separated with at least two columns:
#            sample  – cell barcode (must match column names in the matrix)
#            label   – patient or subtype identifier used for grouping rows
#
# 2. DeepLoc2 localisation reference:
#      DEEPLOC_FILE  (CSV)
#        - Must contain columns: Protein_ID (format "<transcript_id>_<extra>"),
#          Localizations (free text; matched for "Cell membrane" / "Extracellular")
#
# 3. Epitope presence reference:
#      PT_PRESENCE_FILE  (CSV)
#        - Must contain columns: ensembl_transcript_id, Pertuzumab, Trastuzumab
#        - Pertuzumab/Trastuzumab values: "present", "non-present", or NA
#
# All paths are defined in Section 5 below.
#
# ------------------------------------------------------------------------------
# OUTPUT FILES  (saved to RESULTS_DIR)
# ------------------------------------------------------------------------------
#
# Heatmaps (PNG, 1000 dpi):
#   Combined_Panel_Pertuzumab_SharedLegend_expressed_only.png
#   Combined_Panel_Trastuzumab_SharedLegend_expressed_only.png
#   Combined_Panel_Pertuzumab_SharedLegend_all_cells.png
#   Combined_Panel_Trastuzumab_SharedLegend_all_cells.png
#
# Statistics report:
#   ERBB2_expression_report.csv   – machine-readable (one column per cancer type)
#   ERBB2_expression_report.txt   – human-readable formatted table
#
#   Report metrics per cancer type:
#     1. Number of patients (unique labels) and total cells analysed
#     2. % cells with non-detectable HER2 (no ERBB2 transcript expressed)
#     3. % cells expressing only secreted isoforms with Pertuzumab epitope
#     4. % cells expressing only secreted isoforms with Trastuzumab epitope
#     5. % cells with ≥1 membrane-bound isoform with Pertuzumab epitope
#     6. % cells with ≥1 membrane-bound isoform with Trastuzumab epitope
#     7. % cells with non-targetable isoforms only (Pertuzumab)
#     8. % cells with non-targetable isoforms only (Trastuzumab)
#
# ==============================================================================

# ------------------------------------------------------------------------------
# 0) Parse command-line arguments
# ------------------------------------------------------------------------------
args <- commandArgs(trailingOnly = TRUE)
SHOW_PANEL_LABELS <- "--labels" %in% tolower(args)

if (SHOW_PANEL_LABELS) {
  message("Panel labels (A, B, C, ...) enabled via --labels flag.")
} else {
  message("Panel labels disabled (pass --labels to enable).")
}

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(readr)
  library(stringr)
  library(tibble)
  library(data.table)
  library(pheatmap)
  library(grid)
  library(gridExtra)
  library(forcats)
})

# ------------------------------------------------------------------------------
# 1) Helper Functions
# ------------------------------------------------------------------------------
clean_ids <- function(ids) {
  ids %>%
    stringr::str_split_i(pattern = "\\|", i = 1) %>%
    stringr::str_remove("\\.\\d+$") %>%
    as.character()
}

load_one <- function(prefix) {
  mat_file  <- paste0(prefix, "_matrix.tsv")
  anno_file <- paste0(prefix, "_annotation.tsv")
  if (!file.exists(mat_file) || !file.exists(anno_file)) stop("Missing files: ", prefix)

  mat_df <- readr::read_tsv(mat_file, show_col_types = FALSE)
  anno   <- readr::read_tsv(anno_file, show_col_types = FALSE)

  mat <- as.matrix(mat_df[, setdiff(names(mat_df), "target_id"), drop = FALSE])
  clean_rownames <- clean_ids(mat_df$target_id)

  if (anyDuplicated(clean_rownames)) {
    df_tmp <- as.data.frame(mat, check.names = FALSE)
    df_tmp$tx_id <- clean_rownames
    df_collapsed <- df_tmp %>%
      group_by(tx_id) %>%
      summarise(across(everything(), ~ mean(.x, na.rm = TRUE)), .groups = "drop")
    mat <- as.matrix(df_collapsed[, setdiff(names(df_collapsed), "tx_id"), drop = FALSE])
    rownames(mat) <- df_collapsed$tx_id
  } else {
    rownames(mat) <- clean_rownames
  }

  storage.mode(mat) <- "double"
  mat[is.na(mat)] <- 0
  anno <- anno %>%
    mutate(sample = as.character(sample), label = as.character(label)) %>%
    distinct(sample, .keep_all = TRUE)
  list(mat = mat, anno = anno)
}

build_threecat_counts <- function(M_counts, deeploc_tx_class, pt_presence, drug, threshold = 0) {
  rownames(M_counts) <- clean_ids(rownames(M_counts))
  tx_anno <- tibble(transcript = rownames(M_counts)) %>%
    left_join(deeploc_tx_class, by = "transcript") %>%
    mutate(deeploc_class = replace_na(as.character(deeploc_class), "Other"))

  if (!is.null(pt_presence)) tx_anno <- left_join(tx_anno, pt_presence, by = "transcript")

  if (!(drug %in% names(tx_anno))) {
    tx_anno[[drug]] <- factor("unknown", levels = c("present", "non-present", "unknown"))
  } else {
    tx_anno[[drug]] <- as.character(tx_anno[[drug]])
    tx_anno[[drug]][is.na(tx_anno[[drug]])] <- "unknown"
  }

  Mt     <- t(M_counts)
  Mt_bin <- (Mt > threshold) * 1L

  idx_mem <- which(tx_anno$deeploc_class == "Membrane" & tx_anno[[drug]] == "present")
  idx_sec <- which(tx_anno$deeploc_class == "Secreted" & tx_anno[[drug]] == "present")
  idx_non <- setdiff(seq_len(nrow(tx_anno)), union(idx_mem, idx_sec))

  counts3 <- cbind(
    `Membrane epi+`  = if (length(idx_mem)) rowSums(Mt_bin[, idx_mem, drop = FALSE]) else rep(0, nrow(Mt_bin)),
    `Secreted epi+`  = if (length(idx_sec)) rowSums(Mt_bin[, idx_sec, drop = FALSE]) else rep(0, nrow(Mt_bin)),
    `Non-targetable` = if (length(idx_non)) rowSums(Mt_bin[, idx_non, drop = FALSE]) else rep(0, nrow(Mt_bin))
  )
  list(
    counts = counts3,
    sizes  = c(`Membrane epi+` = length(idx_mem),
               `Secreted epi+` = length(idx_sec),
               `Non-targetable` = length(idx_non))
  )
}

# ------------------------------------------------------------------------------
# 1b) PUBLICATION TYPOGRAPHY & CANVAS
#     Journals shrink a figure to column width, so what matters is font size
#     RELATIVE to canvas size. These values push the type as large as the layout
#     allows: the canvas is deliberately near final print size so the type is not
#     scaled down at submission. Raise the FONT_* values and/or lower PANEL_W_IN
#     to make text larger still; if column headers start to collide, widen CELL_W.
# ------------------------------------------------------------------------------
FONT_BASE     <- 18    # pheatmap base -> legend labels, and panel title (x1.3)
FONT_ROW      <- 18    # patient / sample labels (pheatmap draws these on the right)
FONT_COL      <- 18    # the three category headers
FONT_SUPTITLE <- 28    # figure title across the top
FONT_LETTER   <- 32    # A/B/C panel letters (--labels)
CELL_W        <- 108   # heatmap column width, points. Must exceed the widest
                       # header line ("targetable", ~5 x FONT_COL) or headers collide.
PANEL_W_IN    <- 6.4   # canvas width per dataset panel, inches. Must fit
                       # 3*CELL_W of body + the row labels + margin.
LEGEND_W      <- 1.35  # legend column width, relative to 10 for the heatmap row
FIG_H_IN      <- 9     # canvas height, inches
PNG_DPI       <- 600   # raster resolution (600 dpi exceeds every journal minimum)

# Category headers wrapped so no single line outruns CELL_W; keeps the type big.
COL_LABELS <- c(
  `Membrane epi+`  = "Membrane\nepi+",
  `Secreted epi+`  = "Secreted\nepi+",
  `Non-targetable` = "Non-\ntargetable"
)

# ------------------------------------------------------------------------------
# 2) Heatmap Grob Generator
#    filter_expressed = TRUE  -> only cells with >=1 detected transcript (original)
#    filter_expressed = FALSE -> all cells
# ------------------------------------------------------------------------------
generate_heatmap_grob <- function(mat, anno, deeploc, pt, drug, title_text,
                                  threshold = 0.0001, show_legend = FALSE,
                                  filter_expressed = TRUE) {

  common <- intersect(colnames(mat), anno$sample)
  mat  <- mat[, common, drop = FALSE]
  anno <- anno %>% filter(sample %in% common)

  res    <- build_threecat_counts(mat, deeploc, pt, drug, threshold)
  counts <- res$counts
  sizes  <- res$sizes

  if (filter_expressed) {
    total_per_sample <- rowSums(counts)
    detected_samples <- names(total_per_sample[total_per_sample > 0])
  } else {
    detected_samples <- rownames(counts)
  }

  if (length(detected_samples) == 0) {
    return(textGrob(paste0(title_text, "\n(No samples)"),
                    gp = gpar(fontsize = 14, fontface = "bold")))
  }

  Mbin    <- (counts[detected_samples, , drop = FALSE] > 0) * 1L
  sort_df <- data.frame(
    sample = rownames(Mbin),
    label  = anno$label[match(rownames(Mbin), anno$sample)],
    total  = rowSums(Mbin)
  )
  ord   <- order(sort_df$label, -sort_df$total)
  Mplot <- Mbin[ord, , drop = FALSE]

  row_labs <- rep("", nrow(Mplot))
  runs     <- rle(as.character(sort_df$label[ord]))
  ends     <- cumsum(runs$lengths)
  mids     <- floor((c(1, head(ends, -1) + 1) + ends) / 2)
  row_labs[mids] <- runs$values

  cols           <- c("Membrane epi+", "Secreted epi+", "Non-targetable")
  Mplot          <- Mplot[, cols, drop = FALSE]
  colnames(Mplot) <- sprintf("%s\n(%d Tx)", COL_LABELS[cols], sizes[cols])

  p <- pheatmap::pheatmap(
    Mplot,
    cluster_rows    = FALSE, cluster_cols = FALSE,
    show_rownames   = TRUE,  labels_row   = row_labs,
    show_colnames   = TRUE,  angle_col    = 0,
    annotation_col  = NA,
    color           = c("#E0E0E0", "#B2182B"),
    breaks          = c(-0.5, 0.5, 1.5),
    legend          = show_legend,
    legend_breaks   = c(0, 1),
    legend_labels   = c("Not Detected", "Detected"),
    border_color    = "white",
    fontsize        = FONT_BASE,
    fontsize_row    = FONT_ROW,
    fontsize_col    = FONT_COL,
    cellwidth       = CELL_W,
    gaps_row        = ends[-length(ends)],
    gaps_col        = 2,
    main            = title_text,
    silent          = TRUE
  )
  return(p$gtable)
}

# ------------------------------------------------------------------------------
# 3) Panel Saving (Shared Legend)
#    show_panel_labels = TRUE  -> adds A, B, C, ... above each sub-panel
#    show_panel_labels = FALSE -> no labels (default)
# ------------------------------------------------------------------------------
save_shared_legend_panel <- function(drug_name, datasets_load, deeploc_tbl, pt_tbl,
                                     filter_expressed = TRUE, suffix = "",
                                     show_panel_labels = FALSE) {

  plot_list <- list()

  for (i in seq_len(nrow(datasets_load))) {
    ds <- datasets_load[i, ]
    d  <- load_one(file.path(ds$path, "ERBB2_PATIENT_COUNTS"))
    if (ds$name == "breast_cancer") {
      d$anno <- d$anno %>% filter(!str_detect(label, "LN"))
      d$mat  <- d$mat[, d$anno$sample, drop = FALSE]
    }
    plot_list[[ds$title]] <- generate_heatmap_grob(
      d$mat, d$anno, deeploc_tbl, pt_tbl, drug_name, ds$title,
      show_legend = FALSE, filter_expressed = filter_expressed
    )
  }

  # Extract shared legend from first dataset
  ds_tmp <- datasets_load[1, ]
  d_tmp  <- load_one(file.path(ds_tmp$path, "ERBB2_PATIENT_COUNTS"))
  temp_gt      <- generate_heatmap_grob(d_tmp$mat, d_tmp$anno, deeploc_tbl, pt_tbl,
                                        drug_name, "TEMP", show_legend = TRUE,
                                        filter_expressed = filter_expressed)
  legend_index <- which(temp_gt$layout$name == "legend")
  shared_legend <- temp_gt$grobs[[legend_index]]

  # Optionally add A, B, C labels
  if (show_panel_labels) {
    panel_labels <- LETTERS[seq_along(plot_list)]
    final_plots  <- lapply(seq_along(plot_list), function(i) {
      arrangeGrob(
        plot_list[[i]],
        top = textGrob(
          panel_labels[i],
          x = unit(0.02, "npc"), y = unit(0.98, "npc"),
          just = c("left", "top"),
          gp = gpar(fontsize = FONT_LETTER, fontfamily = "sans", fontface = "plain", col = "black")
        )
      )
    })
  } else {
    final_plots <- plot_list
  }

  heatmaps_combined <- arrangeGrob(grobs = final_plots, nrow = 1)

  base_name <- paste0("Combined_Panel_", drug_name, "_SharedLegend", suffix)
  W <- PANEL_W_IN * length(plot_list)
  H <- FIG_H_IN

  # identical layout drawn to each device
  draw_panel <- function() {
    grid.arrange(
      heatmaps_combined, shared_legend,
      ncol = 2, widths = c(10, LEGEND_W),
      top = textGrob(
        paste0("HER2 Subclonal co-expression - ", drug_name, "\n"),
        gp = gpar(fontsize = FONT_SUPTITLE, fontface = "bold")
      )
    )
  }

  # One layout, four files.
  render <- function(ext, open_device) {
    f <- file.path(RESULTS_DIR, paste0(base_name, ".", ext))
    open_device(f); draw_panel(); dev.off()
    message("  Saved: ", f)
    f
  }

  render("png", function(f) png(f, width = W, height = H, units = "in", res = PNG_DPI))

  # PDF keeps every label as live Helvetica text, so it is the master vector file.
  pdf_file <- render("pdf", function(f) pdf(f, width = W, height = H, useDingbats = FALSE))

  # SVG is converted FROM that PDF via Inkscape, because R's own cairo svg()
  # device outlines every glyph - the text would look right but could no longer
  # be selected, restyled or spell-checked. Fall back to cairo if Inkscape is absent.
  svg_file <- file.path(RESULTS_DIR, paste0(base_name, ".svg"))
  inkscape <- Sys.which("inkscape")
  svg_ok   <- FALSE
  if (nzchar(inkscape)) {
    st <- suppressWarnings(system2(
      inkscape,
      c(shQuote(pdf_file), "--export-type=svg",
        paste0("--export-filename=", shQuote(svg_file))),
      stdout = FALSE, stderr = FALSE))
    svg_ok <- identical(as.integer(st), 0L) && file.exists(svg_file)
  }
  if (!svg_ok) {
    svg(svg_file, width = W, height = H); draw_panel(); dev.off()
    message("  NOTE: Inkscape unavailable - SVG text is outlined, not editable.")
  }
  message("  Saved: ", svg_file)

  # Illustrator has no R device, but modern .ai files ARE PDF internally and
  # Illustrator opens a PDF-content .ai natively with the text still live.
  ai_file <- file.path(RESULTS_DIR, paste0(base_name, ".ai"))
  file.copy(pdf_file, ai_file, overwrite = TRUE)
  message("  Saved: ", ai_file)
}

# ------------------------------------------------------------------------------
# 4) Statistics Report Generator
# ------------------------------------------------------------------------------
compute_dataset_stats <- function(mat, anno, deeploc_tbl, pt_tbl, threshold = 0.0001) {
  # Align samples
  common <- intersect(colnames(mat), anno$sample)
  mat  <- mat[, common, drop = FALSE]
  anno <- anno %>% filter(sample %in% common)

  n_cells    <- ncol(mat)
  n_patients <- length(unique(anno$label))

  # Build 3-cat counts for each drug
  res_P <- build_threecat_counts(mat, deeploc_tbl, pt_tbl, "Pertuzumab",  threshold)
  res_T <- build_threecat_counts(mat, deeploc_tbl, pt_tbl, "Trastuzumab", threshold)
  cP <- res_P$counts
  cT <- res_T$counts

  # Non-detectable HER2: no transcript detected at all (drug-independent)
  total_P <- rowSums(cP)
  total_T <- rowSums(cT)
  non_detectable <- sum(total_P == 0 & total_T == 0)

  # Per-drug metrics
  calc_drug_metrics <- function(counts_mat) {
    mem <- counts_mat[, "Membrane epi+"]
    sec <- counts_mat[, "Secreted epi+"]
    non <- counts_mat[, "Non-targetable"]

    list(
      only_secreted_epi    = sum(sec > 0 & mem == 0),
      at_least_one_mem_epi = sum(mem > 0),
      non_targetable_only  = sum(non > 0 & mem == 0 & sec == 0)
    )
  }

  mP <- calc_drug_metrics(cP)
  mT <- calc_drug_metrics(cT)

  n_detectable <- n_cells - non_detectable   # cells with >=1 HER2 transcript detected

  pct_all  <- function(x) round(100 * x / n_cells,      2)   # % of ALL cells
  pct_expr <- function(x) round(100 * x / max(n_detectable, 1), 2)  # % of HER2+ cells only

  tibble(
    Metric = c(
      # ── Cell counts ────────────────────────────────────────────────────────
      "Number of patients (unique labels)",
      "Number of cells (total)",
      "Number of cells with detectable HER2 (>=1 transcript above threshold)",
      "Number of cells with no detectable HER2",

      # ── All-cells denominators (context) ───────────────────────────────────
      "% of ALL cells: non-detectable HER2 [no transcript above threshold; may reflect true absence, sub-detection expression, or technical dropout]",

      # ── Among HER2-expressing cells: Pertuzumab ────────────────────────────
      "% of HER2+ cells: >=1 membrane epi+ isoform (Pertuzumab) [cells expressing at least one membrane-localised isoform containing the pertuzumab epitope — in principle targetable]",
      "% of HER2+ cells: secreted epi+ only (Pertuzumab) [cells where all detected isoforms are secreted and epitope-containing — may act as decoy / antigen sink, not directly targetable on cell surface]",
      "% of HER2+ cells: non-targetable only (Pertuzumab) [cells where all detected isoforms lack the pertuzumab epitope or have non-membrane/non-secreted localisation — not targetable by pertuzumab]",

      # ── Among HER2-expressing cells: Trastuzumab ───────────────────────────
      "% of HER2+ cells: >=1 membrane epi+ isoform (Trastuzumab) [cells expressing at least one membrane-localised isoform containing the trastuzumab epitope — in principle targetable]",
      "% of HER2+ cells: secreted epi+ only (Trastuzumab) [cells where all detected isoforms are secreted and epitope-containing — may act as decoy / antigen sink, not directly targetable on cell surface]",
      "% of HER2+ cells: non-targetable only (Trastuzumab) [cells where all detected isoforms lack the trastuzumab epitope or have non-membrane/non-secreted localisation — not targetable by trastuzumab]"
    ),
    Value = c(
      n_patients,
      n_cells,
      n_detectable,
      non_detectable,

      pct_all(non_detectable),

      pct_expr(mP$at_least_one_mem_epi),
      pct_expr(mP$only_secreted_epi),
      pct_expr(mP$non_targetable_only),

      pct_expr(mT$at_least_one_mem_epi),
      pct_expr(mT$only_secreted_epi),
      pct_expr(mT$non_targetable_only)
    )
  )
}

generate_report <- function(datasets_load, deeploc_tbl, pt_tbl, results_dir) {

  all_stats <- list()

  for (i in seq_len(nrow(datasets_load))) {
    ds <- datasets_load[i, ]
    d  <- load_one(file.path(ds$path, "ERBB2_PATIENT_COUNTS"))
    if (ds$name == "breast_cancer") {
      d$anno <- d$anno %>% filter(!str_detect(label, "LN"))
      d$mat  <- d$mat[, d$anno$sample, drop = FALSE]
    }
    stats <- compute_dataset_stats(d$mat, d$anno, deeploc_tbl, pt_tbl)
    all_stats[[ds$title]] <- stats
  }

  # Wide-format table: one column per cancer type
  report_df <- all_stats[[1]] %>% select(Metric)
  for (nm in names(all_stats)) {
    report_df[[nm]] <- all_stats[[nm]]$Value
  }

  # --- Write CSV ---
  csv_path <- file.path(results_dir, "ERBB2_expression_report.csv")
  write_csv(report_df, csv_path)
  message("  Report CSV saved: ", csv_path)

  # --- Write readable text report ---
  txt_path <- file.path(results_dir, "ERBB2_expression_report.txt")
  sink(txt_path)
  cat("==============================================================================\n")
  cat("  ERBB2 (HER2) Isoform Expression Report\n")
  cat("==============================================================================\n\n")

  max_metric_len <- max(nchar(report_df$Metric))
  cancer_types   <- setdiff(names(report_df), "Metric")

  # Header
  cat(sprintf("%-*s", max_metric_len + 2, "Metric"))
  for (ct in cancer_types) cat(sprintf("  %18s", ct))
  cat("\n")
  cat(paste0(rep("-", max_metric_len + 2 + 20 * length(cancer_types)), collapse = ""), "\n")

  for (r in seq_len(nrow(report_df))) {
    cat(sprintf("%-*s", max_metric_len + 2, report_df$Metric[r]))
    for (ct in cancer_types) {
      val <- report_df[[ct]][r]
      cat(sprintf("  %18s", as.character(val)))
    }
    cat("\n")
  }
  cat("\n")
  cat("Note: 'only secreted epi+' = cell expresses secreted epitope-containing\n")
  cat("      isoforms but NO membrane epitope-containing isoforms for that drug.\n")
  cat("      'non-targetable only' = cell expresses ERBB2 but only through\n")
  cat("      isoforms lacking the drug epitope or not membrane/secreted.\n")
  cat("      '% non-detectable HER2' is drug-independent (no ERBB2 transcripts).\n")
  cat("==============================================================================\n")
  sink()
  message("  Report TXT saved: ", txt_path)

  invisible(report_df)
}

# ==============================================================================
# 5) MAIN EXECUTION
# ==============================================================================

# ------------------------------------------------------------------------------
# Self-contained paths: everything is resolved relative to THIS script's folder,
# so the directory is portable (run with: Rscript generate_heatmaps.R).
# ------------------------------------------------------------------------------
get_script_dir <- function() {
  a <- commandArgs(trailingOnly = FALSE)
  f <- grep("^--file=", a, value = TRUE)
  if (length(f)) return(dirname(normalizePath(sub("^--file=", "", f[1]))))
  normalizePath(getwd())   # fallback: assume run from inside the bundle dir
}
# scripts/ lives one level below the repo root; resolve BASE to the repo root
BASE <- dirname(get_script_dir())

# Output dir (created on run)
RESULTS_DIR <- file.path(BASE, "outputs/heatmaps")
dir.create(RESULTS_DIR, showWarnings = FALSE, recursive = TRUE)

# Reference annotations (DeepLoc localisation + drug-epitope presence)
DEEPLOC_FILE     <- file.path(BASE, "inputs/transcript_annotations/deeploc2-1_result_ERBB2.csv")
PT_PRESENCE_FILE <- file.path(BASE, "inputs/transcript_annotations/erbb2_P_T_presence_by_transcript.csv")

# Per-dataset (malignant primary-tumour) ERBB2 PATIENT_COUNTS matrices
# (built from the kallisto abundance slices by build_erbb2_matrices.R)
datasets_load <- tribble(
  ~name,             ~title,                    ~path,
  "GBM",             "Glioblastoma",            file.path(BASE, "inputs/selected_cells/GSE84465"),
  "gastric_cancer",  "Stomach Adenocarcinoma",  file.path(BASE, "inputs/selected_cells/GSE158631"),
  "breast_cancer",   "Breast Cancer",           file.path(BASE, "inputs/selected_cells/GSE75688")
)

# Load reference annotations
deeploc_tbl <- fread(DEEPLOC_FILE) %>%
  separate(Protein_ID, c("transcript", "g"), "_", extra = "merge") %>%
  mutate(
    transcript   = clean_ids(transcript),
    deeploc_class = case_when(
      grepl("Cell membrane", Localizations) ~ "Membrane",
      grepl("Extracellular", Localizations) ~ "Secreted",
      TRUE ~ "Other"
    )
  ) %>%
  distinct(transcript, .keep_all = TRUE)

pt_tbl <- if (file.exists(PT_PRESENCE_FILE)) {
  readr::read_csv(PT_PRESENCE_FILE, show_col_types = FALSE) %>%
    transmute(
      transcript  = clean_ids(ensembl_transcript_id),
      Pertuzumab  = if_else(is.na(Pertuzumab),  "unknown", as.character(Pertuzumab)),
      Trastuzumab = if_else(is.na(Trastuzumab), "unknown", as.character(Trastuzumab))
    )
} else {
  NULL
}

# --- Generate heatmaps (SHOW_PANEL_LABELS is set from --labels flag) ---
message("=== Generating heatmaps (expressed cells only) ===")
save_shared_legend_panel("Pertuzumab",  datasets_load, deeploc_tbl, pt_tbl,
                         filter_expressed = TRUE, suffix = "_expressed_only",
                         show_panel_labels = SHOW_PANEL_LABELS)
save_shared_legend_panel("Trastuzumab", datasets_load, deeploc_tbl, pt_tbl,
                         filter_expressed = TRUE, suffix = "_expressed_only",
                         show_panel_labels = SHOW_PANEL_LABELS)

message("\n=== Generating heatmaps (all cells) ===")
save_shared_legend_panel("Pertuzumab",  datasets_load, deeploc_tbl, pt_tbl,
                         filter_expressed = FALSE, suffix = "_all_cells",
                         show_panel_labels = SHOW_PANEL_LABELS)
save_shared_legend_panel("Trastuzumab", datasets_load, deeploc_tbl, pt_tbl,
                         filter_expressed = FALSE, suffix = "_all_cells",
                         show_panel_labels = SHOW_PANEL_LABELS)

# --- Generate statistics report ---
message("\n=== Generating expression statistics report ===")
generate_report(datasets_load, deeploc_tbl, pt_tbl, RESULTS_DIR)

message("\nExecution complete. All outputs saved in: ", RESULTS_DIR)