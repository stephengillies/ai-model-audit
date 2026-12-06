#!/usr/bin/env bash
# Metadata-only model inventory. Recorded access does not prove model use.
# Usage: bash find-ai-models.sh [--days N] [--output FILE] [ROOT ...]
set -euo pipefail
export LC_ALL=C
umask 077

days=90
output=
roots=()

usage() {
    cat <<'EOF'
Usage: bash find-ai-models.sh [--days N] [--output FILE] [ROOT ...]

  --days N       Recent-access window: 0 to 999999 days (default: 90)
  --output FILE  TSV report destination; must not already exist
  -h, --help     Show help
  --             End options

Default search root: your home directory.
Default output: ./ai-models-TIMESTAMP.tsv

Examples:
  bash find-ai-models.sh
  bash find-ai-models.sh --days 180 "$HOME" /Volumes/Models
  bash find-ai-models.sh --output models.tsv /mnt/models /opt
  bash find-ai-models.sh --days 90 /
EOF
}

while (($#)); do
    case "$1" in
        --days)
            [[ $# -ge 2 ]] || { echo 'Missing --days value' >&2; exit 1; }
            days=$2; shift 2 ;;
        --output)
            [[ $# -ge 2 ]] || { echo 'Missing --output value' >&2; exit 1; }
            output=$2; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        --)
            shift
            while (($#)); do roots+=("$1"); shift; done ;;
        -*) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
        *) roots+=("$1"); shift ;;
    esac
done

if [[ ! "$days" =~ ^[0-9]{1,6}$ ]]; then
    echo '--days must be an integer from 0 to 999999' >&2
    exit 1
fi
days=$((10#$days))
if ((${#roots[@]} == 0)); then roots=("$HOME"); fi
for i in "${!roots[@]}"; do
    root=${roots[$i]}
    [[ -d "$root" ]] || { printf 'Not a directory: %s\n' "$root" >&2; exit 1; }
    roots[$i]=$(cd -- "$root" && pwd -P)
done

if [[ -z "$output" ]]; then output="./ai-models-$(date '+%Y%m%d-%H%M%S').tsv"; fi
errors="${output}.errors.log"
set -o noclobber
exec 3>"$output"
exec 4>"$errors"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ai-model-scan.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

if stat -c '%s %X %Y' / >/dev/null 2>&1; then
    stat_style=gnu
elif stat -f '%z %a %m' / >/dev/null 2>&1; then
    stat_style=bsd
else
    echo 'Unsupported stat implementation.' >&2
    exit 1
fi

now=$(date '+%s')
cutoff=$((now - days * 86400))
count=0
recent=0
total_bytes=0

format_time() {
    if [[ "$stat_style" == gnu ]]; then
        date -u -d "@$1" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || printf UNKNOWN
    else
        date -u -r "$1" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || printf UNKNOWN
    fi
}

escape_cell() {
    local value=$1
    value=${value//$'\t'/\\t}
    value=${value//$'\n'/\\n}
    value=${value//$'\r'/\\r}
    printf '%s' "$value"
}

printf 'Scanning model candidates; large disks may take a while.\n' >&2
scan_ok=1
# Follow shared-model symlinks, retaining traversal errors in the log.
find -L "${roots[@]}" \
    \( -type d \( \
        -path /proc -o -path /sys -o -path /dev -o \
        -path /run -o -path /private/var/run -o \
        -name .git -o -name .Trash -o -name .Trashes \
    \) -prune \) -o \
    \( -type f \( \
        -iname '*.safetensors' -o -iname '*.ckpt' -o \
        -iname '*.pt' -o -iname '*.pth' -o -iname '*.bin' -o \
        -iname '*.gguf' -o -iname '*.ggml' -o -iname '*.onnx' -o \
        -iname '*.h5' -o -iname '*.hdf5' -o -iname '*.pkl' -o \
        -iname '*.pickle' -o -iname '*.tflite' -o -iname '*.pb' \
    \) -print0 \) >"$tmp/candidates" 2>&4 || scan_ok=0

printf '%s\n' $'access_signal\taccess_age_days\tsize_GiB\tlast_access_UTC\tlast_modified_UTC\tlikely_role\tpath' >&3

while IFS= read -r -d '' file; do
    if [[ "$stat_style" == gnu ]]; then
        meta=$(stat -L -c '%s %X %Y' -- "$file" 2>&4) || continue
    else
        meta=$(stat -L -f '%z %a %m' "$file" 2>&4) || continue
    fi
    read -r bytes atime mtime <<< "$meta"
    [[ "$bytes" =~ ^[0-9]+$ && "$atime" =~ ^-?[0-9]+$ && "$mtime" =~ ^-?[0-9]+$ ]] || continue
    if ((atime > now)); then
        signal=FUTURE_TIMESTAMP
        age=UNKNOWN
    else
        age=$(((now - atime) / 86400))
        if ((atime >= cutoff)); then
            signal=RECENT_RECORDED_ACCESS
            recent=$((recent + 1))
        else
            signal=NO_RECENT_ACCESS_RECORDED
        fi
    fi
    lower=$(printf '%s' "$file" | tr '[:upper:]' '[:lower:]')
    case "$lower" in
        */loras/*|*/lora/*|*/lycoris/*) role='LoRA/adaptor' ;;
        */vae/*|*/vae_approx/*) role=VAE ;;
        */controlnet/*|*/t2i_adapter/*) role='ControlNet/adapter' ;;
        */text_encoders/*|*/clip/*|*/clip_vision/*) role='Text/vision encoder' ;;
        */diffusion_models/*|*/unet/*) role='Diffusion model' ;;
        */checkpoints/*|*/stable-diffusion/*) role=Checkpoint ;;
        */upscale_models/*|*/esrgan/*|*/realesrgan/*|*/swinir/*) role=Upscaler ;;
        */embeddings/*) role=Embedding ;;
        *.gguf|*.ggml) role='Quantized model; possibly image or language' ;;
        *.bin|*.pkl|*.pickle|*.pb|*.h5|*.hdf5) role='Generic candidate; verify manually' ;;
        *) role='Model candidate; role unknown' ;;
    esac
    gib=$(awk -v b="$bytes" 'BEGIN {printf "%.3f", b/1073741824}')
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$signal" "$age" "$gib" "$(format_time "$atime")" \
        "$(format_time "$mtime")" "$role" "$(escape_cell "$file")" >&3
    count=$((count + 1))
    recent=$((recent + 0))
    total_bytes=$((total_bytes + bytes))
done <"$tmp/candidates"

exec 3>&-
exec 4>&-
total_gib=$(awk -v b="$total_bytes" 'BEGIN {printf "%.2f", b/1073741824}')
printf '\nCandidate paths: %s\n' "$count"
printf 'Recent recorded access (within %s days): %s\n' "$days" "$recent"
printf 'Logical size of listed paths: %s GiB\n' "$total_gib"
printf 'Report: %s\nScan errors: %s\n' "$output" "$errors"
printf '\nSizes may double-count symlinks, hardlinks, or overlapping roots.\n'
if ((scan_ok == 0)); then
    printf 'WARNING: traversal was incomplete; inspect the error log.\n' >&2
fi
