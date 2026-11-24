#!/bin/bash
set -e

[ -n "$HF_TOKEN" ]      || { echo "❌ HF_TOKEN is not set — set it in Settings"; exit 1; }
[ -n "$CIVITAI_TOKEN" ] || { echo "❌ CIVITAI_TOKEN is not set — set it in Settings"; exit 1; }
export HF_TOKEN
HF="https://huggingface.co"
if   [ -d "/workspace/runpod-slim/ComfyUI" ]; then D="/workspace/runpod-slim/ComfyUI/models"
elif [ -d "/workspace/ComfyUI" ]; then D="/workspace/ComfyUI/models"
elif [ -d "$HOME/ComfyUI" ];      then D="$HOME/ComfyUI/models"
elif [ -d "/opt/ComfyUI" ];       then D="/opt/ComfyUI/models"
elif [ -d "/app/ComfyUI" ];       then D="/app/ComfyUI/models"
else
    read -rp "ComfyUI/models path: " D
    [ -d "$D" ] || { echo "❌ Directory not found"; exit 1; }
fi
echo "📂 Models: $D"

ensure_aria2() {
    command -v aria2c &>/dev/null && return 0
    echo "📦 Installing aria2..."
    if   command -v apt-get &>/dev/null; then apt-get update -qq && apt-get install -y -qq aria2
    elif command -v dnf     &>/dev/null; then dnf install -y -q aria2
    elif command -v yum     &>/dev/null; then yum install -y -q aria2
    elif command -v pacman  &>/dev/null; then pacman -Sy --noconfirm aria2
    elif command -v apk     &>/dev/null; then apk add --no-cache aria2
    elif command -v brew    &>/dev/null; then brew install aria2
    else echo "❌ aria2 not found and no supported package manager"; exit 1
    fi
    command -v aria2c &>/dev/null || { echo "❌ aria2 installation failed"; exit 1; }
}
ensure_aria2

# ── Barra di progresso (aria2 non ne fornisce una propria) ──
# Le righe [#id 12GiB/21GiB(57%) CN:16 DL:120MiB ETA:1m30s] emesse da aria2
# vengono riscritte come barra su riga singola aggiornata con \r.
DL_IDX=0
DL_TOTAL=${DL_TOTAL:-15}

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


mkdir -p "$D/diffusion_models" "$D/vae" "$D/text_encoders" "$D/latent_upscale_models" "$D/loras"

dl() {
    local dest_dir="$1"
    local url="$2"
    local filename=$(basename "$url" | cut -d'?' -f1)
    local dest="${dest_dir}/${filename}"
    if [ -f "$dest" ]; then
        echo "⏭ already present: $filename"
        return 0
    fi
    aria2_bar "${dest##*/}" -c -x 16 -s 16 -k 1M \
        --file-allocation=none --console-log-level=warn --summary-interval=0 --download-result=hide --header="Authorization: Bearer $HF_TOKEN" -d "$(dirname "$dest")" -o "$(basename "$dest")" "$url"
}

dl_civitai() {
    local dest_dir="$1" url="$2" name="$3"
    local dest="$dest_dir/$name"
    if [ -f "$dest" ]; then echo "⏭ already present: $name"; return 0; fi
    aria2_bar "$name" -c -x 16 -s 16 -k 1M \
        --file-allocation=none --console-log-level=warn --summary-interval=0 --download-result=hide --header="Authorization: Bearer ${CIVITAI_TOKEN}" --user-agent="Mozilla/5.0" -d "$dest_dir" -o "$name" "$url"
}

# Modello principale 22B Distilled 1.1 (VAE incluso)
dl "$D/diffusion_models" "$HF/Lightricks/LTX-2.3/resolve/main/ltx-2.3-22b-distilled-1.1.safetensors"

# Modello dev FP8 base (~29.6GB)
dl "$D/checkpoints" "$HF/Lightricks/LTX-2.3-fp8/resolve/main/ltx-2.3-22b-dev-fp8.safetensors"

