"""ComfyUI + MiniMax H3 (ref2va) su Modal — UI interattiva.

Setup:
    modal secret create comfy-gate TOKEN=<stringa-lunga-a-caso>
    modal run modal/h3_ui.py::download     # una volta sola, ~55 GB
    modal deploy modal/h3_ui.py

Accesso:
    https://<workspace>--minimax-h3-ui-ui.modal.run/?k=<TOKEN>
"""

import os
import subprocess
import threading
import time
from pathlib import Path

import modal

# --- Config ---------------------------------------------------------------

GPU = "L40S"
COMFY = "/root/comfy/ComfyUI"
# Le Volume si montano fuori da ComfyUI: `comfy install` popola models/ e user/,
# e Modal rifiuta di montare su un path non vuoto. I contenuti vengono
# ricollegati con symlink all'avvio.
MODELS = "/vol/models"
USERDATA = "/vol/user"
OUTPUT = "/vol/output"
PORT = 8188        # ComfyUI, solo su 127.0.0.1
GATE_PORT = 8000   # proxy a token, esposto da Modal
MINUTES = 60

HF_REPO = "Comfy-Org/MiniMax-H3"

# (path nel repo HF, cartella ComfyUI di destinazione)
# Varianti INT8 convrot: sicure su Ada (L40S). La nvfp4_awq del text encoder
# e' nativa Blackwell — non usarla qui.
WEIGHTS = [
    ("diffusion_models/minimax_h3_ref2va_pruned_int8_convrot.safetensors", "diffusion_models"),
    ("text_encoders/qwen3vl_32b_minimax_h3_int8_convrot.safetensors", "text_encoders"),
    ("vae/minimax_h3_video_vae_fp16.safetensors", "vae"),
    ("vae/minimax_h3_audio_vae_fp32.safetensors", "vae"),
    ("loras/minimax_h3_ref2v_turbo_4step_v0.1_comfyui_bf16.safetensors", "loras"),
]

# --- Volumes --------------------------------------------------------------

models_vol = modal.Volume.from_name("minimax-h3-models", create_if_missing=True)
user_vol = modal.Volume.from_name("comfy-userdata", create_if_missing=True)
output_vol = modal.Volume.from_name("comfy-output", create_if_missing=True)

# --- Image ----------------------------------------------------------------

image = (
    modal.Image.debian_slim(python_version="3.12")
    .apt_install("git", "ffmpeg", "libgl1", "libglib2.0-0", "aria2")
    .pip_install(
        "comfy-cli",
        "huggingface_hub[hf_xet]",
        "fastapi[standard]",
        "uvicorn",
        "httpx",
        "websockets",
    )
    .run_commands("comfy --skip-prompt install --fast-deps --nvidia")
    .env({"HF_XET_HIGH_PERFORMANCE": "1"})
    .add_local_file(Path(__file__).parent / "gate.py", "/root/gate.py", copy=True)
)

app = modal.App("minimax-h3-ui", image=image)
gate = modal.Secret.from_name("comfy-gate")


# --- Download pesi --------------------------------------------------------


@app.function(
    volumes={MODELS: models_vol},
    timeout=120 * MINUTES,
    # HF_TOKEN alza di molto il rate limit: senza, il download anonimo viene
    # throttlato a ~10 MiB/s.  modal secret create huggingface HF_TOKEN=hf_xxx
    secrets=[modal.Secret.from_name("huggingface")],
)
def download():
    """Scarica i pesi ref2va nella Volume.

    aria2 scrive direttamente nella Volume (niente staging in /tmp, che con
    file da 27 GB esauriva il disco effimero) e riprende i download interrotti.
    Idempotente: salta cio' che e' gia' completo.
    """
    for repo_path, dest_dir in WEIGHTS:
        fname = repo_path.split("/")[-1]
        dest = Path(MODELS) / dest_dir / fname
        if dest.exists() and not Path(f"{dest}.aria2").exists():
            print(f"skip  {fname}")
            continue

        print(f"get   {fname}")
        dest.parent.mkdir(parents=True, exist_ok=True)

        # -x8: oltre questa soglia HF tende a throttlare invece di accelerare.
        cmd = [
            "aria2c",
            "-x8", "-s8", "-k16M",
            "--continue=true",
            "--auto-file-renaming=false",
            "--summary-interval=30",
            "--file-allocation=none",
            "-d", str(dest.parent),
            "-o", fname,
        ]
        hf_token = os.environ.get("HF_TOKEN")
        if hf_token:
            cmd += [f"--header=Authorization: Bearer {hf_token}"]
        cmd.append(f"https://huggingface.co/{HF_REPO}/resolve/main/{repo_path}")

        subprocess.run(cmd, check=True)
        models_vol.commit()
        print(f"done  {fname}")

    subprocess.run(["du", "-sh", MODELS], check=False)
    subprocess.run(["find", MODELS, "-name", "*.safetensors", "-size", "+1G"], check=False)


