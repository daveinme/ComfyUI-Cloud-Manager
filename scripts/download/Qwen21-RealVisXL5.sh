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

RV_REPO="SG161222/RealVisXL_V5.0"
RV_FILE="RealVisXL_V5.0_fp16.safetensors"
# Nome usato dai workflow di Dave (base_api.json di InstaAI/creepy): non cambiarlo
RV_DEST_NAME="RealVisXL V5.0.safetensors"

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

create_directories() {
    mkdir -p "${COMFYUI_DIR}/models/diffusion_models" "${COMFYUI_DIR}/models/text_encoders" \
             "${COMFYUI_DIR}/models/vae" "${COMFYUI_DIR}/models/loras" "${COMFYUI_DIR}/models/checkpoints"
    log_success "Directories ready"
}

# Dimensione esatta del file su HuggingFace (byte), vuota se non si riesce a leggerla
hf_size() {
    local repo=$1 path=$2
    curl -s -H "Authorization: Bearer ${HF_TOKEN}" "https://huggingface.co/api/models/${repo}/paths-info/main" \
        -d "paths=${path}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d[0].get('size','') if d else '')" 2>/dev/null
}

# download_model <repo> <file nel repo> <cartella> [nome di destinazione]
# Se il file c'è ma è TRONCO (dimensione diversa da HuggingFace) riprende il download invece di saltarlo.
download_model() {
    local repo=$1 file=$2 dest_dir=$3 name=${4:-$(basename "$2")}
    local dest="${dest_dir}/${name}" want have
    want=$(hf_size "$repo" "$file")
    if [ -f "$dest" ]; then
        have=$(stat -c %s "$dest")
        if [ -n "$want" ] && [ "$have" = "$want" ] && [ ! -f "${dest}.aria2" ]; then
            log_warn "$name already complete ($(du -h "$dest" | cut -f1))"; return 0
        fi
        log_warn "$name incompleto ($have / ${want:-?} byte): riprendo il download"
    fi
    aria2_bar "$name" -c -x 16 -s 16 -k 1M \
        --file-allocation=none --console-log-level=warn --summary-interval=0 --download-result=hide \
        --header="Authorization: Bearer ${HF_TOKEN}" -d "$dest_dir" -o "$name" \
        "https://huggingface.co/${repo}/resolve/main/${file}"
    have=$(stat -c %s "$dest" 2>/dev/null || echo 0)
    if [ -n "$want" ] && [ "$have" != "$want" ]; then
        log_error "$name: $have byte invece di $want — rilancia lo script"; return 1
    fi
    log_success "$name downloaded ($(du -h "$dest" | cut -f1))"
}

download_all_models() {
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║     DOWNLOAD Qwen Image 2.1 INT8 + RealVisXL V5.0 (~25 GB)   ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""
    echo "── 1/5 Qwen Image 2.1 Diffusion INT8 convrot (~7.3GB)"
    download_model "$REPO" "$DIFFUSION_FILE" "${COMFYUI_DIR}/models/diffusion_models"
    echo "── 2/5 Qwen3-VL 8B INT8 convrot Text Encoder (~9.4GB)"
    download_model "$REPO" "$TEXTENC_FILE" "${COMFYUI_DIR}/models/text_encoders"
    echo "── 3/5 Qwen Image 2.1 VAE BF16 (~680MB)"
    download_model "$REPO" "$VAE_FILE" "${COMFYUI_DIR}/models/vae"
    echo "── 4/5 Turbo LoRA rank 178 BF16, opzionale (~910MB)"
    download_model "$REPO" "$LORA_FILE" "${COMFYUI_DIR}/models/loras" || log_warn "Turbo LoRA opzionale: saltata"
    echo "── 5/5 RealVisXL V5.0 fp16 (~6.9GB)"
    download_model "$RV_REPO" "$RV_FILE" "${COMFYUI_DIR}/models/checkpoints" "$RV_DEST_NAME"
}

