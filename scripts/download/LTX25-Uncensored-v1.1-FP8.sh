#!/bin/bash
set -e

[ -n "$HF_TOKEN" ] || { echo "❌ HF_TOKEN is not set — set it in Settings"; exit 1; }
export HF_TOKEN
HF="https://huggingface.co"
REPO="$HF/ChrisColeTech/LTX-2.5-uncensored-v1.1-FP8/resolve/main"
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

mkdir -p "$D/diffusion_models" "$D/vae" "$D/text_encoders" "$D/latent_upscale_models"

TOTAL=6
IDX=0

# Barra di progresso testuale a larghezza fissa (aria2 non ne fornisce una propria).
bar() {
    local pct=$1 width=28 filled i out=""
    filled=$(( pct * width / 100 ))
    for ((i=0; i<width; i++)); do
        if [ $i -lt $filled ]; then out="${out}█"; else out="${out}░"; fi
    done
    printf '%s' "$out"
}

dl() {
    local dest_dir="$1" url="$2"
    local filename dest
    filename=$(basename "$url" | cut -d'?' -f1)
    dest="${dest_dir}/${filename}"
    IDX=$((IDX + 1))

    if [ -f "$dest" ]; then
        echo "⏭ [$IDX/$TOTAL] already present: $filename"
        return 0
    fi

    echo "⬇ [$IDX/$TOTAL] $filename"

    # aria2 stampa righe tipo:
    # [#a1b2c3 12GiB/21GiB(57%) CN:16 DL:120MiB ETA:1m30s]
    # Le trasformo in una barra su riga singola riscritta con \r.
    set +e
    aria2c -c -x 16 -s 16 -k 1M \
        --file-allocation=none \
        --console-log-level=warn --summary-interval=0 --download-result=hide \
        --header="Authorization: Bearer $HF_TOKEN" \
        -d "$dest_dir" -o "$filename" "$url" 2>&1 |
    while IFS= read -r line; do
        if [[ "$line" =~ ([0-9.]+[KMGT]?i?B)/([0-9.]+[KMGT]?i?B)\(([0-9]+)%\) ]]; then
            done_sz="${BASH_REMATCH[1]}"; tot_sz="${BASH_REMATCH[2]}"; pct="${BASH_REMATCH[3]}"
            dl_speed=""; eta=""
            [[ "$line" =~ DL:([0-9.]+[KMGT]?i?B) ]] && dl_speed="${BASH_REMATCH[1]}/s"
            [[ "$line" =~ ETA:([0-9hmsd]+)      ]] && eta="ETA ${BASH_REMATCH[1]}"
            printf '\r  [%s] %3s%%  %s/%s  %s  %s   ' \
                "$(bar "$pct")" "$pct" "$done_sz" "$tot_sz" "$dl_speed" "$eta"
        elif [[ -n "$line" && ! "$line" =~ ^(\*\*\*|===|---|FILE:|\[MEMORY|\[#[0-9a-f]+\ |[0-9a-f]{6}\|) ]] \
             && [[ ! "$line" =~ (Status\ Legend|Legenda|gID|Download\ Results|Risultati|completato\.|completed\.) ]]; then
            printf '\r\033[K%s\n' "$line"
        fi
    done
    rc=${PIPESTATUS[0]}
    set -e

    if [ "$rc" -ne 0 ]; then
        printf '\r\033[K'
        echo "❌ [$IDX/$TOTAL] download failed: $filename (aria2 exit $rc)"
        exit 1
    fi

    printf '\r  [%s] 100%%                                   \n' "$(bar 100)"
    if [ -f "$dest" ]; then
        sz=$(du -h "$dest" | cut -f1)
        echo "✅ [$IDX/$TOTAL] $filename ($sz)"
    else
        echo "❌ [$IDX/$TOTAL] file missing after download: $filename"; exit 1
    fi
}

# Diffusion model LTX 2.5 uncensored v1.1 — FP8 scaled (consigliato dall'autore, ~21.5 GB)
# LoRA già fuse nei pesi: Eros10 NSFW, DMD distilled, IC-LoRA, IC-LoRA Detailer, Img2Vid
dl "$D/diffusion_models" "$REPO/split/diffusion_models/ltx25_uncensored_v1.1-fp8_scaled.safetensors"

# Text encoder Gemma 4 12B uncensored INT8 (proiezioni LTX incluse, nessun file extra)
dl "$D/text_encoders" "$REPO/split/text_encoders/gemma4_12b_ltx25_uncensored-int8.safetensors"

# VAE video + audio
dl "$D/vae" "$REPO/split/vae/ltx25_uncensored_video_vae.safetensors"
dl "$D/vae" "$REPO/split/vae/ltx25_uncensored_audio_vae.safetensors"

# Latent upscaler x2 (spaziale + temporale)
dl "$D/latent_upscale_models" "$REPO/split/latent_upscale_models/ltx-2.5-latent-spatial-upscaler-x2-bf16-1.0.safetensors"
dl "$D/latent_upscale_models" "$REPO/split/latent_upscale_models/ltx-2.5-latent-temporal-upscaler-x2-bf16-1.0.safetensors"

# Nodo custom GGUF loader aggiornato (richiesto dall'autore del modello)
CN="${D%/models}/custom_nodes"
mkdir -p "$CN"
if [ -d "$CN/ComfyUI-GGUF" ]; then
    echo "⏭ already present: ComfyUI-GGUF"
else
    echo "⬇ cloning: ComfyUI-GGUF (loader aggiornato)"
    git clone https://github.com/city96/ComfyUI-GGUF "$CN/ComfyUI-GGUF"
fi

echo ""
echo "✓ Download complete ($TOTAL file). All files are in $D"
echo "  Settings consigliati: 1280x720, 124 frames, 24 fps, 8 steps, CFG 1.0"
