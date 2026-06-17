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
    if ! command -v curl &> /dev/null; then
        log_error "curl not found."; exit 1
    fi
    log_success "Dependencies OK"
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

    log_info "Downloading $filename..."
    curl -L --progress-bar \
        -H "Authorization: Bearer ${HF_TOKEN}" \
        -o "$dest" "$url"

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
