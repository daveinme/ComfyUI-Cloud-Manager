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

# ═══ ESPERIMENTO: LoRA Viggle Remake (fl2va) sopra il merge Singularity x 10Eros (ref2va, int8) ═══
# A = merge + LoRA Viggle in bypass   B = Viggle int8 ufficiale (riferimento)

MERGE="Minimax-h3_Singularity_x_10Eros-Max_PRISM_int8.safetensors"
VIG="$HF/Viggle/Viggle-Remake/resolve/main"

# Diffusion model: merge Singularity x 10Eros PRISM INT8 (lo stesso dello script Singularity+10Eros)
dl "$D/diffusion_models" "$HF/OliviaRossi/Minimax-h3_Singularity-x-10Eros-Max_PRISM/resolve/main/$MERGE"

# Riferimento: Viggle edit INT8 (fl2va + LoRA edit già fusa)
dl "$D/diffusion_models" "$VIG/int8/viggle_remake_edit_pruned_int8_convrot.safetensors"

# Text encoder Qwen3-VL 32B INT8 + VAE video/audio
dl "$D/text_encoders" "$HF/Comfy-Org/MiniMax-H3/resolve/main/text_encoders/qwen3vl_32b_minimax_h3_int8_convrot.safetensors"
dl "$D/vae" "$HF/Comfy-Org/MiniMax-H3/resolve/main/vae/minimax_h3_video_vae_fp16.safetensors"
dl "$D/vae" "$HF/Comfy-Org/MiniMax-H3/resolve/main/vae/minimax_h3_audio_vae_fp32.safetensors"

# LoRA Viggle Remake in formato ComfyUI (edit + swap)
dl "$D/loras" "$VIG/comfyui/viggle_remake_edit_comfyui.safetensors"
dl "$D/loras" "$VIG/comfyui/viggle_remake_swap_comfyui.safetensors"

ROOT="${D%/models}"

# Custom node ComfyUI-Viggle-Remake (2 file, nessuna dipendenza extra; richiede ComfyUI >= 0.42)
NODE="$ROOT/custom_nodes/ComfyUI-Viggle-Remake"
mkdir -p "$NODE"
for f in __init__.py nodes.py; do
    [ -f "$NODE/$f" ] || curl -fsSL -H "Authorization: Bearer $HF_TOKEN" -o "$NODE/$f" "$VIG/comfyui/ComfyUI-Viggle-Remake/$f"
done
echo "✓ custom node: ComfyUI-Viggle-Remake"

# Input di esempio con i nomi attesi dai workflow
mkdir -p "$ROOT/input"
getin() { [ -f "$ROOT/input/$2" ] || curl -fsSL -H "Authorization: Bearer $HF_TOKEN" -o "$ROOT/input/$2" "$VIG/examples/inputs/$1"; }
getin edit-remove-turbines/source.mp4  remake_edit_source.mp4
getin edit-remove-turbines/ref1.png    remake_edit_ref1.png
getin edit-remove-turbines/ref2.png    remake_edit_ref2.png
getin swap-pineapple-mascot/source.mp4 remake_swap_source.mp4
getin swap-pineapple-mascot/ref1.png   remake_swap_ref1.png
getin swap-pineapple-mascot/ref2.png   remake_swap_ref2.png
echo "✓ input di esempio in $ROOT/input"

# Workflow: originali Viggle adattati a int8 (A = merge + LoRA bypass, B = Viggle int8 senza LoRA)
WF="$ROOT/user/default/workflows"
mkdir -p "$WF"
for m in edit swap; do
    T="$(mktemp)"
    curl -fsSL -H "Authorization: Bearer $HF_TOKEN" -o "$T" "$VIG/comfyui/workflows/remake_${m}_ui.json"
    sed -e "s/minimax_h3_fl2va_bf16.safetensors/$MERGE/g" \
        -e "s/qwen3vl_32b_minimax_h3_bf16.safetensors/qwen3vl_32b_minimax_h3_int8_convrot.safetensors/g" \
        "$T" > "$WF/viggle_${m}_A_Singularity10Eros.json"
    rm -f "$T"
done
# B: nel workflow porta a 0 lo strength del nodo LoRA (la LoRA è già fusa nel file Viggle int8)
T="$(mktemp)"
curl -fsSL -H "Authorization: Bearer $HF_TOKEN" -o "$T" "$VIG/comfyui/workflows/remake_edit_ui.json"
sed -e "s/minimax_h3_fl2va_bf16.safetensors/viggle_remake_edit_pruned_int8_convrot.safetensors/g" \
    -e "s/qwen3vl_32b_minimax_h3_bf16.safetensors/qwen3vl_32b_minimax_h3_int8_convrot.safetensors/g" \
    "$T" > "$WF/viggle_edit_B_riferimento.json"
rm -f "$T"
python3 - "$WF/viggle_edit_B_riferimento.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
for n in d["nodes"]:
    if n["type"] == "LoraLoaderBypassModelOnly":
        n["widgets_values"][1] = 0
json.dump(d, open(p, "w"), indent=1)
PY

# Controllo versione ComfyUI (il nodo Viggle usa comfy.audio / comfy.nested_tensor)
VER=$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+' "$ROOT/comfyui_version.py" 2>/dev/null | head -1)
if [ -n "$VER" ] && [ "$(printf '%s\n0.42.0\n' "$VER" | sort -V | head -1)" != "0.42.0" ]; then
    echo "⚠ ComfyUI $VER: Viggle è testato su 0.42.0+ — aggiorna (git pull) se i nodi Remake non compaiono"
fi
echo "✓ workflow in $WF"

echo ""
echo "✓ Download completo. Avvia ComfyUI con: --reserve-vram 4  (alza se 'CUDA error: invalid argument')"
