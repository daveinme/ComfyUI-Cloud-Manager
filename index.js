const { app, BrowserWindow, ipcMain, dialog, shell, Tray, Menu, nativeImage } = require('electron')
const { spawn, execFile } = require('child_process')
const fs   = require('fs')
const path = require('path')
const os   = require('os')

const CONFIG_PATH   = path.join(os.homedir(), '.config', 'comfy-cloud-manager', 'config.json')
const DOWNLOAD_DIR  = path.join(__dirname, 'scripts', 'download')
const SSH_KEY_PATH  = path.join(os.homedir(), '.ssh', 'comfy_manager')

// Script filename → display metadata
const LIBRARY_META = {
  '10Eros_v1-fp8mixed.sh':              { name: '10Eros v1 FP8',              gb: '~65 GB', category: 'video', author: 'LTX Studio',    desc: 'LTX 2.3 checkpoint + Gemma 3 12B encoder + upscaler' },
  '10Eros_v4.sh':                        { name: '10Eros v4 FP8',              gb: '~65 GB', category: 'video', author: 'LTX Studio',    desc: 'LTX 2.3 checkpoint v1.4 + Gemma 3 12B encoder + upscaler' },
  '10Eros_v1.5_bf16.sh':                 { name: '10Eros v1.5 BF16',           gb: '~64 GB', category: 'video', author: 'LTX Studio',    desc: 'LTX 2.3 checkpoint v1.5 BF16 + Gemma 3 12B encoder + upscaler' },
  'Sulphur2-dev-FP8-mixed.sh':          { name: 'Sulphur-2 FP8',              gb: '~43 GB', category: 'video', author: 'LTX Studio',    desc: 'LTX 2.3 Sulphur-2 checkpoint + encoder + VAE' },
  'LTX23-Distilled-1.1.sh':             { name: 'LTX 2.3 Distilled 1.1',      gb: '~55 GB', category: 'video', author: 'LTX Studio',    desc: 'LTX 2.3 22B distilled full pack + IC-LoRA + enhancers' },
  'LTX25-22B-Distilled-INT8.sh':        { name: 'LTX 2.5 Distilled INT8',     gb: '~49 GB', category: 'video', author: 'LTX Studio',    desc: 'LTX 2.5 22B distilled INT8 + Gemma 4 12B INT8 + LoRA 450 + upscaler temporale/spaziale + VAE audio/video' },
  'LTX25-Uncensored-v1.1-FP8.sh':       { name: 'LTX 2.5 Uncensored v1.1 FP8', gb: '~37 GB', category: 'video', author: 'ChrisColeTech', desc: 'LTX 2.5 uncensored v1.1 FP8 scaled (Eros10 + DMD + IC-LoRA + Img2Vid fusi) + Gemma 4 12B uncensored INT8 + VAE audio/video + upscaler' },
  'MiniMax-H3-fl2va-INT8.sh':           { name: 'MiniMax H3 FL2VA INT8',      gb: '~56 GB', category: 'video', author: 'MiniMax',       desc: 'MiniMax H3 fl2va pruned INT8 + Qwen3-VL 32B INT8 + VAE video/audio + Turbo LoRA 8 step' },
  'MiniMax-H3-ref2va-INT8.sh':          { name: 'MiniMax H3 REF2VA INT8',     gb: '~56 GB', category: 'video', author: 'MiniMax',       desc: 'MiniMax H3 ref2va pruned INT8 + Qwen3-VL 32B INT8 + VAE video/audio + Turbo LoRA ref2v 8 step 768p' },
  'MiniMax-H3-ref2va-W6A8.sh':          { name: 'MiniMax H3 REF2VA W6A8',     gb: '~38 GB', category: 'video', author: 'MiniMax',       desc: 'MiniMax H3 ref2va pruned W6A8 + Qwen3-VL 32B NVFP4 AWQ + VAE video/audio + Turbo LoRA ref2v 4 step' },
  'MiniMax-H3-Singularity-ref2va-INT8.sh': { name: 'MiniMax H3 Singularity INT8', gb: '~56 GB', category: 'video', author: 'AIGC-Singularity', desc: 'Fine-tune HDR di MiniMax H3 ref2va pruned v1.3 INT8 + Qwen3-VL 32B INT8 + VAE video/audio + Turbo LoRA ref2v 4 step' },
  'MiniMax-H3-Singularity+10Eros-int8.sh': { name: 'MiniMax H3 Singularity x 10Eros INT8', gb: '~56 GB', category: 'video', author: 'OliviaRossi', desc: 'Merge Singularity x 10Eros-Max PRISM INT8 + Qwen3-VL 32B INT8 + VAE video/audio + Turbo LoRA ref2v 4 step' },
  'Viggle-Remake-x-Singularity10Eros-TEST.sh': { name: 'Viggle Remake x Singularity 10Eros (TEST)', gb: '~80 GB', category: 'video', author: 'Viggle',  desc: 'Esperimento: LoRA Viggle Remake edit/swap sul merge Singularity x 10Eros INT8 + Viggle edit INT8 di riferimento + nodo Remake + workflow A/B ed esempi' },
  'Wan22_Bernini_fp8.sh':               { name: 'Wan 2.2 Bernini FP8',        gb: '~43 GB', category: 'video', author: 'Wan Video',     desc: 'Bernini HIGH+LOW 14B FP8 + UMT5 encoder + Lightning LoRA' },
  'wan2.2_i2v_high_noise_14B_fp8_scaled.sh': { name: 'Wan 2.2 I2V FP8',      gb: '~29 GB', category: 'video', author: 'Wan Video',     desc: 'Wan 2.2 Image-to-Video High+Low noise 14B FP8' },
  'SCAIL-2_fp8.sh':                     { name: 'SCAIL-2 FP8',                gb: '~33 GB', category: 'video', author: 'Zai-org',      desc: 'SCAIL-2 I2V 14B FP8 — animazione personaggi da video guida + DPO/LightX2V LoRA + SAM 3.1 + CLIP Vision' },
  'FireRed-Image-Edit.1.1.sh':          { name: 'FireRed Image Edit 1.1',      gb: '~20 GB', category: 'image', author: 'FireRed',       desc: 'FireRed 1.1 transformer + Qwen 2.5 VL encoder + Lightning LoRA' },
  'Qwen-Image-Edit-Rapid-AIO-V23.sh':   { name: 'Qwen Image Edit AIO v23',    gb: '~35 GB', category: 'image', author: 'Qwen / Alibaba', desc: 'Qwen-Image-Edit-Rapid AIO NSFW v23 + encoder + VAE' },
  'Qwen-Image-2.1-INT8.sh':             { name: 'Qwen Image 2.1 INT8',         gb: '~18 GB', category: 'image', author: 'Qwen / Alibaba', desc: 'Qwen Image 2.1 diffusion INT8 convrot + Qwen3-VL 8B INT8 encoder + VAE + Turbo LoRA (8 step, cfg 1)' },
  'Qwen21-RealVisXL5.sh':               { name: 'Qwen 2.1 + RealVisXL 5 (misbuilt)', gb: '~25 GB', category: 'image', author: 'Comfy-Org / SG161222', desc: 'Qwen Image 2.1 INT8 + RealVisXL V5.0 fp16, controllo file tronchi, aggiorna ComfyUI all\'ultima versione' },
  'Z-Image-Turbo-FP8.sh':              { name: 'Z-Image Turbo FP8',           gb: '~20 GB', category: 'image', author: 'Z-Image',       desc: 'Z-Image Turbo diffusion BF16 + Qwen 3.4B FP8 encoder' },
  'LoRA-MiniMax-H3-ref2v-Turbo-4step.sh': { name: 'MiniMax H3 Turbo 4 step',  gb: '~2 GB',  category: 'lora',  author: 'lightx2v',      desc: 'LoRA Turbo ref2v 4 step v0.1 (ComfyUI bf16) — per MiniMax H3 ref2va e Singularity' },
}

