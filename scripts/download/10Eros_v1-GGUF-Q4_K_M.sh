#!/bin/bash
set -e

# =============================================================================
# 10Eros — GGUF Q4_K_M  ·  LTX2.3 22B
# GPU 16-24GB — quantizzato Q4_K_M (~16GB)
# =============================================================================

[ -n "$HF_TOKEN" ] || { echo "❌ HF_TOKEN is not set — set it in Settings"; exit 1; }

if   [ -d "/workspace/runpod-slim/ComfyUI" ]; then D="/workspace/runpod-slim/ComfyUI/models"
elif [ -d "/workspace/ComfyUI" ];            then D="/workspace/ComfyUI/models"
elif [ -d "$HOME/ComfyUI" ];                 then D="$HOME/ComfyUI/models"
elif [ -d "/opt/ComfyUI" ];                  then D="/opt/ComfyUI/models"
elif [ -d "/app/ComfyUI" ];                  then D="/app/ComfyUI/models"
else
    read -rp "ComfyUI/models path: " D
    [ -d "$D" ] || { echo "❌ Directory not found"; exit 1; }
fi
echo "📂 Models: $D"

command -v hf &>/dev/null || pip install -q huggingface_hub

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info() { echo -e "${BLUE}ℹ️  $1${NC}"; }
ok()   { echo -e "${GREEN}✅ $1${NC}"; }
warn() { echo -e "${YELLOW}⚠️  $1${NC}"; }

dl() {
    local dir="$1" url="$2" name="${3:-$(basename "$2" | cut -d'?' -f1)}"
    local dest="$dir/$name"
    if [ -f "$dest" ]; then warn "already present: $name ($(du -h "$dest" | cut -f1))"; return 0; fi
    info "⬇ $name"
    local repo path_in_repo
    repo=$(echo "$url" | sed 's|https://huggingface.co/||;s|/resolve/main/.*||')
    path_in_repo=$(echo "$url" | sed 's|.*resolve/main/||;s|?.*||')
    HUGGING_FACE_HUB_TOKEN="$HF_TOKEN" HF_HUB_DISABLE_XET=1 \
        hf download "$repo" "$path_in_repo" \
        --local-dir "$dir" --token "$HF_TOKEN"
    ok "$name ($(du -h "$dest" | cut -f1))"
}

mkdir -p "$D/unet" "$D/text_encoders" "$D/vae" "$D/loras" "$D/latent_upscale_models"

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║   10Eros v1  ·  LTX2.3  ·  GGUF Q4_K_M  ·  GPU 16-24GB   ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 1/8  10Eros GGUF Q4_K_M  (~16GB)                           │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/unet" \
   "https://huggingface.co/vantagewithai/LTX2.3-10Eros-GGUF/resolve/main/10Eros_v1-Q4_K_M.gguf"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 2/8  Text encoder Gemma 3 12B IT  (~12GB)                  │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/text_encoders" \
   "https://huggingface.co/Comfy-Org/ltx-2/resolve/main/split_files/text_encoders/gemma_3_12B_it.safetensors"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 3/8  Text encoder LTX2.3 22B  (~1GB)                       │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/text_encoders" \
   "https://huggingface.co/vantagewithai/LTX-2.3-Split/resolve/main/text_encoder/ltx-2-3-22b-text_encoder.safetensors"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 4/8  VAE LTX2.3 22B  (~300MB)                              │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/vae" \
   "https://huggingface.co/vantagewithai/LTX-2.3-Split/resolve/main/vae/ltx-2-3-22b-VAE.safetensors"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 5/8  Audio VAE LTX2.3 22B                                  │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/vae" \
   "https://huggingface.co/vantagewithai/LTX-2.3-Split/resolve/main/audio_vae/ltx-2-3-22b-audio_vae.safetensors"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 6/8  TAE LTX2.3 (VAE veloce)                               │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/vae" \
   "https://huggingface.co/Kijai/LTX2.3_comfy/resolve/main/vae/taeltx2_3.safetensors"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 7/8  Distilled LoRA 4-step fro90  (~662MB)                 │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/loras" \
   "https://huggingface.co/vantagewithai/Sulphur-2-Base-Split/resolve/main/lora/ltx-2.3-22b-distilled-lora-1.1_fro90_ceil72_condsafe.safetensors"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 8/8  OmniNFT LoRA                                          │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/loras" \
   "https://huggingface.co/VasiliyWeb/OmniNFT_ComfyUI/resolve/main/OmniNFT_converted_lora.safetensors"

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ 8/8  Upscaler spaziale x2  (~1GB)                          │"
echo "└─────────────────────────────────────────────────────────────┘"
dl "$D/latent_upscale_models" \
   "https://huggingface.co/Lightricks/LTX-2.3/resolve/main/ltx-2.3-spatial-upscaler-x2-1.1.safetensors"

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  VERIFY                                                     ║"
echo "╚══════════════════════════════════════════════════════════════╝"
chk() { [ -f "$1" ] && ok "$2  →  $(du -h "$1" | cut -f1)" || warn "$2  →  MISSING"; }
chk "$D/unet/10Eros_v1-Q4_K_M.gguf"                                                          "10Eros GGUF Q4_K_M"
chk "$D/text_encoders/gemma_3_12B_it.safetensors"                                            "Gemma 3 12B IT"
chk "$D/text_encoders/ltx-2-3-22b-text_encoder.safetensors"                                  "LTX2.3 text encoder"
chk "$D/vae/ltx-2-3-22b-VAE.safetensors"                                                     "VAE LTX2.3 22B"
chk "$D/vae/ltx-2-3-22b-audio_vae.safetensors"                                               "Audio VAE LTX2.3"
chk "$D/vae/taeltx2_3.safetensors"                                                           "TAE LTX2.3"
chk "$D/loras/ltx-2.3-22b-distilled-lora-1.1_fro90_ceil72_condsafe.safetensors"             "Distilled LoRA fro90"
chk "$D/loras/OmniNFT_converted_lora.safetensors"                                            "OmniNFT LoRA"
chk "$D/latent_upscale_models/ltx-2.3-spatial-upscaler-x2-1.1.safetensors"                  "Upscaler x2"

# Custom node LTX Aspect Selector
CN="${D%/models}/custom_nodes"
mkdir -p "$CN"
NODE="$CN/ltx_aspect_selector.py"
if [ -f "$NODE" ]; then warn "already present: ltx_aspect_selector.py"
else
    info "⬇ custom node: ltx_aspect_selector.py"
    wget --header="Authorization: Bearer $HF_TOKEN" -O "$NODE" \
        "https://huggingface.co/datasets/daveinme/custom_node/resolve/main/ltx_aspect_selector.py"
    ok "ltx_aspect_selector.py"
fi

echo ""
ok "Estimated total: ~32GB"
echo "  Start: python main.py --normalvram --listen 0.0.0.0 --port 8188"
