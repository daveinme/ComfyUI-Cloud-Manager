#!/bin/bash

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}ℹ️  $1${NC}"; }
log_success() { echo -e "${GREEN}✅ $1${NC}"; }
log_warn()    { echo -e "${YELLOW}⚠️  $1${NC}"; }
log_error()   { echo -e "${RED}❌ $1${NC}"; }

if [ -d "/workspace/runpod-slim/ComfyUI" ]; then
    COMFYUI_DIR="/workspace/runpod-slim/ComfyUI"
elif [ -d "/workspace/ComfyUI" ]; then
    COMFYUI_DIR="/workspace/ComfyUI"
elif [ -d "$HOME/ComfyUI" ]; then
    COMFYUI_DIR="$HOME/ComfyUI"
elif [ -d "/opt/ComfyUI" ]; then
    COMFYUI_DIR="/opt/ComfyUI"
elif [ -d "/app/ComfyUI" ]; then
    COMFYUI_DIR="/app/ComfyUI"
else
    read -rp "ComfyUI path: " COMFYUI_DIR
    [ -d "$COMFYUI_DIR" ] || { echo "❌ Directory not found"; exit 1; }
fi
log_info "ComfyUI found at: $COMFYUI_DIR"
[ -n "$HF_TOKEN" ] || { echo "❌ HF_TOKEN is not set — set it in Settings"; exit 1; }
export HF_TOKEN

DIFFUSION_REPO="Comfy-Org/z_image_turbo"
DIFFUSION_FILE="split_files/diffusion_models/z_image_turbo_bf16.safetensors"
TEXTENC_REPO="Comfy-Org/z_image_turbo"
TEXTENC_FILE="split_files/text_encoders/qwen_3_4b_fp8_mixed.safetensors"
VAE_REPO="Comfy-Org/z_image_turbo"
VAE_FILE="split_files/vae/ae.safetensors"
LIGHTNING_REPO="tarn59/pixel_art_style_lora_z_image_turbo"
LIGHTNING_FILE="pixel_art_style_z_image_turbo.safetensors"

check_dependencies() {
    log_info "Checking dependencies..."
    if ! command -v aria2c &> /dev/null; then
        log_info "Installing aria2..."
        if   command -v apt-get &>/dev/null; then apt-get update -qq && apt-get install -y -qq aria2
        elif command -v dnf     &>/dev/null; then dnf install -y -q aria2
        elif command -v yum     &>/dev/null; then yum install -y -q aria2
        elif command -v pacman  &>/dev/null; then pacman -Sy --noconfirm aria2
        elif command -v apk     &>/dev/null; then apk add --no-cache aria2
        elif command -v brew    &>/dev/null; then brew install aria2
        else log_error "aria2 not found and no supported package manager"; exit 1
        fi
        command -v aria2c &>/dev/null || { log_error "aria2 installation failed"; exit 1; }
    fi
    log_success "Dependencies OK"
}


# ── Barra di progresso (aria2 non ne fornisce una propria) ──
# Le righe [#id 12GiB/21GiB(57%) CN:16 DL:120MiB ETA:1m30s] emesse da aria2
# vengono riscritte come barra su riga singola aggiornata con \r.
DL_IDX=0
DL_TOTAL=${DL_TOTAL:-4}

bar() {
    local pct=$1 width=28 filled i out=""
    filled=$(( pct * width / 100 ))
    for ((i=0; i<width; i++)); do
        if [ $i -lt $filled ]; then out="${out}█"; else out="${out}░"; fi
    done
    printf '%s' "$out"
}

