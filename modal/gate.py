"""Proxy a token davanti a ComfyUI.

Girato da uvicorn dentro il container Modal; non si usa in locale.
Accetta ?k=<TOKEN>, posa un cookie e inoltra tutto a ComfyUI, WebSocket
inclusi (servono per la barra di avanzamento).
"""

import asyncio
import os

import httpx
import websockets
from fastapi import FastAPI, Request, Response, WebSocket
from fastapi.responses import RedirectResponse

TOKEN = os.environ["TOKEN"]
PORT = int(os.environ.get("COMFY_PORT", "8188"))
UPSTREAM = f"http://127.0.0.1:{PORT}"

web = FastAPI()
# base_url su IPv4 esplicito: con "localhost" httpx puo' tentare ::1, dove
# ComfyUI non ascolta, e fallire con "All connection attempts failed".
client = httpx.AsyncClient(base_url=UPSTREAM, timeout=None)

# ComfyUI impiega ~1-2 minuti a partire (CUDA, comfy-kitchen, Manager). Finche'
# non risponde, ogni richiesta attende invece di fallire: altrimenti il browser
# chiede gli asset nei primi secondi e si becca una sfilza di 503.
_ready = asyncio.Event()


async def _wait_upstream():
    while True:
        try:
            await client.get("/", timeout=3)
            _ready.set()
            print(f"gate: ComfyUI pronto su {UPSTREAM}", flush=True)
            return
        except Exception:
            await asyncio.sleep(2)


@web.on_event("startup")
async def _startup():
    asyncio.create_task(_wait_upstream())

HOP = {"content-length", "content-encoding", "transfer-encoding", "connection"}


# Asset statici: il browser li chiede in no-cors (manifest, icone) senza
# mandare i cookie, quindi non possono passare dal gate.
PUBLIC_PREFIXES = ("assets/", "templates/")
PUBLIC_SUFFIXES = (".js", ".css", ".json", ".ico", ".png", ".svg", ".woff", ".woff2", ".ttf")


def is_public(path: str) -> bool:
    return path.startswith(PUBLIC_PREFIXES) or path.endswith(PUBLIC_SUFFIXES)


def allowed(req) -> bool:
    return req.query_params.get("k") == TOKEN or req.cookies.get("ck") == TOKEN


@web.websocket("/ws")
async def ws(sock: WebSocket):
    if not allowed(sock):
        await sock.close(code=1008)
        return

    try:
        await asyncio.wait_for(_ready.wait(), timeout=300)
    except asyncio.TimeoutError:
        await sock.close(code=1011)
        return

    await sock.accept()

    qs = str(sock.url.query)
    try:
        async with websockets.connect(f"ws://127.0.0.1:{PORT}/ws?{qs}") as up:

            async def to_up():
                while True:
                    msg = await sock.receive()
                    if msg["type"] == "websocket.disconnect":
                        return
                    await up.send(msg.get("bytes") or msg.get("text") or b"")

            async def to_client():
                while True:
                    data = await up.recv()
                    if isinstance(data, bytes):
                        await sock.send_bytes(data)
                    else:
                        await sock.send_text(data)

            done, pending = await asyncio.wait(
                [asyncio.create_task(to_up()), asyncio.create_task(to_client())],
                return_when=asyncio.FIRST_COMPLETED,
            )
            for t in pending:
                t.cancel()
    except Exception:
        pass


@web.api_route(
    "/{path:path}",
    methods=["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"],
)
async def proxy(path: str, request: Request):
    if not is_public(path) and not allowed(request):
        return Response("unauthorized", status_code=401)

    if not _ready.is_set():
        try:
            await asyncio.wait_for(_ready.wait(), timeout=300)
        except asyncio.TimeoutError:
            return Response(
                "ComfyUI non e' partito entro 5 minuti. Controlla i log con "
                "'modal app logs minimax-h3-ui'.",
                status_code=503,
            )

    # Primo accesso con ?k=: posa il cookie e togli il token dall'URL.
    if request.query_params.get("k") == TOKEN:
        r = RedirectResponse(f"/{path}", status_code=303)
        r.set_cookie("ck", TOKEN, httponly=True, samesite="lax", max_age=30 * 24 * 3600)
        return r

    # Host/Origin/Referer vengono riscritti sull'upstream: ComfyUI confronta i
    # primi due e rifiuta con 403 se non combaciano. accept-encoding e
    # content-length li lascia gestire a httpx.
    drop = {"host", "origin", "referer", "accept-encoding", "content-length", "connection"}
    headers = {k: v for k, v in request.headers.items() if k.lower() not in drop}
    headers["origin"] = UPSTREAM

    try:
        up = await client.request(
            request.method,
            f"/{path}",
            params=request.query_params,
            content=await request.body(),
            headers=headers,
        )
    except Exception as e:
        return Response(f"proxy error: {type(e).__name__}: {e}", status_code=502)
    return Response(
        up.content,
        status_code=up.status_code,
        headers={k: v for k, v in up.headers.items() if k.lower() not in HOP},
    )