let win, tray, logWin
let watchProc  = null
let gpuProc    = null
let deployProc = null

// --- Finestra principale ---

function createWindow() {
  win = new BrowserWindow({
    width: 1100,
    height: 720,
    minWidth: 820,
    minHeight: 560,
    title: 'ComfyUI Cloud Manager',
    icon: path.join(__dirname, 'assets', 'icon.png'),
    webPreferences: {
      nodeIntegration: false,
      contextIsolation: true,
      preload: path.join(__dirname, 'preload.js')
    }
  })
  win.loadFile('index.html')
  win.setMenuBarVisibility(false)
}

// --- System tray ---

function createTray() {
  const icon = nativeImage.createEmpty()
  tray = new Tray(icon)
  tray.setToolTip('ComfyUI Cloud Manager')
  updateTrayMenu()
}

function updateTrayMenu(watchActive = false, newFiles = 0) {
  const label = watchActive
    ? `Watch active${newFiles > 0 ? ` — ${newFiles} new files` : ''}`
    : 'Watch not active'
  const menu = Menu.buildFromTemplate([
    { label: 'ComfyUI Cloud Manager', enabled: false },
    { type: 'separator' },
    { label, enabled: false },
    { type: 'separator' },
    { label: 'Show window', click: () => { win.show(); win.focus() } },
    { label: 'Quit', click: () => app.quit() }
  ])
  tray.setContextMenu(menu)
}

// --- Config ---

function loadConfig() {
  try { return JSON.parse(fs.readFileSync(CONFIG_PATH, 'utf8')) }
  catch { return { conn: null, civitaiToken: '', hfToken: '', localOutputPaths: defaultOutputPaths() } }
}

