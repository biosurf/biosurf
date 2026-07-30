library(tidyverse)
library(Biostrings)

# Epitope positions in canonical HER2 (full-length numbering, incl. signal peptide)
epitope_positions <- list(
  P = list(c(257, 267), c(308, 318)),                 # Pertuzumab
  T = list(c(580, 582), c(593, 595), c(610, 625))     # Trastuzumab
)

# ---------------------------------------------------------------------
# Map canonical epitope positions onto each isoform's OWN residue number.
# Assumes the AF3 structure numbers residues 1..N along the isoform's
# full sequence (i.e. the ungapped position in the alignment).
# ---------------------------------------------------------------------
map_epitope_resi <- function(aligned_seqs, canonical_name, epitope_pos) {
  canonical_seq <- as.character(aligned_seqs[[canonical_name]])
  L <- nchar(canonical_seq)
  out <- list()
  
  for (seq_name in names(aligned_seqs)) {
    iso_seq   <- as.character(aligned_seqs[[seq_name]])
    canon_pos <- 0
    iso_pos   <- 0
    rows <- list()
    
    for (i in seq_len(L)) {
      canon_char <- substr(canonical_seq, i, i)
      iso_char   <- substr(iso_seq, i, i)
      if (canon_char != "-") canon_pos <- canon_pos + 1
      if (iso_char   != "-") iso_pos   <- iso_pos + 1
      
      for (ep in names(epitope_pos)) {
        for (region in epitope_pos[[ep]]) {
          if (canon_char != "-" &&
              canon_pos >= region[1] && canon_pos <= region[2] &&
              iso_char != "-") {
            rows[[length(rows) + 1]] <- data.frame(
              transcript_id = seq_name,
              epitope       = ep,
              canonical_pos = canon_pos,
              isoform_resi  = iso_pos
            )
          }
        }
      }
    }
    if (length(rows) > 0) out[[seq_name]] <- bind_rows(rows)
  }
  bind_rows(out)
}

# her2_aligned = the isoform MSA (AAStringSet), canonical = ENST00000269571
epitope_resi <- map_epitope_resi(her2_aligned, "ENST00000269571", epitope_positions)

# Tidy long table: one row per epitope residue, with the isoform's own resi
write_csv(epitope_resi,"../cartcontent/results/HER2_analysis/Fig3_epitope_resi_by_isoform.csv")

# ---------------------------------------------------------------------
# Collapse consecutive residues into PyMOL selection strings,
# e.g. c(257:267, 308:318) -> "257-267+308-318"
# ---------------------------------------------------------------------
collapse_resi <- function(v) {
  v <- sort(unique(v))
  if (length(v) == 0) return("")
  brk <- c(0, which(diff(v) != 1), length(v))
  segs <- sapply(seq_len(length(brk) - 1), function(k) {
    seg <- v[(brk[k] + 1):brk[k + 1]]
    if (length(seg) == 1) as.character(seg[1]) else paste0(min(seg), "-", max(seg))
  })
  paste(segs, collapse = "+")
}

pymol_sel <- epitope_resi %>%
  group_by(transcript_id, epitope) %>%
  summarise(sel = collapse_resi(isoform_resi), .groups = "drop") %>%
  pivot_wider(names_from = epitope, values_from = sel, values_fill = "")

print(pymol_sel, n = Inf)
write_csv(pymol_sel, "results/HER2_analysis/Pymol/Fig3_epitope_pymol_selections.csv")
