# AI Model Audit

Find local AI model files and review their recorded access times.

A metadata-only Bash utility for locating model files left behind by ComfyUI, other image-generation applications, speech tools, and local language-model runtimes. It creates a TSV inventory containing file paths, sizes, timestamps, likely model roles, and a configurable recent-access indicator.

## Important limitation

Recorded access is not confirmed model usage. A recent timestamp does not prove that a model generated an image: another application may have read the file. An old timestamp does not prove that a model is unused. Filesystem settings such as `noatime` and `relatime` can suppress or delay updates.

Use this as an inventory and investigation aid, not an automatic deletion list.

## Features

- Recursively search one or more directories, including hidden model caches.
- Follow symbolic links to shared model directories.
- Find common model-file extensions.
- Report access and modification timestamps in UTC.
- Flag access recorded within a configurable number of days.
- Estimate model roles from directory names.
- Export a tab-separated report and a separate error log.
- Refuse to overwrite existing output files.
- Target Bash on Linux and macOS without Python or additional packages.

## What it does not do

The scanner does not load or execute models, inspect their contents, calculate hashes, confirm architecture or licence, establish which application accessed a file, parse ComfyUI workflows or configuration, delete models, or upload results.

It examines file metadata but enumerates directories. It is not a forensic acquisition tool and does not guarantee that all filesystem timestamps remain unchanged.

## Requirements

- Linux or macOS.
- Bash 3.2 or newer.
- Standard utilities: `find`, `stat`, `date`, `awk`, `tr`, `mktemp`, and `rm`.

No Python, GPU, package installation, or running ComfyUI instance is required. Native Windows is not supported; WSL has not been validated.

## Quick start

```bash
git clone https://github.com/stephengillies/ai-model-audit.git
cd ai-model-audit
bash find-ai-models.sh
```

This repository is private; cloning requires an authorised GitHub account.

By default, the script searches your home directory, uses a 90-day window, and writes a timestamped TSV and matching error log in the current directory. Output files are created with restrictive permissions.

Alternatively:

```bash
chmod +x find-ai-models.sh
./find-ai-models.sh
```

## Usage

```text
bash find-ai-models.sh [--days N] [--output FILE] [ROOT ...]
```

| Argument | Description | Default |
|---|---|---|
| `--days N` | Recent-access window, 0 to 999999 days | `90` |
| `--output FILE` | Report destination; must not exist | Timestamped file |
| `ROOT ...` | Directories to search | Your home directory |
| `--` | End option parsing | — |
| `-h`, `--help` | Display help | — |

The error-log filename is the output filename followed by `.errors.log`. Neither file may already exist. All supplied search roots must exist and be directories.

### Home directory, 180-day window

```bash
bash find-ai-models.sh --days 180 "$HOME"
```

### External disk on macOS

```bash
bash find-ai-models.sh --days 180 "$HOME" "/Volumes/ExternalSSD"
```

### Additional Linux directories

```bash
bash find-ai-models.sh --days 180 "$HOME" /mnt /opt
```

### Named report

```bash
bash find-ai-models.sh --output models.tsv "$HOME"
```

### Filesystem-root scan

```bash
bash find-ai-models.sh --days 180 /
```

Start without `sudo`. Inspect errors before considering a narrower scan with additional permissions. A root-wide scan may enter external disks or network shares; traversal is not limited to one filesystem.

## Report columns

| Column | Meaning |
|---|---|
| `access_signal` | Classification of recorded access |
| `access_age_days` | Whole days since recorded access |
| `size_GiB` | Logical file size in GiB |
| `last_access_UTC` | Recorded last-access timestamp |
| `last_modified_UTC` | Content-modification timestamp |
| `likely_role` | Directory-name/extension heuristic |
| `path` | Discovered path |

Tabs, newlines, and carriage returns inside paths are escaped in the report.

### Access signals

| Signal | Interpretation |
|---|---|
| `RECENT_RECORDED_ACCESS` | Recorded access is within the selected window |
| `NO_RECENT_ACCESS_RECORDED` | Recorded access is older than the window |
| `FUTURE_TIMESTAMP` | Recorded access is later than scan start |

Future timestamps warrant checking clocks or file-copy/restore history, not assuming ongoing model use. Modification time describes content changes, not when a model last generated an image.

### Size totals

Totals add logical file sizes and are not estimates of reclaimable disk space. Symlinks, hardlinks, and overlapping roots can cause double-counting. Sparse or compressed files may consume less physical space.

## Reviewing results

Replace `models.tsv` with your report filename.

### Largest first

```bash
(
  head -n 1 models.tsv
  tail -n +2 models.tsv | sort -t $'\t' -k3,3nr
) | less -S
```

### Recent recorded access

```bash
awk -F '\t' 'NR == 1 || $1 == "RECENT_RECORDED_ACCESS"' models.tsv
```

### No recent recorded access

```bash
awk -F '\t' 'NR == 1 || $1 == "NO_RECENT_ACCESS_RECORDED"' models.tsv
```

Do not pipe results into deletion commands. Verify application dependencies, ownership, licences, and replacement availability first.

## Recognised extensions

```text
.safetensors .ckpt .pt .pth .bin .gguf .ggml .onnx
.h5 .hdf5 .pkl .pickle .tflite .pb
```

These are not exclusive to image generation. Matches may belong to speech recognition, language models, development tools, or unrelated applications. Generic extensions such as `.bin` and `.pkl` are particularly prone to false positives.

## Model-role heuristics

Directory names suggest checkpoints, diffusion models, LoRAs/adapters, VAEs, text/vision encoders, ControlNets, upscalers, and embeddings. These are hints, not verified identification. The scanner cannot distinguish SDXL from FLUX, validate component compatibility, or determine whether a file is safe to load.

## ComfyUI considerations

Models may live inside ComfyUI, in shared directories, or elsewhere. ComfyUI can reference additional directories through `extra_model_paths.yaml`. This scanner does not parse that configuration: supply those directories as roots or search an appropriate parent.

## Symlinks and caches

Following symlinks helps discover shared directories and cache snapshots, but links may lead outside supplied roots, the same file may appear repeatedly, and loops can produce errors. Broken links and extensionless cache blobs may not be reported.

Directories named `.git`, `.Trash`, and `.Trashes` are skipped, along with selected operating-system pseudo-filesystem paths.

## Permissions and errors

Traversal and metadata errors are written to the error log. If traversal is incomplete, the script warns but still writes a partial report. Do not treat it as a complete inventory. On macOS, privacy controls may also limit Terminal visibility.

The initial implementation does not guarantee a nonzero exit status for partial scans; inspect warnings and the error log.

## Privacy

Paths can reveal usernames, clients, projects, and storage locations. Redact reports before sharing them or attaching them to issues. The supplied `.gitignore` excludes default reports; custom report filenames must be ignored separately.

If opening reports in spreadsheet software, import path fields as text and do not enable formula evaluation for untrusted filenames.

## Project status

Initial implementation. Not yet execution-tested or validated through an automated Linux/macOS test matrix. Compatibility statements are implementation targets until tested in your environment. No software licence has been selected yet.

## Possible future improvements

- Automated Linux/macOS tests.
- Optional ComfyUI model-path parsing.
- Workflow-reference scanning, distinct from access evidence.
- Physical-file deduplication using device and inode.
- Optional single-filesystem traversal.
- JSON output.
- Optional safe inspection of supported model metadata.

No automatic deletion is planned for the initial version.
