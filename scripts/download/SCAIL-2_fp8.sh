#!/bin/bash

# =============================================================================
# Script download modelli SCAIL-2 per ComfyUI (Image-to-Video)
# Basato su Wan 2.1 14B — animazione controllata da video guida
#
# MODELLI E DIMENSIONI STIMATE:
#   Diffusion SCAIL-2 14B FP8 scaled              ~17.7 GB  (diffusion_models/)
#   LoRA DPO BF16                                  ~1.2 GB  (loras/)
#   LoRA LightX2V CFG Step Distill rank64          ~0.7 GB  (loras/)
#   VAE Wan 2.1                                    ~0.4 GB  (vae/)
#   Text Encoder UMT5-XXL FP8                     ~10.0 GB  (text_encoders/)
#   CLIP Vision H                                  ~1.3 GB  (clip_vision/)
#   SAM 3.1 Multiplex FP16                        ~1.8 GB  (sam/)
#   -----------------------------------------
#   TOTALE                                        ~33.1 GB
# =============================================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO] $1${NC}"; }
log_success() { echo -e "${GREEN}[OK]   $1${NC}"; }
log_warn()    { echo -e "${YELLOW}[WARN] $1${NC}"; }
log_error()   { echo -e "${RED}[ERR]  $1${NC}"; }

if   [ -d "/workspace/runpod-slim/ComfyUI" ]; then MODELS_DIR="/workspace/runpod-slim/ComfyUI/models"
elif [ -d "/workspace/ComfyUI" ]; then MODELS_DIR="/workspace/ComfyUI/models"
elif [ -d "$HOME/ComfyUI" ];      then MODELS_DIR="$HOME/ComfyUI/models"
elif [ -d "/opt/ComfyUI" ];       then MODELS_DIR="/opt/ComfyUI/models"
elif [ -d "/app/ComfyUI" ];       then MODELS_DIR="/app/ComfyUI/models"
else
    read -rp "ComfyUI/models path: " MODELS_DIR
    [ -d "$MODELS_DIR" ] || { echo "❌ Directory not found"; exit 1; }
fi
echo "📂 Models: $MODELS_DIR"
[ -n "$HF_TOKEN" ] || { echo "❌ HF_TOKEN is not set — set it in Settings"; exit 1; }

log_info "Models directory: $MODELS_DIR"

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
DL_TOTAL=${DL_TOTAL:-7}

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
    log_info "Creating model directories..."
    mkdir -p "${MODELS_DIR}/diffusion_models"
    mkdir -p "${MODELS_DIR}/text_encoders"
    mkdir -p "${MODELS_DIR}/clip_vision"
    mkdir -p "${MODELS_DIR}/vae"
    mkdir -p "${MODELS_DIR}/loras"
    mkdir -p "${MODELS_DIR}/sam"
    log_success "Directories ready"
}

download_model() {
    local repo=$1
    local file=$2
    local dest_dir=$3
    local filename=$(basename "$file")
    local dest="${dest_dir}/${filename}"
    local url="https://huggingface.co/${repo}/resolve/main/${file}"

    if [ -f "$dest" ]; then
        log_warn "$filename already exists ($(du -h "$dest" | cut -f1))"
        return 0
    fi
    aria2_bar "$filename" -c -x 16 -s 16 -k 1M \
        --file-allocation=none --console-log-level=warn --summary-interval=0 --download-result=hide --header="Authorization: Bearer ${HF_TOKEN}" -d "$dest_dir" -o "$filename" "$url"

    local size=$(stat -c%s "$dest" 2>/dev/null || echo 0)
    if [ "$size" -gt 1000000 ]; then
        log_success "$filename downloaded ($(du -h "$dest" | cut -f1))"
    else
        log_error "Download failed for $filename (file too small: ${size} bytes)"
        rm -f "$dest"
        return 1
    fi
}