def _link_volumes():
    """Collega le Volume dentro ComfyUI via symlink.

    models/: per ogni sottocartella nella Volume, sostituisce quella di ComfyUI
    con un link (le altre restano quelle native).
    user/: link dell'intera cartella.
    """
    from pathlib import Path

    comfy_models = Path(COMFY) / "models"
    for src in Path(MODELS).iterdir():
        if not src.is_dir():
            continue
        dst = comfy_models / src.name
        if dst.is_symlink():
            continue
        if dst.exists():
            subprocess.run(["rm", "-rf", str(dst)], check=True)
        dst.symlink_to(src)

    for target, vol_path in (("user", USERDATA), ("output", OUTPUT)):
        link = Path(COMFY) / target
        if link.is_symlink():
            continue
        if link.exists():
            subprocess.run(["rm", "-rf", str(link)], check=True)
        Path(vol_path).mkdir(parents=True, exist_ok=True)
        link.symlink_to(vol_path)


# --- UI ComfyUI -----------------------------------------------------------


@app.function(
    gpu=GPU,
    volumes={MODELS: models_vol, USERDATA: user_vol, OUTPUT: output_vol},
    secrets=[gate],
    timeout=120 * MINUTES,
    # 60s invece di 10 min: l'idle era il 76% del costo per video ($0.32 su
    # $0.42). Con uso sporadico conviene ripagare il cold start; in sessione
    # continuativa alzalo di nuovo.
    scaledown_window=60,
    max_containers=1,
)
@modal.concurrent(max_inputs=10)
@modal.web_server(GATE_PORT, startup_timeout=15 * MINUTES)
def ui():
    """ComfyUI dietro un gate a token (gate.py), su GATE_PORT.

    Proxy auth di Modal non e' usabile per una UI: richiede header custom che
    un browser non manda. Il gate accetta ?k=<TOKEN> e posa un cookie.

    VRAM: su L40S (48 GB) il diffusion model INT8 (21 GB) e il text encoder
    INT8 (27 GB) non stanno in VRAM insieme. Se ne occupa DynamicVRAM, attivo
    di default. Se vedi OOM, aggiungi --novram (o --reserve-vram 2).
    """
    _link_volumes()

    # main.py diretto invece di `comfy launch`: comfy-cli riscrive gli argomenti
    # dalla sua config e ignorava --listen/--port passati dopo il --.
    # --enable-cors-header: il proxy inoltra Host locale mentre Origin e' il
    # dominio modal.run; senza, ComfyUI rifiuta gli asset con 403.
    # --cache-none: i pesi sommano 48 GB su 48 GB di VRAM, quindi tenere in
    # cache il text encoder (27 GB) dopo il conditioning costringe il diffusion
    # model a girare sotto swap. Scaricare cio' che non serve libera VRAM per
    # il sampling.
    subprocess.Popen(
        [
            "python", "main.py",
            "--listen", "0.0.0.0",
            "--port", str(PORT),
            "--enable-cors-header",
            "--cache-none",
        ],
        cwd=COMFY,
    )

    # Campionamento VRAM nei log, per capire se il sampling gira sotto swap:
    #   modal app logs minimax-h3-ui 2>&1 | grep '\[vram\]'
    # Utilization alta con memory.used inchiodata al massimo = swap.
    def _vram_loop():
        q = "--query-gpu=memory.used,memory.total,utilization.gpu"
        while True:
            try:
                out = subprocess.run(
                    ["nvidia-smi", q, "--format=csv,noheader,nounits"],
                    capture_output=True, text=True, timeout=10,
                )
                print(f"[vram] {out.stdout.strip()}", flush=True)
            except Exception:
                pass
            time.sleep(5)

    threading.Thread(target=_vram_loop, daemon=True).start()
    # Commit periodico: gli output sopravvivono anche a una terminazione brusca.
    def _commit_loop():
        while True:
            time.sleep(60)
            try:
                output_vol.commit()
                user_vol.commit()
            except Exception:
                pass

    threading.Thread(target=_commit_loop, daemon=True).start()

    subprocess.Popen(
        f"uvicorn gate:web --host 0.0.0.0 --port {GATE_PORT}",
        shell=True,
        cwd="/root",
        env={**os.environ, "COMFY_PORT": str(PORT)},
    )
