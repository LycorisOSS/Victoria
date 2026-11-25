#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Unified Material Design 3 phone setup portal hosted on LAN."""

import html
import json
import logging
import socket
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable, Dict, Optional, Tuple

logger = logging.getLogger(__name__)


def get_lan_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("8.8.8.8", 80))
            ip = sock.getsockname()[0]
            if ip and not ip.startswith("127."):
                return ip
    except OSError:
        pass
    return ""


def render_portal_html(snapshot: Dict[str, Any]) -> str:
    """Render the Material Design 3 dark mobile setup portal."""
    user_name = html.escape(str(snapshot.get("user_name", "")), quote=True)
    wake_phrase = html.escape(
        str(snapshot.get("wake_phrase", "hey daqiao")), quote=True
    )
    language = str(snapshot.get("language", "vi-VN"))
    llm_provider = str(snapshot.get("llm_provider", "gemini"))
    ollama_endpoint = html.escape(
        str(snapshot.get("ollama_endpoint", "http://localhost:11434/v1")), quote=True
    )
    ollama_model = html.escape(
        str(snapshot.get("ollama_model", "qwen2.5:1.5b")), quote=True
    )
    openai_model = html.escape(
        str(snapshot.get("openai_model", "gpt-4o-mini")), quote=True
    )
    groq_model = html.escape(
        str(snapshot.get("groq_model", "llama-3.3-70b-versatile")), quote=True
    )
    ha_url = html.escape(
        str(snapshot.get("ha_url", "http://localhost:8123")), quote=True
    )
    spotify_client_id = html.escape(
        str(snapshot.get("spotify_client_id", "")), quote=True
    )
    has_gemini = bool(snapshot.get("has_gemini_api_key"))
    has_openai = bool(snapshot.get("has_openai_api_key"))
    has_groq = bool(snapshot.get("has_groq_api_key"))
    has_ha_token = bool(snapshot.get("has_ha_token"))
    has_spotify_secret = bool(snapshot.get("has_spotify_client_secret"))
    has_spotify_refresh = bool(snapshot.get("has_spotify_refresh_token"))

    def badge(ok: bool) -> str:
        if ok:
            return "<span class='badge ok'>[Configured]</span>"
        return "<span class='badge'>Not set</span>"

    def chip(group: str, val: str, label: str, current: str) -> str:
        active = " active" if current == val else ""
        return (
            f"<button type='button' class='chip{active}' "
            f"data-group='{group}' data-val='{val}' "
            f"onclick=\"selectChip('{group}','{val}')\">{label}</button>"
        )

    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Daqiao Setup</title>
