#!/bin/bash
set -e

[ -n "$HF_TOKEN" ] || { echo "❌ HF_TOKEN is not set — set it in Settings"; exit 1; }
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
DL_TOTAL=${DL_TOTAL:-5}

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


mkdir -p "$D/diffusion_models" "$D/vae" "$D/text_encoders" "$D/loras"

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

# Diffusion model MiniMax H3 Singularity x 10Eros-Max PRISM INT8 (merge OliviaRossi)
dl "$D/diffusion_models" "$HF/OliviaRossi/Minimax-h3_Singularity-x-10Eros-Max_PRISM/resolve/main/Minimax-h3_Singularity_x_10Eros-Max_PRISM_int8.safetensors"

# Text encoder Qwen3-VL 32B INT8 (convrot)
dl "$D/text_encoders" "$HF/Comfy-Org/MiniMax-H3/resolve/main/text_encoders/qwen3vl_32b_minimax_h3_int8_convrot.safetensors"

# VAE video + audio
dl "$D/vae" "$HF/Comfy-Org/MiniMax-H3/resolve/main/vae/minimax_h3_video_vae_fp16.safetensors"
dl "$D/vae" "$HF/Comfy-Org/MiniMax-H3/resolve/main/vae/minimax_h3_audio_vae_fp32.safetensors"

# LoRA Turbo 4 step ref2v (consigliata dal model card Singularity)
dl "$D/loras" "$HF/lightx2v/Minimax-h3-Turbo/resolve/main/minimax_h3_ref2v_turbo_4step_v0.1_comfyui_bf16.safetensors"

# Custom node: MiniMax H3 Prompt Writer
CN="${D%/models}/custom_nodes"
mkdir -p "$CN"
NODE="$CN/ComfyUI-MiniMaxH3-Prompt-Writer"
if [ -d "$NODE" ]; then
    echo "⏭ already present: ComfyUI-MiniMaxH3-Prompt-Writer"
else
    echo "⬇ cloning custom node: ComfyUI-MiniMaxH3-Prompt-Writer"
    git clone "https://github.com/duckyshell/ComfyUI-MiniMaxH3-Prompt-Writer.git" "$NODE"
fi
if [ -f "$NODE/requirements.txt" ]; then
    echo "📦 Installing ComfyUI-MiniMaxH3-Prompt-Writer dependencies..."
    pip install -q -r "$NODE/requirements.txt"
fi

# Fix bug nodo: registra categoria "LLM" ma la interroga come "llm" (KeyError)
INIT_PY="$NODE/__init__.py"
if [ -f "$INIT_PY" ] && ! grep -q 'add_model_folder_path("llm"' "$INIT_PY"; then
    echo "🔧 Patching ComfyUI-MiniMaxH3-Prompt-Writer: aggiungo categoria 'llm' minuscola"
    sed -i '/add_model_folder_path("LLM"/a folder_paths.add_model_folder_path("llm", str(LLM_MODELS_DIRECTORY), is_default=True)' "$INIT_PY"
fi

# Provider "Direct GGUF": richiede il modulo llama-cpp-python (wheel CUDA precompilata)
if ! python3 -c "import llama_cpp" &>/dev/null; then
    echo "📦 Installing llama-cpp-python (CUDA wheel, no build required)..."
    CUDA_TAG="cu124"
    pip install -q "llama-cpp-python>=0.3.34,<0.4" \
        --extra-index-url "https://abetlen.github.io/llama-cpp-python/whl/${CUDA_TAG}" \
        || pip install -q "llama-cpp-python>=0.3.34,<0.4"
fi

echo ""
echo "✓ Download complete. All files are in $D"
