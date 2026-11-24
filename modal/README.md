# MiniMax H3 (ref2va) su Modal

ComfyUI serverless su L40S, raggiungibile da browser su qualsiasi dispositivo.
Complementare a Vast.ai, non sostitutivo: conviene per uso sporadico/mobile,
Vast.ai resta piu' economico nelle sessioni lunghe.

## Setup

```bash
pip install modal && modal setup

# token di accesso alla UI (scegline uno lungo e casuale)
modal secret create comfy-gate TOKEN=$(openssl rand -hex 24)

# download pesi nella Volume — una volta sola, ~55 GB, gira su CPU
modal run modal/h3_ui.py::download

modal deploy modal/h3_ui.py
```

L'URL stampato dal deploy va aperto con il token:

```
https://<workspace>--minimax-h3-ui-ui.modal.run/?k=<TOKEN>
```

Il token finisce in un cookie (30 giorni), poi basta l'URL nudo.
Recuperarlo: `modal secret list` non mostra i valori — tienilo nel password manager.

## Cosa viene scaricato

| File | Dir | Size |
|---|---|---|
| `minimax_h3_ref2va_pruned_int8_convrot` | `diffusion_models/` | 21.0 GB |
| `qwen3vl_32b_minimax_h3_int8_convrot` | `text_encoders/` | 27.1 GB |
| `minimax_h3_video_vae_fp16` | `vae/` | 5.2 GB |
| `minimax_h3_audio_vae_fp32` | `vae/` | 0.6 GB |
| `minimax_h3_ref2v_turbo_4step_v0.1` | `loras/` | 2.0 GB |

Totale ~56 GB. Storage: 1 TiB/mese gratis, quindi $0.

**Text encoder INT8, non NVFP4.** La variante `nvfp4_awq` (15.7 GB) e' nativa
Blackwell; su L40S (Ada) non e' accelerata e rischia di non caricare.

## VRAM: il punto fragile

L40S ha 48 GB. Diffusion model (21 GB) + text encoder (27 GB) = 48 GB di soli
pesi. **Non stanno in VRAM insieme.**

Se ne occupa **DynamicVRAM**, attivo di default nelle versioni recenti: sposta i
modelli tra VRAM e RAM secondo la pressione di memoria, senza flag. Ogni
generazione paga comunque lo swap.

Se vedi OOM, aggiungi `--novram` o `--reserve-vram 2` al comando in `h3_ui.py`.
Se resta instabile, le alternative sono H100 (80 GB, tutto residente) o una
variante piu' piccola del text encoder.

## LoRA turbo 4-step

`minimax_h3_ref2v_turbo_4step_v0.1` e' inclusa. Se regge la qualita', porta la
generazione da ~50 step a 4 — un ordine di grandezza di risparmio, sia in tempo
che in costo. Vale la pena testarla per prima.

## Costi

L40S = **$0.000542/s** ($1.95/h). Si paga solo il tempo di calcolo.

| Scenario | Modal L40S | Vast.ai 4090 ($0.45/h) |
|---|---|---|
| 4 video occasionali | ~$0.80 | $1.80 (sessione minima) |
| 50 video (sessione piena) | ~$8 | $1.80 |

Pareggio intorno ai **12 video**. Sotto, Modal costa meno perche' Vast.ai si
paga a ore anche quando la GPU e' ferma; sopra, Vast.ai vince nettamente.

$30/mese di crediti gratuiti ≈ 180 video da 300s.

I tempi di generazione qui sono stimati dal baseline 4090 (10s @ 0.4 MPx in
300s). **Vanno misurati.** L40S e 4090 sono entrambe Ada, quindi ci si aspetta
un tempo simile, ma lo swap VRAM sopra descritto puo' peggiorarlo.

## Cold start

Ogni risveglio ricarica ~48 GB da Volume a VRAM: **1-3 minuti di GPU pagata**
prima del primo frame, circa $0.10.

`scaledown_window=10*MINUTES` tiene il container caldo 10 minuti dopo l'ultima
richiesta. Alzarlo riduce i cold start ma fa pagare l'idle — 10 minuti di idle
costano $0.32. In una sessione continuativa il cold start si paga una volta;
nell'uso mobile sporadico quasi sempre.

## Note operative

- **Persistenza**: tre Volume, tutte sopravvivono a stop, redeploy e
  scale-to-zero — `minimax-h3-models` (pesi), `comfy-userdata` (workflow
  salvati), `comfy-output` (video generati, commit ogni 60s).
- **`max_containers=1`**: una sola istanza, per non moltiplicare i cold start
  su 48 GB di pesi. Uso singolo, non concorrente.
- **Dominio custom**: richiede il piano Team ($250/mese). Su Starter resta
  l'URL `.modal.run`, che comunque e' stabile nel tempo.
- **Il gate a token non e' auth forte.** Chi ha l'URL completo entra. Non
  condividerlo.

## Recuperare i video

Due strade:

- **Dalla UI**: click destro sul nodo di output → Save. Funziona anche da
  telefono, immediato.
- **In blocco**, anche giorni dopo:

```bash
modal volume ls comfy-output
modal volume get comfy-output '**/*.mp4' ./out
modal volume rm comfy-output <file>   # libera spazio
```

Storage: 1 TiB/mese gratis, quindi non c'e' fretta di svuotare.

## Comandi utili

```bash
modal app logs minimax-h3-ui        # log live
modal app stop minimax-h3-ui        # ferma tutto subito (le Volume restano)
modal volume ls minimax-h3-models   # contenuto volume pesi
modal app list                      # stato deploy
```

Monitoraggio spesa: dashboard Modal → Usage.

## Da fare

- [ ] Misurare tempo reale di generazione su L40S
- [ ] Verificare qualita' della LoRA turbo 4-step
- [ ] Valutare GUI HTML minimale sopra un endpoint headless
- [ ] Valutare H100 se lo swap VRAM risulta penalizzante