<style>
  :root {{
    --bg: #141218;
    --surface: #1D1B20;
    --surface-container: #211F26;
    --surface-high: #2B2930;
    --primary: #A8C7FA;
    --on-primary: #062E6F;
    --primary-container: #0842A0;
    --on-primary-container: #D3E3FD;
    --secondary-container: #334457;
    --on-secondary-container: #D3E3FD;
    --on-surface: #E6E0E9;
    --on-surface-variant: #CAC4D0;
    --outline: #938F99;
    --outline-variant: #49454F;
    --green: #81C995;
    --spotify: #1DB954;
  }}
  * {{ box-sizing: border-box; }}
  body {{
    margin: 0;
    background: var(--bg);
    color: var(--on-surface);
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    line-height: 1.45;
    padding: 16px 14px 48px;
  }}
  .wrap {{ max-width: 520px; margin: 0 auto; }}
  .hero {{
    display: flex; align-items: center; gap: 14px;
    padding: 8px 4px 18px;
  }}
  .avatar {{
    width: 48px; height: 48px; border-radius: 16px;
    background: var(--primary-container);
    color: var(--on-primary-container);
    display: grid; place-items: center;
    font-weight: 700; font-size: 20px;
  }}
  .hero h1 {{ margin: 0; font-size: 22px; font-weight: 600; }}
  .hero p {{ margin: 2px 0 0; font-size: 13px; color: var(--on-surface-variant); }}
  .card {{
    background: var(--surface-container);
    border: 1px solid var(--outline-variant);
    border-radius: 24px;
    padding: 18px;
    margin-bottom: 14px;
  }}
  .card-head {{
    display: flex; align-items: center; justify-content: space-between;
    margin-bottom: 12px;
  }}
  .card-title {{ font-size: 16px; font-weight: 600; margin: 0; }}
  .badge {{
    font-size: 11px; padding: 3px 9px; border-radius: 999px;
    background: var(--surface-high); color: var(--on-surface-variant);
  }}
  .badge.ok {{ background: rgba(129,201,149,0.16); color: var(--green); }}
  .chips {{ display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 12px; }}
  .chip {{
    border: 1px solid var(--outline-variant);
    background: var(--surface);
    color: var(--on-surface-variant);
    border-radius: 999px;
    padding: 8px 14px;
    font-size: 13px;
    font-weight: 500;
    cursor: pointer;
  }}
  .chip.active {{
    background: var(--secondary-container);
    color: var(--on-secondary-container);
    border-color: var(--primary);
  }}
  .field {{ margin-bottom: 12px; }}
  .field:last-child {{ margin-bottom: 0; }}
  label {{
    display: flex; justify-content: space-between; align-items: center;
    font-size: 12px; color: var(--on-surface-variant); margin-bottom: 6px;
  }}
  input {{
    width: 100%;
    padding: 12px 14px;
    border-radius: 14px;
    border: 1px solid var(--outline-variant);
    background: var(--surface);
    color: var(--on-surface);
    font-size: 14px;
    outline: none;
  }}
  input:focus {{ border-color: var(--primary); }}
  .btn {{
    width: 100%;
    border: 0;
    border-radius: 999px;
    padding: 14px 18px;
    font-size: 15px;
    font-weight: 600;
    cursor: pointer;
    display: inline-flex; justify-content: center; align-items: center; gap: 8px;
    text-decoration: none;
  }}
  .btn-primary {{ background: var(--primary); color: var(--on-primary); }}
  .btn-tonal {{ background: var(--surface-high); color: var(--on-surface); }}
  .btn-spotify {{ background: var(--spotify); color: #000; }}
  .hidden {{ display: none; }}
  .hint {{ font-size: 12px; color: var(--on-surface-variant); margin: 6px 0 10px; }}
  .toast {{
    position: fixed; left: 50%; bottom: 16px; transform: translateX(-50%);
    background: var(--surface-high); color: var(--on-surface);
    border: 1px solid var(--primary);
    padding: 10px 16px; border-radius: 16px; font-size: 13px;
    box-shadow: 0 8px 24px rgba(0,0,0,0.45);
    display: none; max-width: 90vw; z-index: 50;
  }}
</style>
</head>
<body>
<div class="wrap">
  <div class="hero">
    <div class="avatar">D</div>
    <div>
      <h1>Daqiao Phone Setup</h1>
      <p>Configure your assistant using your phone keyboard</p>
    </div>
  </div>

  <form id="setupForm" onsubmit="return saveAll(event)">
    <div class="card">
      <div class="card-head"><h2 class="card-title">Profile &amp; Language</h2></div>
      <div class="field">
        <label>Your Name</label>
        <input id="user_name" name="user_name" value="{user_name}" placeholder="Enter your name">
      </div>
      <div class="field">
        <label>Wake Phrase (Assistant Name)</label>
        <input id="wake_phrase" name="wake_phrase" value="{wake_phrase}" placeholder="hey daqiao">
      </div>
      <label>Language</label>
      <div class="chips">
        {chip("language", "vi-VN", "Tiếng Việt", language)}
        {chip("language", "en-US", "English", language)}
        {chip("language", "ja-JP", "日本語", language)}
      </div>
      <input type="hidden" id="language" value="{html.escape(language, quote=True)}">
    </div>

    <div class="card">
      <div class="card-head"><h2 class="card-title">AI Engine</h2></div>
      <div class="chips">
        {chip("llm", "gemini", "Google Gemini", llm_provider)}
        {chip("llm", "local", "Offline AI", llm_provider)}
        {chip("llm", "openai", "OpenAI", llm_provider)}
        {chip("llm", "groq", "Groq", llm_provider)}
      </div>
      <input type="hidden" id="llm_provider" value="{html.escape(llm_provider, quote=True)}">

      <div id="pane-gemini" class="pane">
        <div class="field">
          <label>Gemini API Key {badge(has_gemini)}</label>
          <input id="gemini_api_key" type="password" placeholder="Leave blank to keep existing">
        </div>
      </div>

      <div id="pane-local" class="pane">
        <div class="field">
          <label>Ollama / Local Endpoint</label>
          <input id="ollama_endpoint" value="{ollama_endpoint}">
        </div>
        <div class="field">
          <label>Model</label>
          <input id="ollama_model" value="{ollama_model}">
        </div>
      </div>

      <div id="pane-openai" class="pane">
        <div class="field">
          <label>OpenAI API Key {badge(has_openai)}</label>
          <input id="openai_api_key" type="password" placeholder="sk-... (leave blank to keep)">
        </div>
        <div class="field">
          <label>Model</label>
          <input id="openai_model" value="{openai_model}">
        </div>
      </div>

      <div id="pane-groq" class="pane">
        <div class="field">
          <label>Groq API Key {badge(has_groq)}</label>
          <input id="groq_api_key" type="password" placeholder="gsk_... (leave blank to keep)">
        </div>
        <div class="field">
          <label>Model</label>
          <input id="groq_model" value="{groq_model}">
        </div>
      </div>
    </div>

    <div class="card">
      <div class="card-head">
        <h2 class="card-title">Home Assistant</h2>
        {badge(has_ha_token)}
      </div>
      <div class="field">
        <label>Home Assistant URL</label>
        <input id="ha_url" value="{ha_url}" placeholder="http://homeassistant.local:8123">
      </div>
      <div class="field">
        <label>Long-Lived Access Token</label>
        <input id="ha_token" type="password" placeholder="Leave blank to keep existing">
      </div>
    </div>

    <div class="card">
      <div class="card-head">
        <h2 class="card-title">Spotify</h2>
        {badge(has_spotify_refresh)}
      </div>
      <div class="field">
        <label>Spotify Client ID</label>
        <input id="spotify_client_id" value="{spotify_client_id}" placeholder="From Spotify Developer Dashboard">
      </div>
      <div class="field">
        <label>Client Secret (optional) {badge(has_spotify_secret)}</label>
        <input id="spotify_client_secret" type="password" placeholder="Leave blank to keep existing">
      </div>
      <button type="button" class="btn btn-tonal" onclick="startSpotifyOAuth()">
        Link Spotify Account
      </button>
      <div id="spotify-oauth-box" class="hidden" style="margin-top:12px;">
        <p class="hint">
          1. Tap below to sign in on Spotify, then copy the redirected
          <code>127.0.0.1:8888/callback?code=...</code> URL and paste it here:
        </p>
        <a id="spotify-auth-link" class="btn btn-spotify" href="#" target="_blank" style="margin-bottom:10px;">
          Open Spotify Login
        </a>
        <div class="field">
          <input id="spotify_callback_url" placeholder="Paste http://127.0.0.1:8888/callback?code=...">
        </div>
        <button type="button" class="btn btn-primary" onclick="finishSpotifyOAuth()">
          Finish Spotify Link
        </button>
      </div>
    </div>

    <button type="submit" class="btn btn-primary">Save &amp; Apply</button>
  </form>
</div>
<div id="toast" class="toast"></div>

<script>
function showToast(msg) {{
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.style.display = 'block';
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => el.style.display = 'none', 3500);
}}

function selectChip(group, val) {{
  document.querySelectorAll('.chip[data-group="' + group + '"]').forEach(c => {{
    c.classList.toggle('active', c.dataset.val === val);
  }});
  if (group === 'language') document.getElementById('language').value = val;
  if (group === 'llm') {{
    document.getElementById('llm_provider').value = val;
    updatePanes();
  }}
}}

function updatePanes() {{
  const p = document.getElementById('llm_provider').value;
  ['gemini','local','openai','groq'].forEach(k => {{
    document.getElementById('pane-' + k).classList.toggle('hidden', k !== p);
  }});
}}
updatePanes();

function collectPayload() {{
  const out = {{
    user_name: document.getElementById('user_name').value.trim(),
    wake_phrase: document.getElementById('wake_phrase').value.trim(),
    language: document.getElementById('language').value,
    llm_provider: document.getElementById('llm_provider').value,
    ollama_endpoint: document.getElementById('ollama_endpoint').value.trim(),
    ollama_model: document.getElementById('ollama_model').value.trim(),
    openai_model: document.getElementById('openai_model').value.trim(),
    groq_model: document.getElementById('groq_model').value.trim(),
    ha_url: document.getElementById('ha_url').value.trim(),
    spotify_client_id: document.getElementById('spotify_client_id').value.trim()
  }};
  ['gemini_api_key','openai_api_key','groq_api_key','ha_token','spotify_client_secret'].forEach(id => {{
    const v = document.getElementById(id).value.trim();
    if (v) out[id] = v;
  }});
  return out;
}}

async function saveAll(ev) {{
  ev.preventDefault();
  try {{
    const res = await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify(collectPayload())
    }});
    const data = await res.json();
    showToast(data.message || (data.ok ? 'Saved!' : 'Save failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }}
  return false;
}}

async function startSpotifyOAuth() {{
  const cid = document.getElementById('spotify_client_id').value.trim();
  if (!cid) {{
    showToast('Enter Spotify Client ID first.');
    return;
  }}
  try {{
    const res = await fetch('/spotify/start', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{
        spotify_client_id: cid,
        spotify_client_secret: document.getElementById('spotify_client_secret').value.trim() || null
      }})
    }});
    const data = await res.json();
    if (!data.ok) {{
      showToast(data.message || 'Could not start Spotify OAuth');
      return;
    }}
    document.getElementById('spotify-auth-link').href = data.authorize_url;
    document.getElementById('spotify-oauth-box').classList.remove('hidden');
  }} catch (e) {{
    showToast('Error: ' + e);
  }}
}}

