#!/bin/bash
set -e

# =============================================================================
# Gemma4-12B-QAT-Uncensored-HauhauCS-Balanced (GGUF Q4_K_M) via Ollama
# Modello Ollama: baytout3/gemma4-12b-qat-uncensored-hauhaucs-balanced:q4_k_m
# https://huggingface.co/HauhauCS/Gemma4-12B-QAT-Uncensored-HauhauCS-Balanced
# =============================================================================

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info() { echo -e "${BLUE}ℹ️  $1${NC}"; }
ok()   { echo -e "${GREEN}✅ $1${NC}"; }
warn() { echo -e "${YELLOW}⚠️  $1${NC}"; }

OLLAMA_MODEL="baytout3/gemma4-12b-qat-uncensored-hauhaucs-balanced:q4_k_m"

# ── Installazione Ollama ──
echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  INSTALLING Ollama                                            ║"
echo "╚══════════════════════════════════════════════════════════════╝"

if command -v ollama &>/dev/null; then
    warn "Ollama already installed ($(ollama --version 2>/dev/null | head -1))"
else
    info "⬇ installing Ollama..."
    curl -fsSL https://ollama.com/install.sh | sh
    command -v ollama &>/dev/null || { echo "❌ Ollama installation failed"; exit 1; }
    ok "Ollama installed"
fi

# ── Avvio del server Ollama (se non già attivo) ──
if ! curl -s -o /dev/null "http://127.0.0.1:11434"; then
    info "Starting ollama serve in background..."
    nohup ollama serve >/var/log/ollama.log 2>&1 &
    for i in $(seq 1 30); do
        curl -s -o /dev/null "http://127.0.0.1:11434" && break
        sleep 1
    done
    curl -s -o /dev/null "http://127.0.0.1:11434" || { echo "❌ ollama serve did not start — check /var/log/ollama.log"; exit 1; }
    ok "ollama serve running"
else
    warn "ollama serve already running"
fi

# ── Pull del modello ──
echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║   Gemma4-12B-QAT-Uncensored-HauhauCS-Balanced  ·  Q4_K_M      ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

if ollama list | grep -q "^${OLLAMA_MODEL%%:*}:"; then
    warn "already present: $OLLAMA_MODEL"
else
    info "⬇ pulling $OLLAMA_MODEL (~7.3GB)"
    ollama pull "$OLLAMA_MODEL"
    ok "$OLLAMA_MODEL"
fi

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  VERIFY                                                       ║"
echo "╚══════════════════════════════════════════════════════════════╝"
ollama list | grep "${OLLAMA_MODEL%%:*}" && ok "Modello disponibile in Ollama" || warn "Modello non trovato: ripeti il pull"

echo ""
ok "Setup completato"
echo "  Server Ollama attivo su: http://0.0.0.0:11434"
echo "  Test rapido: ollama run $OLLAMA_MODEL \"ciao\""
echo ""
echo "  Nell'estensione/nodo ComfyUI che usa un provider locale Ollama, imposta:"
echo "    endpoint: http://127.0.0.1:11434"
echo "    modello:  $OLLAMA_MODEL"