# Text encoder Gemma 3 12B (fp4 mixed, versione leggera per ComfyUI)
dl "$D/loras" "$HF/Comfy-Org/ltx-2/resolve/main/split_files/loras/gemma-3-12b-it-abliterated_heretic_lora_rank64_bf16.safetensors"
dl "$D/text_encoders" "$HF/Comfy-Org/ltx-2/resolve/main/split_files/text_encoders/gemma_3_12B_it_fp4_mixed.safetensors"

# Upscaler spaziale
dl "$D/latent_upscale_models" "$HF/Lightricks/LTX-2.3/resolve/main/ltx-2.3-spatial-upscaler-x2-1.1.safetensors"

# LoRA distilled 1.1
dl "$D/loras" "$HF/Lightricks/LTX-2.3/resolve/main/ltx-2.3-22b-distilled-lora-384-1.1.safetensors"
dl "$D/loras" "$HF/Kijai/LTX2.3_comfy/resolve/main/loras/ltx-2.3-22b-distilled-1.1_lora-dynamic_fro09_avg_rank_111_bf16.safetensors"

# LoRA sperimentale SulphurAI
dl "$D/loras" "$HF/SulphurAI/Sulphur-2-base/resolve/main/experimental/sulphur_experimental_lora_v1.safetensors"

# VAE separati (audio + video) e tiny VAE
dl "$D/vae" "$HF/Kijai/LTX2.3_comfy/resolve/main/vae/LTX23_video_vae_bf16.safetensors"
dl "$D/vae" "$HF/unsloth/LTX-2.3-GGUF/resolve/main/vae/ltx-2.3-22b-dev_audio_vae.safetensors"
dl "$D/vae" "$HF/Kijai/LTX2.3_comfy/resolve/main/vae/taeltx2_3.safetensors"

# Text projection
dl "$D/text_encoders" "$HF/Kijai/LTX2.3_comfy/resolve/main/text_encoders/ltx-2.3_text_projection_bf16.safetensors"

# IC-LoRA per preservazione identità e motion tracking
dl "$D/loras" "$HF/Lightricks/LTX-2.3-22b-IC-LoRA-Union-Control/resolve/main/ltx-2.3-22b-ic-lora-union-control-ref0.5.safetensors?download=true"

# ID-LoRA per coerenza viso
dl "$D/loras" "https://huggingface.co/AviadDahan/LTX-2.3-ID-LoRA-CelebVHQ-3K/resolve/main/lora_weights.safetensors"

# LTX 2.3 Enhancers (CivitAI)
dl_civitai "$D/loras" "https://civitai.red/api/download/models/2849716?type=Model&format=SafeTensor" "ltx23-enhancers.safetensors"

# Nodo custom WhatDreamsCost
CN="${D%/models}/custom_nodes"
mkdir -p "$CN"
if [ -d "$CN/WhatDreamsCost-ComfyUI" ]; then
    echo "⏭ already present: WhatDreamsCost-ComfyUI"
else
    echo "⬇ cloning: WhatDreamsCost-ComfyUI"
    git clone https://github.com/WhatDreamscost/WhatDreamsCost-ComfyUI "$CN/WhatDreamsCost-ComfyUI"
fi

# Nodo custom LTX Aspect Selector
CN="${D%/models}/custom_nodes"
mkdir -p "$CN"
NODE="$CN/ltx_aspect_selector.py"
if [ -f "$NODE" ]; then
    echo "⏭ already present: ltx_aspect_selector.py"
else
    echo "⬇ custom node: ltx_aspect_selector.py"
    aria2c -c -x 4 -s 4 --file-allocation=none --console-log-level=warn \
        --header="Authorization: Bearer $HF_TOKEN" \
        -d "$(dirname "$NODE")" -o "$(basename "$NODE")" \
        "https://huggingface.co/datasets/daveinme/custom_node/resolve/main/ltx_aspect_selector.py"
fi

echo ""
echo "✓ Download complete. All files are in $D"