async function finishSpotifyOAuth() {{
  const cb = document.getElementById('spotify_callback_url').value.trim();
  if (!cb) {{
    showToast('Paste the callback URL first.');
    return;
  }}
  try {{
    const res = await fetch('/spotify/finish', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{callback_url: cb}})
    }});
    const data = await res.json();
    showToast(data.message || 'Spotify linked!');
  }} catch (e) {{
    showToast('Error: ' + e);
  }}
}}
</script>
</body>
</html>"""


class SetupPortalServer:
    """Hosts the MD3 phone setup portal and Spotify callback endpoints."""

    def __init__(
        self,
        port: int,
        get_snapshot: Callable[[], Dict[str, Any]],
        on_save: Callable[[Dict[str, Any]], Tuple[bool, str]],
        on_spotify_start: Callable[[Optional[str], Optional[str]], Dict[str, Any]],
        on_spotify_finish: Callable[[str], Tuple[bool, str]],
        callback_path: str = "/callback",
    ):
        self.port = port
        self._get_snapshot = get_snapshot
        self._on_save = on_save
        self._on_spotify_start = on_spotify_start
        self._on_spotify_finish = on_spotify_finish
        self._callback_path = callback_path or "/callback"
        self._server: Optional[ThreadingHTTPServer] = None
        self._timer: Optional[threading.Timer] = None

    def start(self, timeout_seconds: int = 900) -> str:
        self.stop()
        portal = self

        class Handler(BaseHTTPRequestHandler):
            def _send_html(self, status: int, body_text: str) -> None:
                body = body_text.encode("utf-8")
                self.send_response(status)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def _send_json(self, status: int, payload: Dict[str, Any]) -> None:
                body = json.dumps(payload).encode("utf-8")
                self.send_response(status)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def _read_json(self) -> Dict[str, Any]:
                length = min(int(self.headers.get("Content-Length", "0") or 0), 32768)
                raw = self.rfile.read(length).decode("utf-8", errors="replace")
                if not raw:
                    return {}
                try:
                    data = json.loads(raw)
                    return data if isinstance(data, dict) else {}
                except json.JSONDecodeError:
                    return {}

            def do_GET(self) -> None:
                if self.path == "/" or self.path.startswith("/?"):
                    self._send_html(200, render_portal_html(portal._get_snapshot()))
                    return
                if self.path.startswith(portal._callback_path):
                    ok, msg = portal._on_spotify_finish(
                        f"http://127.0.0.1:{portal.port}{self.path}"
                    )
                    self._send_html(
                        200 if ok else 400,
                        f"<html><body style='font-family:system-ui,sans-serif;background:#141218;color:#E6E0E9;padding:24px'>"
                        f"<h2>{html.escape(msg)}</h2>"
                        f"<p><a style='color:#A8C7FA' href='/'>Back to Daqiao Setup</a></p></body></html>",
                    )
                    return
                self.send_error(404)

            def do_POST(self) -> None:
                if self.path == "/api/save":
                    data = self._read_json()
                    ok, msg = portal._on_save(data)
                    self._send_json(200 if ok else 400, {"ok": ok, "message": msg})
                    return
                if self.path == "/spotify/start":
                    data = self._read_json()
                    res = portal._on_spotify_start(
                        data.get("spotify_client_id"),
                        data.get("spotify_client_secret"),
                    )
                    self._send_json(200 if res.get("ok") else 400, res)
                    return
                if self.path == "/spotify/finish":
                    data = self._read_json()
                    cb = str(data.get("callback_url") or "")
                    ok, msg = portal._on_spotify_finish(cb)
                    self._send_json(200 if ok else 400, {"ok": ok, "message": msg})
                    return
                self.send_error(404)

            def log_message(self, format: str, *args: Any) -> None:
                return

        server = ThreadingHTTPServer(("0.0.0.0", self.port), Handler)
        server.daemon_threads = True
        self._server = server
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self._timer = threading.Timer(timeout_seconds, self.stop)
        self._timer.daemon = True
        self._timer.start()
        lan_ip = get_lan_ip()
        return (
            f"http://{lan_ip}:{self.port}/"
            if lan_ip
            else f"http://127.0.0.1:{self.port}/"
        )

    def stop(self) -> None:
        if self._timer:
            self._timer.cancel()
            self._timer = None
        server = self._server
        if server:
            self._server = None
            threading.Thread(target=server.shutdown, daemon=True).start()