verify_installation() {
    echo ""
    log_info "Verifica file..."
    local all_ok=true f
    for f in "diffusion_models/qwen_image_2.1_int8_convrot.safetensors" \
             "text_encoders/qwen3vl_8b_int8_convrot.safetensors" \
             "vae/qwen_image_2.1_vae_bf16.safetensors" \
             "checkpoints/${RV_DEST_NAME}"; do
        if [ -f "${COMFYUI_DIR}/models/$f" ]; then log_success "$f ($(du -h "${COMFYUI_DIR}/models/$f" | cut -f1))"
        else log_error "$f: MANCANTE"; all_ok=false; fi
    done
    [ "$all_ok" = true ] || { log_error "Mancano dei modelli: rilancia lo script."; return 1; }
}

# ── Aggiornamento di ComfyUI all'ultima versione ufficiale (tag vX.Y.Z) ──
# Regola: mai cambiare il codice sotto un ComfyUI acceso. Si ferma, si aggiorna codice + pacchetti,
# si riavvia e si controlla la versione DAVVERO in esecuzione. Se i pacchetti falliscono si torna indietro.
comfy_api() {
    local p
    for p in 18188 8188; do curl -sf -m 5 "http://127.0.0.1:${p}/$1" 2>/dev/null && return 0; done
    return 1
}

# Versione di ComfyUI in esecuzione (vuota se è spento)
comfy_running_version() {
    comfy_api system_stats | "$1" -c "import sys,json; print(json.load(sys.stdin)['system']['comfyui_version'])" 2>/dev/null || true
}

# Vero se ci sono generazioni in corso o in coda
comfy_busy() {
    comfy_api queue | "$1" -c "import sys,json; d=json.load(sys.stdin); sys.exit(0 if d['queue_running'] or d['queue_pending'] else 1)" 2>/dev/null
}

comfy_disk_version() { sed -n 's/^__version__ = "\(.*\)"/\1/p' "${COMFYUI_DIR}/comfyui_version.py" 2>/dev/null || true; }

# Stampa i pacchetti con versione esatta (==) che non corrispondono a requirements.txt
check_pins() {
    "$1" - "${COMFYUI_DIR}/requirements.txt" <<'PY'
import re, sys
from importlib.metadata import PackageNotFoundError, version
bad = []
for line in open(sys.argv[1]):
    m = re.match(r"\s*([A-Za-z0-9_.-]+)==([^\s;#]+)", line)
    if not m:
        continue
    try:
        have = version(m[1])
    except PackageNotFoundError:
        have = "assente"
    if have != m[2]:
        bad.append(f"{m[1]}: {have} invece di {m[2]}")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
}

install_requirements() {
    if command -v uv >/dev/null 2>&1; then uv pip install -q --no-cache --python "$1" -r "${COMFYUI_DIR}/requirements.txt"
    else "$1" -m pip install -q --no-cache-dir -r "${COMFYUI_DIR}/requirements.txt"; fi
}

has_supervisor() {
    command -v supervisorctl >/dev/null 2>&1 || return 1
    supervisorctl status comfyui 2>/dev/null | grep -qE 'RUNNING|STARTING|STOPPED|EXITED|FATAL|BACKOFF'
}