download_all_models() {
    echo ""
    echo "=============================="
    echo " DOWNLOADING SCAIL-2 models"
    echo "=============================="
    echo ""
    log_info "Total to download: ~33.1 GB (FP8 optimized)"
    echo ""

    echo "--- 1/7 - SCAIL-2 Wan 2.1 14B FP8 scaled ---"
    download_model "Comfy-Org/SCAIL-2" \
        "diffusion_models/wan2.1_14B_SCAIL_2_fp8_scaled.safetensors" \
        "${MODELS_DIR}/diffusion_models"

    echo ""
    echo "--- 2/7 - SCAIL-2 DPO LoRA BF16 ---"
    download_model "Comfy-Org/SCAIL-2" \
        "loras/wan2.1_SCAIL_2_DPO_lora_bf16.safetensors" \
        "${MODELS_DIR}/loras"

    echo ""
    echo "--- 3/7 - LightX2V CFG Step Distill LoRA rank64 ---"
    download_model "lightx2v/Wan2.1-I2V-14B-480P-StepDistill-CfgDistill-Lightx2v" \
        "loras/Wan21_I2V_14B_lightx2v_cfg_step_distill_lora_rank64.safetensors" \
        "${MODELS_DIR}/loras"

    echo ""
    echo "--- 4/7 - Wan 2.1 VAE ---"
    download_model "Comfy-Org/Wan_2.1_ComfyUI_repackaged" \
        "split_files/vae/wan_2.1_vae.safetensors" \
        "${MODELS_DIR}/vae"

    echo ""
    echo "--- 5/7 - UMT5 XXL FP8 Text Encoder ---"
    download_model "Comfy-Org/Wan_2.1_ComfyUI_repackaged" \
        "split_files/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors" \
        "${MODELS_DIR}/text_encoders"

    echo ""
    echo "--- 6/7 - CLIP Vision H ---"
    download_model "Comfy-Org/Wan_2.1_ComfyUI_repackaged" \
        "split_files/clip_vision/clip_vision_h.safetensors" \
        "${MODELS_DIR}/clip_vision"

    echo ""
    echo "--- 7/7 - SAM 3.1 Multiplex FP16 ---"
    download_model "Comfy-Org/sam3.1" \
        "checkpoints/sam3.1_multiplex_fp16.safetensors" \
        "${MODELS_DIR}/sam"
}

verify_installation() {
    echo ""
    echo "=============================="
    echo " INSTALLATION VERIFY"
    echo "=============================="
    echo ""

    local all_ok=true

    chk() {
        [ -f "$1" ] \
            && log_success "$2: $(du -h "$1" | cut -f1)" \
            || { log_error "$2: MISSING"; all_ok=false; }
    }

    chk "${MODELS_DIR}/diffusion_models/wan2.1_14B_SCAIL_2_fp8_scaled.safetensors"                        "SCAIL-2 Diffusion 14B FP8"
    chk "${MODELS_DIR}/loras/wan2.1_SCAIL_2_DPO_lora_bf16.safetensors"                                    "SCAIL-2 DPO LoRA BF16"
    chk "${MODELS_DIR}/loras/Wan21_I2V_14B_lightx2v_cfg_step_distill_lora_rank64.safetensors"             "LightX2V CFG Step Distill LoRA rank64"
    chk "${MODELS_DIR}/vae/wan_2.1_vae.safetensors"                                                        "VAE Wan 2.1"
    chk "${MODELS_DIR}/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors"                              "Text Encoder UMT5 XXL FP8"
    chk "${MODELS_DIR}/clip_vision/clip_vision_h.safetensors"                                              "CLIP Vision H"
    chk "${MODELS_DIR}/sam/sam3.1_multiplex_fp16.safetensors"                                              "SAM 3.1 Multiplex FP16"

    echo ""
    if [ "$all_ok" = true ]; then
        log_success "All models installed successfully!"
    else
        log_error "Some models are missing. Re-run the script."; return 1
    fi
}

main() {
    echo ""
    echo "=============================="
    echo " SCAIL-2 model download"
    echo " Comfy-Org FP8 ~33.1 GB"
    echo "=============================="
    echo ""

    check_dependencies
    create_directories
    download_all_models
    verify_installation
}

main "$@"