function defaultOutputPaths() {
  const home = os.homedir()
  // Try localized desktop names common on Linux (Italian, Spanish, French, German)
  const candidates = ['Desktop', 'Scrivania', 'Escritorio', 'Bureau', 'Schreibtisch']
  let desktop = path.join(home, 'Desktop')
  for (const name of candidates) {
    const p = path.join(home, name)
    if (fs.existsSync(p)) { desktop = p; break }
  }
  return [{ label: 'Desktop', path: desktop }]
}

function saveConfig(config) {
  fs.mkdirSync(path.dirname(CONFIG_PATH), { recursive: true })
  fs.writeFileSync(CONFIG_PATH, JSON.stringify(config, null, 2), { mode: 0o600 })
}

// --- SSH helpers ---

function sshArgs(conn) {
  return [
    '-p', conn.port,
    '-i', conn.sshKey,
    '-o', 'StrictHostKeyChecking=no',
    '-o', 'ConnectTimeout=15',
    '-o', 'BatchMode=yes',
    '-o', 'LogLevel=ERROR'
  ]
}

function outputPath(conn) {
  // Se l'utente ha personalizzato il percorso, usalo
  if (conn.outputPath) return conn.outputPath
  return conn.provider === 'runpod'
    ? '/workspace/runpod-slim/ComfyUI/output'
    : '/workspace/ComfyUI/output'
}

function modelsBase(conn) {
  if (conn.modelsPath) return conn.modelsPath
  return conn.provider === 'runpod'
    ? '/workspace/runpod-slim/ComfyUI/models'
    : '/workspace/ComfyUI/models'
}

// Log lines to suppress (provider system messages)
const LOG_SUPPRESS = [
  /Welcome to vast\.ai/,
  /If authentication fails, try again/,
  /Have fun!/,
  /AI agents.*READ.*AGENTS\.md/i,
  /vast-capabilities/,
  /vast-agents-guide/,
  /^\s*$/,
]

function filterLogLine(line) {
  return LOG_SUPPRESS.some(re => re.test(line))
}

function cleanOutput(raw) {
  return raw
    .split('\n')
    .filter(line => !filterLogLine(line))
    .join('\n')
    // Evita blocchi di righe vuote consecutive
    .replace(/\n{3,}/g, '\n\n')
}

// Regex che individua righe di progresso wget/curl (sovrascrivibili con \r)
const PROGRESS_RE = /(\d+)%|\d+[KMG].*--:--|^\s*\d+\s+\d+[KMG]/