update_comfyui() {
    log_info "Aggiornamento ComfyUI all'ultima versione ufficiale..."
    if ! git -C "$COMFYUI_DIR" rev-parse --git-dir >/dev/null 2>&1; then log_error "ComfyUI non è un repository git: aggiornamento saltato"; return 0; fi
    git -C "$COMFYUI_DIR" fetch --tags -q origin || { log_error "git fetch fallito: aggiornamento saltato"; return 0; }

    local disk latest prev py="" candidate bad running new_code=false supervised=false
    for candidate in /venv/main/bin/python "${COMFYUI_DIR}/venv/bin/python" "${COMFYUI_DIR}/.venv/bin/python" "$(command -v python3 || true)"; do
        if [ -n "$candidate" ] && [ -x "$candidate" ]; then py="$candidate"; break; fi
    done
    [ -n "$py" ] || { log_error "Python di ComfyUI non trovato: aggiornamento saltato"; return 0; }

    disk=$(comfy_disk_version)
    latest=$(git -C "$COMFYUI_DIR" tag -l 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1 || true)
    [ -n "$latest" ] || { log_error "Nessuna versione trovata: aggiornamento saltato"; return 0; }
    # Si cambia codice solo per salire di versione, mai per scendere
    if [ "v$disk" != "$latest" ] && [ "$(printf '%s\n' "v$disk" "$latest" | sort -V | tail -1)" = "$latest" ]; then new_code=true; fi

    running=$(comfy_running_version "$py")
    log_info "Su disco: ${disk:-?} · in esecuzione: ${running:-spento} · ultima: ${latest#v}"

    if [ "$new_code" = false ] && bad=$(check_pins "$py") && [ "$running" = "$disk" ] && [ "${MEMFD_FIXED:-false}" = false ]; then
        log_success "ComfyUI già a posto ($disk): codice, pacchetti e processo coincidono"
        return 0
    fi
    if comfy_busy "$py"; then
        log_error "ComfyUI sta generando: aggiornamento NON fatto. Rilancia lo script a coda vuota."
        return 0
    fi

    prev=$(git -C "$COMFYUI_DIR" symbolic-ref -q --short HEAD || git -C "$COMFYUI_DIR" rev-parse HEAD)
    if has_supervisor; then
        supervised=true
        log_info "Fermo ComfyUI..."
        supervisorctl stop comfyui >/dev/null 2>&1 || true
    fi

    if [ "$new_code" = true ]; then
        if git -C "$COMFYUI_DIR" checkout -q "$latest"; then log_success "Codice: ${disk:-?} -> ${latest#v}"
        else log_error "Passaggio a $latest non riuscito (modifiche locali?): resta $disk"; new_code=false; fi
    fi

    log_info "Pacchetti con $py ..."
    if install_requirements "$py" && bad=$(check_pins "$py"); then
        log_success "Pacchetti allineati a requirements.txt"
    else
        log_error "Pacchetti non allineati: ${bad:-installazione fallita}"
        if [ "$new_code" = true ]; then
            log_warn "Torno al codice di prima ($prev)"
            git -C "$COMFYUI_DIR" checkout -q "$prev" || log_error "Ritorno a $prev non riuscito"
            install_requirements "$py" || log_error "Pacchetti della versione precedente non ripristinati"
        fi
    fi

    if [ "$supervised" = false ]; then
        log_warn "Riavvio automatico non disponibile qui: RIAVVIA ComfyUI A MANO prima di usarlo"
        return 0
    fi
    log_info "Riavvio ComfyUI..."
    supervisorctl start comfyui >/dev/null 2>&1 || true
    disk=$(comfy_disk_version)
    running=""
    local i
    for ((i = 0; i < ${COMFY_WAIT:-60}; i++)); do
        running=$(comfy_running_version "$py")
        [ -n "$running" ] && break
        sleep 3
    done
    if [ -z "$running" ]; then log_error "ComfyUI non risponde: controlla con 'supervisorctl status comfyui'"; return 0; fi
    if [ "$running" != "$disk" ]; then log_error "In esecuzione $running ma su disco c'è $disk"; return 0; fi
    log_success "ComfyUI $running in esecuzione"
    if comfy_api object_info/TextEncodeQwenImage21 | grep -q TextEncodeQwenImage21; then log_success "Nodi Qwen Image 2.1 disponibili"
    else log_error "Nodi Qwen Image 2.1 assenti: questa versione di ComfyUI non li ha"; fi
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
    MEMFD_FIXED=$fixed  # update_comfyui riavvia ComfyUI se la correzione è stata appena applicata
    return 0
}

main() {
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║   misbuilt · Qwen Image 2.1 INT8 + RealVisXL V5.0 (~25 GB)   ║"
    echo "║   + aggiornamento ComfyUI all'ultima versione ufficiale      ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""
    check_dependencies
    fix_memfd
    update_comfyui
    create_directories
    download_all_models
    verify_installation
}

main "$@"
