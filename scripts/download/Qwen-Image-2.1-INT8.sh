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

REPO="Comfy-Org/Qwen-Image-2.1"
DIFFUSION_FILE="diffusion_models/qwen_image_2.1_int8_convrot.safetensors"
TEXTENC_FILE="text_encoders/qwen3vl_8b_int8_convrot.safetensors"
VAE_FILE="vae/qwen_image_2.1_vae_bf16.safetensors"
LORA_FILE="loras/qwen_image_2.1_turbo_lora_avg_rank_178_bf16.safetensors"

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
    echo "║        DOWNLOAD MODELLI Qwen Image 2.1 INT8 (Comfy-Org)      ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""
    log_info "Total to download: ~18.2GB (INT8 convrot)"
    echo ""

    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 1/4 - Qwen Image 2.1 Diffusion INT8 convrot - ~7.3GB        │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$REPO" "$DIFFUSION_FILE" "${COMFYUI_DIR}/models/diffusion_models"

    echo ""
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 2/4 - Qwen3-VL 8B INT8 convrot Text Encoder - ~9.4GB        │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$REPO" "$TEXTENC_FILE" "${COMFYUI_DIR}/models/text_encoders"

    echo ""
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 3/4 - Qwen Image 2.1 VAE BF16 - ~680MB                      │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$REPO" "$VAE_FILE" "${COMFYUI_DIR}/models/vae"

    echo ""
    echo "┌─────────────────────────────────────────────────────────────┐"
    echo "│ 4/4 - Turbo LoRA rank 178 BF16 (optional) - ~910MB          │"
    echo "└─────────────────────────────────────────────────────────────┘"
    download_model "$REPO" "$LORA_FILE" "${COMFYUI_DIR}/models/loras"
}

verify_installation() {
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║           INSTALLATION VERIFY                                ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""

    local all_ok=true

    [ -f "${COMFYUI_DIR}/models/diffusion_models/qwen_image_2.1_int8_convrot.safetensors" ] \
        && log_success "Diffusion Model INT8: $(du -h "${COMFYUI_DIR}/models/diffusion_models/qwen_image_2.1_int8_convrot.safetensors" | cut -f1)" \
        || { log_error "Diffusion Model INT8: MISSING"; all_ok=false; }

    [ -f "${COMFYUI_DIR}/models/text_encoders/qwen3vl_8b_int8_convrot.safetensors" ] \
        && log_success "Text Encoder Qwen3-VL 8B: $(du -h "${COMFYUI_DIR}/models/text_encoders/qwen3vl_8b_int8_convrot.safetensors" | cut -f1)" \
        || { log_error "Text Encoder: MISSING"; all_ok=false; }

    [ -f "${COMFYUI_DIR}/models/vae/qwen_image_2.1_vae_bf16.safetensors" ] \
        && log_success "VAE: $(du -h "${COMFYUI_DIR}/models/vae/qwen_image_2.1_vae_bf16.safetensors" | cut -f1)" \
        || { log_error "VAE: MISSING"; all_ok=false; }

    [ -f "${COMFYUI_DIR}/models/loras/qwen_image_2.1_turbo_lora_avg_rank_178_bf16.safetensors" ] \
        && log_success "Turbo LoRA (opzionale): $(du -h "${COMFYUI_DIR}/models/loras/qwen_image_2.1_turbo_lora_avg_rank_178_bf16.safetensors" | cut -f1)" \
        || log_warn "Turbo LoRA: not downloaded (optional)"

    echo ""
    if [ "$all_ok" = true ]; then
        log_success "All essential models installed successfully!"
    else
        log_error "Some models are missing. Re-run the script."; return 1
    fi
}

# ── Correzione definitiva "module 'os' has no attribute 'memfd_create'" ──
# Alcuni Python (es. /venv/main di Vast, Python di uv) sono compilati senza os.memfd_create
# e Qwen Image 2.1 / Comfy-Aimdo lo richiede. Installiamo nel site-packages di ogni Python
# di ComfyUI un piccolo modulo caricato all'avvio (.pth) che aggiunge la funzione via libc.
fix_memfd() {
    log_info "Checking os.memfd_create..."
    local py candidates=("/venv/main/bin/python" "${COMFYUI_DIR}/venv/bin/python" "${COMFYUI_DIR}/.venv/bin/python" "$(command -v python3 || true)")
    local fixed=false
    for py in "${candidates[@]}"; do
        [ -n "$py" ] && [ -x "$py" ] || continue
        if "$py" -c "import os,sys; sys.exit(0 if hasattr(os,'memfd_create') else 1)" 2>/dev/null; then
            log_success "memfd_create OK in $py"
            continue
        fi
        local sp
        sp=$("$py" -c "import sysconfig; print(sysconfig.get_paths()['purelib'])") || continue
        cat > "${sp}/memfd_shim.py" <<'SHIM'
"""Aggiunge os.memfd_create ai Python che ne sono privi (build contro glibc < 2.27, es. Python di uv/Vast).
Caricato a ogni avvio dal file memfd_shim.pth nella stessa cartella site-packages."""
import os
import sys

if sys.platform.startswith("linux") and not hasattr(os, "memfd_create"):
    import ctypes

    _libc = ctypes.CDLL(None, use_errno=True)
    _memfd = _libc.memfd_create
    _memfd.argtypes = [ctypes.c_char_p, ctypes.c_uint]
    _memfd.restype = ctypes.c_int

    for _name, _value in (("MFD_CLOEXEC", 1), ("MFD_ALLOW_SEALING", 2), ("MFD_HUGETLB", 4)):
        if not hasattr(os, _name):
            setattr(os, _name, _value)

    def memfd_create(name, flags=os.MFD_CLOEXEC):
        if isinstance(name, str):
            name = name.encode()
        fd = _memfd(name, flags)
        if fd < 0:
            err = ctypes.get_errno()
            raise OSError(err, os.strerror(err))
        return fd

    os.memfd_create = memfd_create
SHIM
        echo "import memfd_shim" > "${sp}/memfd_shim.pth"
        if "$py" -c "import os; fd=os.memfd_create('check'); os.close(fd)" 2>/dev/null; then
            log_success "memfd_create aggiunto a $py (${sp}/memfd_shim.py)"
            fixed=true
        else
            log_error "memfd_create: correzione non riuscita per $py"
        fi
    done
    [ "$fixed" = true ] && log_warn "Riavvia ComfyUI per applicare la correzione memfd_create"
    return 0
}

main() {
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║      Qwen Image 2.1 INT8 model download for COMFYUI          ║"
    echo "║      Comfy-Org INT8 convrot - Total: ~18.2GB                 ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""

    check_dependencies
    fix_memfd
    create_directories
    download_all_models
    verify_installation
}

main "$@"