# aria2_bar <label> <aria2 args...>
aria2_bar() {
    local label="$1"; shift
    local rc
    DL_IDX=$((DL_IDX + 1))
    if [ "$DL_TOTAL" -gt 0 ]; then
        printf '⬇ [%s/%s] %s\n' "$DL_IDX" "$DL_TOTAL" "$label"
    else
        printf '⬇ %s\n' "$label"
    fi
    set +e
    aria2c "$@" 2>&1 |
    while IFS= read -r line; do
        if [[ "$line" =~ ([0-9.]+[KMGT]?i?B)/([0-9.]+[KMGT]?i?B)\(([0-9]+)%\) ]]; then
            local done_sz="${BASH_REMATCH[1]}" tot_sz="${BASH_REMATCH[2]}" pct="${BASH_REMATCH[3]}"
            local dl_speed="" eta=""
            [[ "$line" =~ DL:([0-9.]+[KMGT]?i?B) ]] && dl_speed="${BASH_REMATCH[1]}/s"
            [[ "$line" =~ ETA:([0-9hmsd]+)       ]] && eta="ETA ${BASH_REMATCH[1]}"
            printf '\r  [%s] %3s%%  %s/%s  %s  %s   ' \
                "$(bar "$pct")" "$pct" "$done_sz" "$tot_sz" "$dl_speed" "$eta"
        elif [[ -n "$line" && ! "$line" =~ ^(\*\*\*|===|---|FILE:|\[MEMORY|\[#[0-9a-f]+\ |[0-9a-f]{6}\|) ]] \
             && [[ ! "$line" =~ (Status\ Legend|Legenda|gID|Download\ Results|Risultati|completato\.|completed\.) ]]; then
            printf '\r\033[K%s\n' "$line"
        fi
    done
    rc=${PIPESTATUS[0]}
    set -e
    if [ "$rc" -eq 0 ]; then
        printf '\r  [%s] 100%%                                   \n' "$(bar 100)"
    else
        printf '\r\033[K'
    fi
    return $rc
}

create_directories() {
    mkdir -p "${COMFYUI_DIR}/models/diffusion_models"
    mkdir -p "${COMFYUI_DIR}/models/text_encoders"
    mkdir -p "${COMFYUI_DIR}/models/vae"
    mkdir -p "${COMFYUI_DIR}/models/loras"
    log_success "Directories ready"
}

download_model() {
    local repo=$1
    local file=$2
    local dest_dir=$3
    local filename=$(basename "$file")
    local dest="${dest_dir}/${filename}"

    if [ -f "$dest" ]; then
        log_warn "$filename already exists ($(du -h "$dest" | cut -f1))"
        return 0
    fi
    aria2_bar "$filename" -c -x 16 -s 16 -k 1M \
        --file-allocation=none --console-log-level=warn --summary-interval=0 --download-result=hide --header="Authorization: Bearer ${HF_TOKEN}" -d "$dest_dir" -o "$filename" "https://huggingface.co/${repo}/resolve/main/${file}"

    if [ -f "$dest" ]; then
        log_success "$filename downloaded ($(du -h "$dest" | cut -f1))"
    else
        log_error "Download failed for $filename"; return 1
    fi
}

download_all_models() {
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║        DOWNLOAD MODELLI Z-Image-Turbo (Comfy-Org)           ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""
    log_info "Total to download: ~20GB (FP8 optimized)"
    echo ""

    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 1/4 - Z Image Turbo Diffusion BF16 - ~13GB                 │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$DIFFUSION_REPO" "$DIFFUSION_FILE" "${COMFYUI_DIR}/models/diffusion_models"

    echo ""
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 2/4 - Qwen 3.4B FP8 Mixed Text Encoder - ~6GB              │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$TEXTENC_REPO" "$TEXTENC_FILE" "${COMFYUI_DIR}/models/text_encoders"

    echo ""
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 3/4 - VAE - ~254MB                                         │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$VAE_REPO" "$VAE_FILE" "${COMFYUI_DIR}/models/vae"

    echo ""
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 4/4 - Pixel Art Style LoRA (optional)                      │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$LIGHTNING_REPO" "$LIGHTNING_FILE" "${COMFYUI_DIR}/models/loras"
}

verify_installation() {
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║           INSTALLATION VERIFY                                ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""

    local all_ok=true

    [ -f "${COMFYUI_DIR}/models/diffusion_models/z_image_turbo_bf16.safetensors" ] \
        && log_success "Diffusion Model BF16: $(du -h "${COMFYUI_DIR}/models/diffusion_models/z_image_turbo_bf16.safetensors" | cut -f1)" \
        || { log_error "Diffusion Model BF16: MISSING"; all_ok=false; }

    [ -f "${COMFYUI_DIR}/models/text_encoders/qwen_3_4b_fp8_mixed.safetensors" ] \
        && log_success "Text Encoder Qwen 3.4B: $(du -h "${COMFYUI_DIR}/models/text_encoders/qwen_3_4b_fp8_mixed.safetensors" | cut -f1)" \
        || { log_error "Text Encoder: MISSING"; all_ok=false; }

    [ -f "${COMFYUI_DIR}/models/vae/ae.safetensors" ] \
        && log_success "VAE: $(du -h "${COMFYUI_DIR}/models/vae/ae.safetensors" | cut -f1)" \
        || { log_error "VAE: MISSING"; all_ok=false; }

    [ -f "${COMFYUI_DIR}/models/loras/pixel_art_style_z_image_turbo.safetensors" ] \
        && log_success "LoRA (opzionale): $(du -h "${COMFYUI_DIR}/models/loras/pixel_art_style_z_image_turbo.safetensors" | cut -f1)" \
        || log_warn "LoRA: not downloaded (optional)"

    echo ""
    if [ "$all_ok" = true ]; then
        log_success "All essential models installed successfully!"
    else
        log_error "Some models are missing. Re-run the script."; return 1
    fi
}

main() {
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║      Z-Image-Turbo model download for COMFYUI               ║"
    echo "║      Comfy-Org FP8 - Total: ~20GB                          ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""

    check_dependencies
    create_directories
    download_all_models
    verify_installation
}

main "$@"
