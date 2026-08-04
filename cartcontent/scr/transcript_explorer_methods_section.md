# Materials and Methods: TranscriptExplorer Database Pipeline and Web Application

This section describes the computational architecture, data processing pipelines, and algorithmic workflows used to generate **TranscriptExplorer**, an interactive web application designed for multi-omics transcript isoform analysis. The platform integrates human genomic and proteomic sequence data to compute multiple sequence alignments (MSAs), predict subcellular localizations, determine membrane topologies, and compile normalized expression metrics across healthy human tissues (GTEx) and diverse cancer types (TCGA).

---

## 1. Data Requirements and Reference Databases

### 1.1 Transcript and Proteomic Reference Sequences
*   **Genomic Annotation**: Reference annotations for all human protein-coding genes, including Ensembl Gene Identifiers (ENSG), Hugo Gene Nomenclature Committee (HGNC) symbols, and known synonyms, were retrieved from the Ensembl BioMart database (Release 109).
*   **Reference Proteome**: High-confidence primary amino acid sequences corresponding to all annotated transcripts were obtained from the Ensembl GRCh38 peptide database (Build GRCh38.p13, release file: `Homo_sapiens.GRCh38.pep.all.fa`).

### 1.2 Transcriptomic Expression Matrices and Phenotypic Annotations
*   **Unified Expression Compendium**: High-throughput RNA-sequencing data (RSEM transcripts per million, TPM) were retrieved from the UCSC Toil RNA-seq Recompute compendium (Vivian et al., 2017; https://doi.org/10.1038/nbt.3772). Specifically, the unified `TCGA TARGET GTEx` cohort (dataset: `TcgaTargetGtex_rsem_isoform_tpm.h5ad`) was utilized to obtain harmonized transcript-level expression measurements across healthy tissues and cancer samples.
*   **Phenotypic Metadata Filtering**: Corresponding metadata was sourced from the UCSC Xena annotation database (`TcgaTargetGTEX_phenotype.txt`). Samples were restricted to the Cancer Genome Atlas (TCGA) and Genotype-Tissue Expression (GTEx) cohorts. Each sample was mapped to its primary cohort designation, anatomical origin, and specific cancer type or healthy tissue category.

---

## 2. Ensembl Sequence Cache Construction

To minimize computational overhead and bypass API request limitations during large-scale database generation, we designed a local sequence cache:
1.  **Parsing and Indexing**: The Ensembl peptide FASTA archive was parsed to group translating protein sequences and their corresponding Ensembl Transcript Identifiers (ENST) under their parent Ensembl Gene Identifiers (ENSG).
2.  **Redundancy Elimination**: To eliminate redundant downstream biophysical predictions, transcript isoforms translating to identical primary amino acid sequences were clustered. A single representative sequence was selected to represent each sequence cluster.
3.  **Key-Value Serialization**: A relational dictionary mapping each unique representative protein sequence to its associated transcript identifier list was compiled. The database was serialized into a local persistent key-value store using Python's standard `shelve` library, enabling efficient access.

---

## 3. Multi-Sequence Alignment & Feature Predictions

The downstream processing pipeline computes comparative alignments, structural topologies, and subcellular localization scores for each gene:

```mermaid
graph TD
    A[Ensembl Sequence Cache] --> B[Align with MAFFT]
    B --> C[Predict Membrane Topology]
    C --> D[Predict Subcellular Localization]
    D --> E[Process Expression Data]
    E --> F[Precompute Boxplot Statistics]
    F --> G[Store all results to Shelve DB]
```

### 3.1 Multiple Sequence Alignment (MSA)
For gene loci containing multiple unique translated isoforms, MSAs were generated using MAFFT (Multiple Alignment using Fast Fourier Transform, version 7.490):
*   **Algorithmic Parameters**: Alignment was performed using the local pairwise alignment algorithm (`--localpair`) combined with iterative refinement up to 1000 cycles (`--maxiterate 1000`) and silent execution (`--quiet`).
*   **Header Standardization**: Post-alignment sequence headers were mapped to their constituent transcript identifiers based on the sequence cache dictionary. This mapped representation produces two-line FASTA records correlating aligned residue indices directly with transcript IDs.

### 3.2 Membrane Topology Prediction (DeepTMHMM)
Membrane topology and transmembrane helix predictions were performed using **DeepTMHMM (v1.0)**, a deep-learning sequence analyzer:
*   **Topology State Classification**: The model classifies residues into intracellular loops (I), transmembrane helices/sheets (M), extracellular regions (O), and signal peptides (S).
*   **Alignment-Aware Mapping**: To integrate topological coordinates with MSA coordinates, predicted structural states were mapped back onto the MAFFT-aligned sequence. Alignment gap characters (`-`) were dynamically processed to adjust indices, thereby generating uniform, residue-aligned sequence-topology annotations.

### 3.3 Subcellular Localization Prediction (DeepLoc2)
Subcellular localization probabilities were estimated using **DeepLoc2 (v2.1)**:
*   **Multi-Label Probability Estimation**: DeepLoc2 outputs a probability vector across ten distinct sub-cellular compartments: Cytoplasm, Nucleus, Cell Membrane, Extracellular space, Mitochondrion, Endoplasmic reticulum, Plastid, Golgi apparatus, Lysosome/Vacuole, and Peroxisome.
*   **Data Harmonization**: The resulting compartment probability matrices were mapped back to their respective transcript IDs, with extraneous metadata columns stripped to maximize database query speeds.

### 3.4 Processing and Aggregation of Expression Data
Transcript-level expression profiles were processed from the UCSC Xena h5ad data matrices:
*   **Gene Identifier Reconciliation**: To resolve naming discrepancies between the Ensembl annotation system and the UCSC Xena expression compendium, identifiers were mapped. Genes lacking intersection across datasets were filtered out to maintain integrity.
*   **TPM Re-scaling and Summation**: Since the original source values are log-transformed, they were re-scaled back to raw TPM values. To match the proteomic database structure, TPM values for synonymous transcripts encoding identical protein primary structures were aggregated.
*   **Log-Normalization**: Following aggregation, the merged isoform TPM expression counts were normalized using a standard log transformation.
*   **Precomputed Distribution Summaries**: To support real-time user visualization, statistical parameters (medians, interquartile ranges (IQRs), lower and upper fences, and outlier arrays) were precomputed across all GTEx tissue categories and TCGA tumor groups using automated Pandas aggregation.

### 3.5 High-Throughput Database Serialization
To guarantee low-latency data retrieval in the interactive interface, data structures were optimized to minimize disk usage and RAM footprint. The processed properties were serialized into persistent dictionary-based databases (`dbm` format via Python’s `shelve` module), indexed by gene/protein name. This allows single-key random access without loading the full database into virtual memory:
*   `transcripts_to_isoforms_mapping`: Maps gene identifiers to their corresponding transcript-isoform translation dictionary.
*   `membrane_topology_objects`: Stores residues aligned with structural membrane topologies.
*   `TCGA_GTEx_plotting_data`: Stores precomputed distribution statistics (medians, interquartile ranges, fences, and outlier arrays) for rapid plot rendering.
*   `deeploc2_output`: Stores subcellular compartment probability arrays.

---

## 4. Software Dependencies, Packages, and Versions for the pipeline

The following table lists the core software utilities, libraries, and their exact versions used in the database generation pipeline:

| Package / Utility | Version | Function in Pipeline |
| :--- | :--- | :--- |
| **Python** | `3.9.25` | Execution runtime environment |
| **MAFFT** | `7.490` | Generates multiple sequence alignments on protein isoforms |
| **DeepTMHMM** | `1.0` | Predicts membrane topologies and signal peptide status |
| **DeepLoc2** | `2.1` | Classifies protein subcellular localization distributions |
| **PyTorch** | `1.7.1+cpu` | High-performance tensor execution backend (CPU-only build) |
| **PyTorch Lightning** | `1.4.9` | High-level abstract model wrapper for DeepLoc2 classification |
| **fair-esm** | `0.4.0` | ESM-1b transformer interface for sequence embedding generation |
| **transformers** | `4.29.2` | ESM tokenizer execution interface (Hugging Face) |
| **anndata** | `0.10.9` | Parses and processes sparse H5AD expression matrix files |
| **pandas** | `2.3.3` | Dataframes manipulation |
| **numpy** | `1.23.4` | Vectorized math operations |
| **biopython** | `1.79` | Handles reading/writing FASTA formats (`Bio.SeqIO`) |

---

## 5. Interactive Web Application Architecture & Runtime

### 5.1 Application Startup & Data Provisioning
*   **Startup Verification (`start.sh`)**: Upon startup, a shell validation script checks the local `./files_for_plots/` directory for required serialized databases. If absent, files are downloaded programmatically from the project's GitHub release repository.
*   **Database Portability**: The web server utilizes portable `dbm` database partitions (`.dat`, `.dir`, and `.bak` files) to guarantee platform-independent binary compatibility across differing operating systems and cloud hosting providers.

### 5.2 Client-Server Framework and Interactive Visualizations
The interactive interface is implemented using **Plotly Dash**, a Python framework built on top of the Flask micro-web framework, React.js, and Plotly.js:
*   **State Routing**: Using `dcc.Location`, client-side state is preserved across navigation events. The active query parameters (e.g. `?protein=<GENE>`) are preserved during view changes to ensure cohesive visualization of identical target genes.
*   **Sub-millisecond Search Autocomplete**: To handle search suggestions across thousands of genes without server overhead, a Dash callback query is executed. The search utilizes Python's binary search module (`bisect`) over a pre-sorted array of genes and database keys, achieving search completion within sub-millisecond latencies.
*   **Plotly Rendering**: High-performance interactive heatmaps, multiple sequence alignment diagrams, and multi-sample boxplots are dynamically drawn in the client browser using Plotly.
*   **WSGI Deployment**: For production environments, the Flask instance is wrapped using Gunicorn (Green Unicorn), a WSGI HTTP server.

### 5.3 Runtime Web Application Dependencies
The web application runs on a lightweight stack optimized for high-performance interactive data visualization. The runtime dependencies specified in `requirements.txt` are:

| Package / Utility | Version | Application Role |
| :--- | :--- | :--- |
| **`dash`** | `4.2.0` | Web framework integrating Flask, React.js, and Plotly.js for analytical interfaces. |
| **`dash-bootstrap-components`** | `2.0.4` | Bootstrap interface styling and responsive grid layouts. |
| **`plotly`** | `6.8.0` | Client-side interactive data visualization rendering (heatmaps, boxplots). |
| **`gunicorn`** | `23.0.0` | Production-grade WSGI HTTP server deployment. |