// Streamma stdout/stderr di un processo sul canale IPC indicato.
// Invia { text, replace: bool } — replace=true quando è una riga progress in-place.
function streamProc(event, args, channel, procRef) {
  return new Promise((resolve) => {
    const proc = spawn(args[0], args.slice(1))
    if (procRef) procRef.current = proc

    let lineBuffer = ''

    const sendChunk = (raw) => {
      // Splitto su \r e \n per gestire progress bar in-place
      const parts = raw.split(/(\r|\n)/)
      for (const part of parts) {
        if (part === '\n') {
          const cleaned = cleanOutput(lineBuffer)
          if (cleaned.trim()) {
            event.sender.send(channel, { text: cleaned + '\n', replace: false })
            sendToLogWin(channel, cleaned + '\n')
          }
          lineBuffer = ''
        } else if (part === '\r') {
          // Carriage return = sovrascrittura riga (progress bar wget/curl)
          if (lineBuffer.trim()) {
            const cleaned = lineBuffer.replace(/\x1b\[[0-9;]*m/g, '') // strip ANSI
            event.sender.send(channel, { text: cleaned, replace: true })
            sendToLogWin(channel, cleaned + '\n')
          }
          lineBuffer = ''
        } else {
          lineBuffer += part
        }
      }
    }

    proc.stdout.on('data', d => sendChunk(d.toString()))
    proc.stderr.on('data', d => sendChunk(d.toString()))
    proc.on('close', code => {
      if (lineBuffer.trim()) {
        event.sender.send(channel, { text: lineBuffer + '\n', replace: false })
      }
      const msg = `\n[exit: ${code}]\n`
      event.sender.send(channel, { text: msg, replace: false })
      sendToLogWin(channel, msg)
      if (procRef) procRef.current = null
      resolve(code)
    })
    proc.on('error', err => {
      const msg = `\n[error: ${err.message}]\n`
      event.sender.send(channel, { text: msg, replace: false })
      sendToLogWin(channel, msg)
      if (procRef) procRef.current = null
      resolve(-1)
    })
  })
}

// --- IPC handlers ---

ipcMain.handle('load-config', () => loadConfig())

ipcMain.handle('save-config', (_, config) => {
  saveConfig(config)
  return true
})

// Generate dedicated SSH key for the app
ipcMain.handle('generate-ssh-key', async () => {
  if (fs.existsSync(SSH_KEY_PATH)) {
    const pub = fs.readFileSync(SSH_KEY_PATH + '.pub', 'utf8').trim()
    return { existed: true, pubKey: pub, keyPath: SSH_KEY_PATH }
  }
  return new Promise((resolve) => {
    const proc = spawn('ssh-keygen', [
      '-t', 'ed25519',
      '-f', SSH_KEY_PATH,
      '-N', '',
      '-C', 'comfy-cloud-manager'
    ])
    proc.on('close', (code) => {
      if (code !== 0) { resolve({ error: 'ssh-keygen failed' }); return }
      const pub = fs.readFileSync(SSH_KEY_PATH + '.pub', 'utf8').trim()
      resolve({ existed: false, pubKey: pub, keyPath: SSH_KEY_PATH })
    })
    proc.on('error', () => resolve({ error: 'ssh-keygen not found' }))
  })
})

// File picker for alternate SSH key
ipcMain.handle('pick-ssh-key', async () => {
  const result = await dialog.showOpenDialog(win, {
    title: 'Select SSH private key',
    defaultPath: path.join(os.homedir(), '.ssh'),
    properties: ['openFile']
  })
  return result.canceled ? null : result.filePaths[0]
})

// Scans ~/.ssh/ for private key files — no hard-coded preference
ipcMain.handle('scan-ssh-keys', () => {
  const sshDir = path.join(os.homedir(), '.ssh')
  const found = []
  const skip = new Set(['.pub', 'known_hosts', 'known_hosts.old', 'authorized_keys', 'config'])

  try {
    const all = fs.readdirSync(sshDir)
    for (const f of all) {
      if (f.endsWith('.pub') || skip.has(f)) continue
      const p = path.join(sshDir, f)
      try {
        const stat = fs.statSync(p)
        if (!stat.isFile()) continue
        const head = fs.readFileSync(p, { encoding: 'utf8', flag: 'r' }).slice(0, 80)
        if (head.includes('PRIVATE KEY') || head.includes('BEGIN OPENSSH')) {
          found.push({ name: f, path: p })
        }
      } catch {}
    }
  } catch {}

  return found
})

// File picker for local folder
ipcMain.handle('pick-folder', async () => {
  const result = await dialog.showOpenDialog(win, {
    title: 'Select destination folder',
    properties: ['openDirectory', 'createDirectory']
  })
  return result.canceled ? null : result.filePaths[0]
})

// Folder picker shown right after a successful connection: where the session outputs go
ipcMain.handle('pick-output-dest', async (_, lastPath) => {
  const result = await dialog.showOpenDialog(win, {
    title: 'Where should the ComfyUI outputs of this session be saved?',
    buttonLabel: 'Save outputs here',
    defaultPath: lastPath && fs.existsSync(lastPath) ? lastPath : os.homedir(),
    properties: ['openDirectory', 'createDirectory']
  })
  return result.canceled ? null : result.filePaths[0]
})

// File picker for custom script
ipcMain.handle('pick-script', async () => {
  const result = await dialog.showOpenDialog(win, {
    title: 'Select .sh script',
    defaultPath: DOWNLOAD_DIR,
    filters: [{ name: 'Shell Script', extensions: ['sh'] }]
  })
  return result.canceled ? null : result.filePaths[0]
})

// Libreria script dalla cartella download
ipcMain.handle('get-library', () => {
  try {
    const files = fs.readdirSync(DOWNLOAD_DIR).filter(f => f.endsWith('.sh'))
    return files.map(f => ({
      file: f,
      path: path.join(DOWNLOAD_DIR, f),
      ...(LIBRARY_META[f] || { name: f.replace('.sh', ''), gb: '', category: 'other', desc: '' })
    }))
  } catch { return [] }
})

// Aggiunge uno script custom alla libreria (copia in scripts/download/)
ipcMain.handle('add-to-library', async () => {
  const result = await dialog.showOpenDialog(win, {
    title: 'Add script to library',
    filters: [{ name: 'Shell Script', extensions: ['sh'] }],
    properties: ['openFile']
  })
  if (result.canceled || !result.filePaths.length) return null
  const src  = result.filePaths[0]
  const name = path.basename(src)
  const dest = path.join(DOWNLOAD_DIR, name)
  if (fs.existsSync(dest)) return { error: `"${name}" already exists in the library.` }
  fs.copyFileSync(src, dest)
  return { file: name, path: dest, name: name.replace('.sh', ''), gb: '', category: 'other', desc: '' }
})

// Test connessione
ipcMain.handle('test-connection', async (event, conn) => {
  const remoteCmd = [
    "echo '=== CONNESSIONE OK ===' && uname -a",
    "echo ''",
    "nvidia-smi --query-gpu=name,memory.total --format=csv,noheader 2>/dev/null",
    "echo ''",
    "df -h /workspace 2>/dev/null || df -h /",
    "echo ''",
    "echo '=== SPEED TEST ==='",
    "echo 'Downloading 100MB test file...'",
    "curl -o /dev/null -s -w 'Download: %{speed_download} bytes/s\\n' https://speed.hetzner.de/100MB.bin | " +
      "awk -F': ' '{bps=$2; sub(/ bytes\\/s/,\"\",bps); mbps=bps*8/1000000; printf \"Download: %.2f Mbps (%.2f MB/s)\\n\", mbps, bps/1000000}'"
  ].join(' && ')
  const args = ['ssh', ...sshArgs(conn), `root@${conn.host}`, remoteCmd]
  return streamProc(event, args, 'log')
})

// Deploy script (da libreria o custom) con progresso migliorato
ipcMain.handle('deploy-script', async (event, { conn, scriptPath, hfToken, civitaiToken }) => {
  const remote = '/tmp/' + path.basename(scriptPath)
  const key = conn.sshKey
  const token = hfToken || ''
  const cToken = civitaiToken || ''

  event.sender.send('log', { text: `\n📤 Uploading ${path.basename(scriptPath)}...\n`, replace: false })
  const scpArgs = [
    'scp', '-P', conn.port, '-i', key,
    '-o', 'StrictHostKeyChecking=no',
    scriptPath, `root@${conn.host}:${remote}`
  ]
  const scpRef = { current: null }
  deployProc = scpRef
  const scpCode = await streamProc(event, scpArgs, 'log', scpRef)
  if (scpCode !== 0) return scpCode

  event.sender.send('log', { text: `\n🚀 Running ${path.basename(scriptPath)}...\n`, replace: false })

  const envExport = (token ? `export HF_TOKEN="${token}" && ` : '') +
    (cToken ? `export CIVITAI_TOKEN="${cToken}" && ` : '')
  const runArgs = ['ssh', '-t', ...sshArgs(conn), `root@${conn.host}`,
    `chmod +x ${remote} && ${envExport}script -q -c "${remote}" /dev/null 2>&1 || bash ${remote} 2>&1`
  ]
  const runRef = { current: null }
  deployProc = runRef
  const code = await streamProc(event, runArgs, 'log', runRef)
  deployProc = null
  return code
})

ipcMain.handle('stop-script', () => {
  if (deployProc?.current) {
    deployProc.current.kill('SIGTERM')
    deployProc = null
    return true
  }
  return false
})

// Normalizza URL Civitai: civitai.com → civitai.red (stesso CDN, autenticazione più stabile)
function normalizeCivitaiUrl(url) {
  return url.replace(/^(https?:\/\/)civitai\.com(\/)/i, '$1civitai.red$2')
}

// Download da Civitai direttamente sul server con progresso
ipcMain.handle('download-civitai', async (event, { conn, url, folder, filename, token }) => {
  const dest = `${modelsBase(conn)}/${folder}`
  const resolvedUrl = normalizeCivitaiUrl(url)
  // Usa script per simulare TTY e vedere la barra di progresso
  const remoteCmd =
    `mkdir -p ${dest} && ` +
    `script -q -c 'curl -L --progress-bar -H "Authorization: Bearer ${token}" -H "User-Agent: Mozilla/5.0" -o "${dest}/${filename}.safetensors" "${resolvedUrl}"' /dev/null`
  return streamProc(event, ['ssh', '-t', ...sshArgs(conn), `root@${conn.host}`, remoteCmd], 'log')
})

// Risolve un input HuggingFace in { url, filename }.
// Accetta:
//   - URL completo:      https://huggingface.co/<repo>/resolve/main/<file>  (anche /blob/)
//   - Forma abbreviata:  <owner>/<repo>/<percorso/file.safetensors>
function resolveHfUrl(input) {
  const raw = input.trim()

  if (/^https?:\/\//i.test(raw)) {
    const url = raw.replace(/\/blob\//, '/resolve/')
    const filename = decodeURIComponent(url.split('?')[0].split('/').pop() || '')
    return { url, filename }
  }

  const parts = raw.replace(/^\/+/, '').split('/')
  if (parts.length < 3) return null
  const [owner, repo, ...rest] = parts
  const filePath = rest.join('/')
  return {
    url: `https://huggingface.co/${owner}/${repo}/resolve/main/${filePath}?download=true`,
    filename: decodeURIComponent(rest[rest.length - 1])
  }
}

// Download da HuggingFace direttamente sul server con progresso
ipcMain.handle('download-hf', async (event, { conn, url, folder, filename, token }) => {
  const resolved = resolveHfUrl(url)
  if (!resolved) {
    if (!win.isDestroyed()) {
      win.webContents.send('log', { text: '\u274c Invalid HuggingFace URL or repo path\n', replace: false })
    }
    return 1
  }

  const dest = `${modelsBase(conn)}/${folder}`
  const name = (filename && filename.trim()) || resolved.filename
  if (!name) {
    if (!win.isDestroyed()) {
      win.webContents.send('log', { text: '\u274c Cannot determine file name \u2014 specify it manually\n', replace: false })
    }
    return 1
  }

  const authHeader = token ? `-H "Authorization: Bearer ${token}" ` : ''
  const authAria   = token ? `--header="Authorization: Bearer ${token}" ` : ''

  // aria2c: download multi-connessione con resume. Fallback su curl se assente.
  const remoteCmd =
    `mkdir -p ${dest} && ` +
    `if command -v aria2c >/dev/null 2>&1; then ` +
      `aria2c -c -x 16 -s 16 -k 1M --file-allocation=none ` +
      `--console-log-level=warn --summary-interval=5 ` +
      `${authAria}-d "${dest}" -o "${name}" "${resolved.url}"; ` +
    `else ` +
      `script -q -c 'curl -L --progress-bar ${authHeader}-o "${dest}/${name}" "${resolved.url}"' /dev/null; ` +
    `fi`

  return streamProc(event, ['ssh', '-t', ...sshArgs(conn), `root@${conn.host}`, remoteCmd], 'log')
})

// Fetch output one-shot
ipcMain.handle('fetch-output', async (event, { conn, localPath }) => {
  fs.mkdirSync(localPath, { recursive: true })
  const before = countFiles(localPath)
  const args = [
    'rsync', '-av', '--append-verify',
    '-e', `ssh -p ${conn.port} -i ${conn.sshKey} -o StrictHostKeyChecking=no -o ConnectTimeout=15`,
    `root@${conn.host}:${outputPath(conn)}/`,
    localPath + '/'
  ]
  const code = await streamProc(event, args, 'log')
  const downloaded = countFiles(localPath) - before
  if (downloaded > 0 && !win.isDestroyed()) {
    new (require('electron').Notification)({
      title: 'ComfyUI Cloud Manager',
      body: `${downloaded} file(s) downloaded to ${localPath}`
    }).show()
  }
  return code
})

// Apri ComfyUI nel browser
ipcMain.handle('open-in-browser', (_, conn) => {
  let url
  if (conn.provider === 'runpod') {
    // Estrae pod-id dall'host (es: xxxxx-8188.proxy.runpod.net o host diretto)
    const hostClean = conn.host.replace(/^https?:\/\//, '')
    if (hostClean.includes('.proxy.runpod.net')) {
      url = `https://${hostClean}`
    } else {
      // host diretto RunPod → costruiamo l'URL proxy se abbiamo il pod id
      // altrimenti apriamo su porta 8188 diretta
      url = `http://${conn.host}:8188`
    }
  } else if (conn.provider === 'vast') {
    // Vast usa port forwarding SSH, ComfyUI è su localhost
    url = `http://localhost:8188`
  } else {
    url = `http://${conn.host}:8188`
  }
  shell.openExternal(url)
  return url
})

// Watch output continuo (background)
ipcMain.handle('watch-start', (event, { conn, localPath, intervalSec = 15 }) => {
  if (watchProc) clearInterval(watchProc)

  fs.mkdirSync(localPath, { recursive: true })

  const sshE = `ssh -p ${conn.port} -i ${conn.sshKey} -o StrictHostKeyChecking=no -o ConnectTimeout=10 ` +
    `-o BatchMode=yes -o ServerAliveInterval=10 -o ServerAliveCountMax=3`
  let totalNew = 0
  let running  = false
  let failures = 0

  const send = (msg) => {
    if (!win.isDestroyed()) win.webContents.send('watch', { text: msg, replace: false })
    sendToLogWin('watch', msg)
  }

  const tick = () => {
    // Un trasferimento lungo non deve sovrapporsi al giro successivo
    if (running) return
    running = true
    let transferred = ''
    const proc = spawn('rsync', [
      '-a', '--partial', '--append-verify', '--out-format=%n',
      '-e', sshE,
      `root@${conn.host}:${outputPath(conn)}/`,
      localPath + '/'
    ])
    proc.stdout.on('data', d => { transferred += d.toString() })
    proc.on('error', err => {
      running = false
      send(`[${timestamp()}] ⚠ rsync error: ${err.message}\n`)
    })
    proc.on('close', (code) => {
      running = false
      if (code !== 0) {
        // Host irraggiungibile o connessione caduta: i file parziali restano e riprendono al giro dopo
        failures++
        send(`[${timestamp()}] ⚠ host unreachable (rsync exit ${code}) — retrying${failures > 1 ? ` (${failures} failures in a row)` : ''}\n`)
        if (failures === 3 && !win.isDestroyed()) {
          new (require('electron').Notification)({
            title: 'ComfyUI Cloud Manager',
            body: 'Remote host unreachable — watch keeps retrying'
          }).show()
        }
        return
      }
      if (failures > 0) send(`[${timestamp()}] ✅ host reachable again\n`)
      failures = 0
      const nuovi = transferred.split('\n').filter(l => l && !l.endsWith('/')).length
      if (nuovi > 0) {
        totalNew += nuovi
        const msg = `[${timestamp()}] ${nuovi} file(s) downloaded (total: ${totalNew})\n`
        if (!win.isDestroyed()) {
          win.webContents.send('watch', { text: msg, replace: false })
          new (require('electron').Notification)({
            title: 'ComfyUI Cloud Manager',
            body: `${nuovi} new file(s) downloaded`
          }).show()
        }
        sendToLogWin('watch', msg)
        updateTrayMenu(true, totalNew)
      } else {
        const msg = `[${timestamp()}] no new files\n`
        if (!win.isDestroyed()) win.webContents.send('watch', { text: msg, replace: false })
        sendToLogWin('watch', msg)
      }
    })
  }

  tick()
  watchProc = setInterval(tick, intervalSec * 1000)
  updateTrayMenu(true, 0)
  return true
})

ipcMain.handle('watch-stop', () => {
  if (watchProc) { clearInterval(watchProc); watchProc = null }
  updateTrayMenu(false)
  return true
})

// GPU Monitor
ipcMain.handle('gpu-start', (event, conn) => {
  if (gpuProc) gpuProc.kill()

  const cmd = `while true; do nvidia-smi --query-gpu=name,temperature.gpu,memory.used,memory.total,utilization.gpu --format=csv,noheader,nounits 2>/dev/null || echo 'nvidia-smi not available'; sleep 5; done`
  gpuProc = spawn('ssh', [...sshArgs(conn), `root@${conn.host}`, cmd])
  gpuProc.stdout.on('data', d => {
    if (!win.isDestroyed()) win.webContents.send('gpu', d.toString())
    sendToLogWin('gpu', d.toString())
  })
  gpuProc.on('close', () => { gpuProc = null })
  return true
})

ipcMain.handle('gpu-stop', () => {
  if (gpuProc) { gpuProc.kill(); gpuProc = null }
  return true
})

// --- Custom Nodes ---

function customNodesPath(conn) {
  if (conn.provider === 'runpod')
    return '/workspace/runpod-slim/ComfyUI/custom_nodes'
  return '/workspace/ComfyUI/custom_nodes'
}

// git clone di un nodo pubblico (o privato con token GH)
ipcMain.handle('node-clone', async (event, { conn, repoUrl, ghToken }) => {
  let url = repoUrl.trim()
  if (ghToken && url.startsWith('https://github.com/')) {
    url = url.replace('https://github.com/', `https://${ghToken}@github.com/`)
  }
  const nodesDir = customNodesPath(conn)
  const nodeName = path.basename(url.replace(/\.git$/, ''))
  const remoteCmd =
    `mkdir -p ${nodesDir} && ` +
    `if [ -d "${nodesDir}/${nodeName}" ]; then ` +
    `  echo "⏭ already present: ${nodeName}"; ` +
    `else ` +
    `  git clone --depth 1 "${url}" "${nodesDir}/${nodeName}" && ` +
    `  echo "✅ cloned: ${nodeName}" && ` +
    `  if [ -f "${nodesDir}/${nodeName}/requirements.txt" ]; then ` +
    `    pip install -q -r "${nodesDir}/${nodeName}/requirements.txt" && echo "✅ dependencies installed"; ` +
    `  fi; ` +
    `fi`
  return streamProc(event, ['ssh', '-t', ...sshArgs(conn), `root@${conn.host}`, remoteCmd], 'log')
})

// git pull su un nodo già installato
ipcMain.handle('node-pull', async (event, { conn, nodeName }) => {
  const nodeDir = `${customNodesPath(conn)}/${nodeName}`
  const remoteCmd =
    `if [ -d "${nodeDir}/.git" ]; then ` +
    `  git -C "${nodeDir}" pull && echo "✅ updated: ${nodeName}"; ` +
    `else ` +
    `  echo "❌ not a git repo: ${nodeName}"; ` +
    `fi`
  return streamProc(event, ['ssh', '-t', ...sshArgs(conn), `root@${conn.host}`, remoteCmd], 'log')
})

// Upload locale: rsync di una cartella escludendo __pycache__ e .pyc,
// poi pip install se requirements.txt è presente
ipcMain.handle('node-upload', async (event, { conn, localPath }) => {
  const nodeName = path.basename(localPath)
  const nodesDir = customNodesPath(conn)
  const dest = `${nodesDir}/${nodeName}`

  event.sender.send('log', { text: `\n📤 Uploading ${nodeName}...\n`, replace: false })

  const rsyncArgs = [
    'rsync', '-av', '--delete',
    '--exclude=__pycache__',
    '--exclude=*.pyc',
    '--exclude=*.pyo',
    '--exclude=.git',
    '-e', `ssh -p ${conn.port} -i ${conn.sshKey} -o StrictHostKeyChecking=no -o ConnectTimeout=15`,
    localPath + '/',
    `root@${conn.host}:${dest}/`
  ]
  const rsyncCode = await streamProc(event, rsyncArgs, 'log')
  if (rsyncCode !== 0) return rsyncCode

  // pip install se requirements.txt esiste nella cartella locale
  const reqFile = path.join(localPath, 'requirements.txt')
  if (fs.existsSync(reqFile)) {
    event.sender.send('log', { text: `\n📦 Installing dependencies...\n`, replace: false })
    const pipCmd = `pip install -q -r "${dest}/requirements.txt" && echo "✅ dependencies installed"`
    return streamProc(event, ['ssh', '-t', ...sshArgs(conn), `root@${conn.host}`, pipCmd], 'log')
  }

  event.sender.send('log', { text: `\n✅ ${nodeName} uploaded.\n`, replace: false })
  return rsyncCode
})

// File picker per selezionare una cartella nodo locale
ipcMain.handle('pick-node-folder', async () => {
  const result = await dialog.showOpenDialog(win, {
    title: 'Select custom node folder',
    defaultPath: path.join(os.homedir(), 'ComfyUI', 'custom_nodes'),
    properties: ['openDirectory']
  })
  return result.canceled ? null : result.filePaths[0]
})

// --- Utility ---

function countFiles(dir) {
  try {
    return fs.readdirSync(dir).filter(f => {
      try { return fs.statSync(path.join(dir, f)).isFile() } catch { return false }
    }).length
  } catch { return 0 }
}

function timestamp() {
  return new Date().toLocaleTimeString('it-IT', { hour: '2-digit', minute: '2-digit', second: '2-digit' })
}

// --- Update checker ---

const GITHUB_REPO = 'daveinme/ComfyUI-Cloud-Manager'
const CURRENT_VERSION = require('./package.json').version

async function checkForUpdates() {
  try {
    const https = require('https')
    const data = await new Promise((resolve, reject) => {
      const req = https.get(
        `https://api.github.com/repos/${GITHUB_REPO}/releases/latest`,
        { headers: { 'User-Agent': 'comfy-cloud-manager' } },
        (res) => {
          let body = ''
          res.on('data', d => body += d)
          res.on('end', () => { try { resolve(JSON.parse(body)) } catch { reject() } })
        }
      )
      req.on('error', reject)
      req.setTimeout(8000, () => req.destroy())
    })

    const latest = (data.tag_name || '').replace(/^v/, '')
    if (!latest || latest === CURRENT_VERSION) return

    const [majL, minL, patL] = latest.split('.').map(Number)
    const [majC, minC, patC] = CURRENT_VERSION.split('.').map(Number)
    const isNewer = majL > majC || (majL === majC && minL > minC) || (majL === majC && minL === minC && patL > patC)
    if (!isNewer) return

    if (!win.isDestroyed()) {
      win.webContents.send('update-available', { current: CURRENT_VERSION, latest, url: data.html_url })
      new Notification({
        title: 'ComfyUI Cloud Manager — Update available',
        body: `Version ${latest} is available. Click to open the release page.`
      }).show()
    }
  } catch {}
}

// --- App lifecycle ---

app.whenReady().then(() => {
  createWindow()
  createTray()
  setTimeout(checkForUpdates, 5000)
})

app.on('window-all-closed', () => {
  // Su macOS l'app rimane attiva nel tray; altrove esci
  if (process.platform !== 'darwin') app.quit()
})

// Detachable log window
ipcMain.handle('open-log-window', () => {
  if (logWin && !logWin.isDestroyed()) { logWin.focus(); return }
  logWin = new BrowserWindow({
    width: 700,
    height: 480,
    minWidth: 400,
    minHeight: 200,
    title: 'ComfyUI Cloud Manager — Log',
    webPreferences: {
      nodeIntegration: false,
      contextIsolation: true,
      preload: path.join(__dirname, 'preload.js')
    }
  })
  logWin.loadFile('log_window.html')
  logWin.setMenuBarVisibility(false)
  logWin.on('closed', () => { logWin = null })
})

// Relay log events to the detached log window
function sendToLogWin(channel, data) {
  if (logWin && !logWin.isDestroyed()) {
    logWin.webContents.send(channel, data)
  }
}

app.on('before-quit', () => {
  if (watchProc) clearInterval(watchProc)
  if (gpuProc)   gpuProc.kill()
})
