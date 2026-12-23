#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Unified Material Design 3 phone setup portal hosted on LAN."""

import hmac
import html
import json
import logging
import secrets
import socket
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable, Dict, Optional, Tuple

from .auth import build_spotify_auth_url, exchange_spotify_code
from .config import DEFAULT_GEMINI_MODEL, normalize_provider_name

logger = logging.getLogger(__name__)

_PORTAL_THEME_CSS = """
  :root {
    --bg: #0B0D10;
    --surface: #111318;
    --surface-container: #171A1F;
    --surface-high: #1E2127;
    --primary: #A8C7FA;
    --on-primary: #062E6F;
    --primary-container: #174EA6;
    --on-primary-container: #D3E3FD;
    --secondary-container: #2C3A4F;
    --on-secondary-container: #D6E3F7;
    --on-surface: #E6E0E9;
    --on-surface-variant: #B8BCC6;
    --outline: #8E9199;
    --outline-variant: #3A3E46;
    --green: #81C995;
    --spotify: #1DB954;
    --spotify-hover: #1ED760;
  }
  input:focus-visible, button:focus-visible, a:focus-visible {
    outline: 2px solid var(--primary);
    outline-offset: 2px;
  }
"""


def get_lan_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("8.8.8.8", 80))
            ip = sock.getsockname()[0]
            if ip and not ip.startswith("127."):
                return ip
    except OSError:
        pass
    try:
        res = subprocess.run(
            ["ip", "-4", "-o", "addr", "show", "scope", "global"],
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
        if res.returncode == 0:
            for line in res.stdout.splitlines():
                parts = line.split()
                if "inet" in parts:
                    idx = parts.index("inet")
                    if idx + 1 < len(parts):
                        ip = parts[idx + 1].split("/", 1)[0]
                        if ip and not ip.startswith("127."):
                            return ip
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip and not ip.startswith("127."):
                return ip
    except OSError:
        pass
    return ""


def render_spotify_portal_html(snapshot: Dict[str, Any]) -> str:
    """Render a Material Design 3 Spotify-styled page for Soloist and Web API OAuth."""
    has_key = bool(snapshot.get("has_spotify_soloist_api_key"))
    has_oauth = bool(snapshot.get("has_spotify_oauth"))
    client_id = html.escape(str(snapshot.get("spotify_client_id", "")), quote=True)
    badge = (
        "<span id='soloist_badge' class='badge ok'>Configured</span>"
        if has_key
        else "<span id='soloist_badge' class='badge'>Not set</span>"
    )
    oauth_badge = (
        "<span id='oauth_badge' class='badge ok'>Connected</span>"
        if has_oauth
        else "<span id='oauth_badge' class='badge'>Not set</span>"
    )
    reset_soloist_disp = "block" if has_key else "none"
    reset_oauth_disp = "block" if (has_oauth or client_id) else "none"
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Configure Spotify — Victoria</title>
<style>
  {_PORTAL_THEME_CSS}
  * {{ box-sizing: border-box; }}
  body {{
    margin: 0;
    min-height: 100vh;
    display: flex;
    align-items: center;
    justify-content: center;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    background: var(--bg);
    color: var(--on-surface);
    padding: 20px 16px;
  }}
  .wrap {{ width: 100%; max-width: 440px; }}
  .card {{
    background: var(--surface);
    border: 1px solid var(--outline-variant);
    border-radius: 28px;
    padding: 24px 22px;
    box-shadow: 0 18px 40px rgba(0, 0, 0, 0.45);
  }}
  .head {{
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    margin-bottom: 18px;
  }}
  .brand {{
    display: flex;
    align-items: center;
    gap: 12px;
  }}
  .logo {{
    width: 42px;
    height: 42px;
    border-radius: 50%;
    background: var(--spotify);
    color: #000;
    display: grid;
    place-items: center;
  }}
  h1 {{ margin: 0; font-size: 21px; font-weight: 700; letter-spacing: -0.2px; }}
  .sub {{ margin: 2px 0 0; color: var(--on-surface-variant); font-size: 13px; }}
  .badge {{
    font-size: 11px;
    font-weight: 600;
    padding: 4px 10px;
    border-radius: 999px;
    background: var(--surface-high);
    color: var(--on-surface-variant);
    white-space: nowrap;
  }}
  .badge.ok {{ background: rgba(29, 185, 84, 0.18); color: #6ee7a0; }}
  .step {{
    background: var(--surface-container);
    border-radius: 20px;
    padding: 16px;
    margin-bottom: 12px;
  }}
  .step-label {{
    font-size: 12px;
    font-weight: 700;
    text-transform: uppercase;
    letter-spacing: 0.6px;
    color: var(--spotify);
    margin-bottom: 6px;
  }}
  .step p {{ margin: 0 0 12px; font-size: 14px; color: var(--on-surface-variant); line-height: 1.45; }}
  input {{
    width: 100%;
    padding: 14px 16px;
    border-radius: 14px;
    border: 1px solid var(--outline-variant);
    background: var(--bg);
    color: var(--on-surface);
    font-size: 15px;
    margin-bottom: 12px;
  }}
  input:focus {{ border-color: var(--spotify); }}
  .btn {{
    display: flex;
    align-items: center;
    justify-content: center;
    width: 100%;
    padding: 14px 18px;
    border: 0;
    border-radius: 999px;
    font-size: 15px;
    font-weight: 700;
    cursor: pointer;
    text-decoration: none;
    transition: background 0.15s ease, transform 0.1s ease;
  }}
  .btn:active {{ transform: scale(0.98); }}
  .btn-primary {{ background: var(--spotify); color: #000; }}
  .btn-primary:hover {{ background: var(--spotify-hover); }}
  .btn-tonal {{ background: var(--surface-high); color: var(--on-surface); border: 1px solid var(--outline-variant); }}
  .toast {{
    position: fixed;
    left: 50%;
    bottom: 20px;
    transform: translateX(-50%);
    background: var(--surface-high);
    color: var(--on-surface);
    border: 1px solid var(--outline-variant);
    padding: 12px 18px;
    border-radius: 14px;
    font-size: 14px;
    display: none;
    max-width: 90%;
    text-align: center;
  }}
</style>
</head>
<body>
<div class="wrap">
  <div class="card">
    <div class="head">
      <div class="brand">
        <div class="logo" aria-hidden="true">
          <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round">
            <path d="M4 9.5c4.8-1.4 11.2-1 16 1.5"/>
            <path d="M5.5 13.8c4-1.1 9.2-.8 13 1.3"/>
            <path d="M7 17.8c3.2-.8 7.2-.6 10 1"/>
          </svg>
        </div>
        <div>
          <h1>Configure Spotify</h1>
          <p class="sub">Victoria Spotify Soloist</p>
        </div>
      </div>
      {badge}
    </div>

    <div class="step">
      <div class="step-label">Step 1 — Soloist Speaker</div>
      <p>Open the Spotify Developer Dashboard, copy your Soloist API key (<code>spak_...</code>), and send it to Victoria.</p>
      <a class="btn btn-tonal" href="https://developer.spotify.com/dashboard/soloist" target="_blank" rel="noopener" style="margin-bottom:10px;">
        Open Spotify Developer
      </a>
      <input id="soloist_key" type="password" placeholder="spak_... (Leave blank to keep existing)" autocomplete="off">
      <button type="button" class="btn btn-primary" onclick="configureSpotify()">
        Save Soloist Key
      </button>
      <button id="reset_soloist_btn" type="button" class="btn btn-tonal" style="margin-top:8px;display:{reset_soloist_disp};" onclick="resetSoloist()">
        Delete / Reset Soloist Key
      </button>
    </div>

    <div class="step" style="margin-bottom:0;">
      <div class="head" style="margin-bottom:8px;">
        <div class="step-label" style="margin-bottom:0;">Step 2 — Dashboard &amp; Search (Web API)</div>
        {oauth_badge}
      </div>
      <p>Add Redirect URI <code id="cb_hint">http://127.0.0.1:13337/spotify/callback</code> in your Spotify app, enter Client ID &amp; Secret, then authorize.</p>
      <input id="sp_client_id" type="text" placeholder="Spotify Client ID" value="{client_id}" autocomplete="off">
      <input id="sp_client_secret" type="password" placeholder="Spotify Client Secret (Leave blank to keep)" autocomplete="off">
      <button type="button" class="btn btn-primary" onclick="startSpotifyOAuth()">
        Authorize with Spotify
      </button>
      <div style="margin-top:12px;">
        <p>If Spotify redirected to <code>127.0.0.1</code> on your phone, paste the full callback URL below:</p>
        <input id="sp_callback_url" type="text" placeholder="http://127.0.0.1:13337/spotify/callback?code=..." autocomplete="off">
        <button type="button" class="btn btn-tonal" onclick="exchangeCallbackUrl()">
          Complete OAuth from URL
        </button>
      </div>
      <button id="reset_oauth_btn" type="button" class="btn btn-tonal" style="margin-top:8px;display:{reset_oauth_disp};" onclick="resetOAuth()">
        Delete / Reset Web API OAuth
      </button>
    </div>
  </div>
</div>
<div id="toast" class="toast"></div>
<script>
const cbEl = document.getElementById('cb_hint');
const spotifyRedirectUri = 'http://127.0.0.1:' + (location.port || '13337') + '/spotify/callback';
if (cbEl) cbEl.textContent = spotifyRedirectUri;
if (new URLSearchParams(location.search).get('connected') === '1') {{
  setTimeout(() => showToast('Spotify Web API connected!'), 150);
}}

function showToast(msg) {{
  const t = document.getElementById('toast');
  t.textContent = msg;
  t.style.display = 'block';
  clearTimeout(t._timer);
  t._timer = setTimeout(() => {{ t.style.display = 'none'; }}, 4000);
}}

async function configureSpotify() {{
  const key = document.getElementById('soloist_key').value.trim();
  if (!key) {{
    showToast('Paste your spak_... Soloist API key first.');
    return;
  }}
  try {{
    const res = await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{spotify_soloist_api_key: key}})
    }});
    const data = await res.json();
    if (data.ok) {{
      const badge = document.getElementById('soloist_badge');
      if (badge) {{
        badge.className = 'badge ok';
        badge.textContent = 'Configured';
      }}
      const btn = document.getElementById('reset_soloist_btn');
      if (btn) btn.style.display = 'block';
    }}
    showToast(data.ok ? 'Spotify Soloist configured on Victoria!' : (data.message || 'Save failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }}
}}

async function resetSoloist() {{
  try {{
    const res = await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{spotify_soloist_api_key: ''}})
    }});
    const data = await res.json();
    if (data.ok) {{
      document.getElementById('soloist_key').value = '';
      const badge = document.getElementById('soloist_badge');
      if (badge) {{ badge.className = 'badge'; badge.textContent = 'Not set'; }}
      const btn = document.getElementById('reset_soloist_btn');
      if (btn) btn.style.display = 'none';
    }}
    showToast(data.ok ? 'Soloist key cleared.' : (data.message || 'Reset failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }}
}}

async function saveOAuthFields() {{
  const cid = document.getElementById('sp_client_id').value.trim();
  const secret = document.getElementById('sp_client_secret').value.trim();
  const payload = {{}};
  if (cid) payload.spotify_client_id = cid;
  if (secret) payload.spotify_client_secret = secret;
  if (Object.keys(payload).length > 0) {{
    await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify(payload)
    }});
  }}
  return cid;
}}

async function startSpotifyOAuth() {{
  const cid = await saveOAuthFields();
  if (!cid) {{
    showToast('Enter your Spotify Client ID first.');
    return;
  }}
  const redirectUri = encodeURIComponent(spotifyRedirectUri);
  const tok = new URLSearchParams(location.search).get('token');
  const tokParam = tok ? '&token=' + encodeURIComponent(tok) : '';
  location.href = '/spotify/auth?redirect_uri=' + redirectUri + tokParam;
}}

async function exchangeCallbackUrl() {{
  const raw = document.getElementById('sp_callback_url').value.trim();
  if (!raw) {{
    showToast('Paste the callback URL or code first.');
    return;
  }}
  await saveOAuthFields();
  try {{
    const res = await fetch('/api/spotify/exchange', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{callback_url: raw, redirect_uri: spotifyRedirectUri}})
    }});
    const data = await res.json();
    if (data.ok) {{
      const badge = document.getElementById('oauth_badge');
      if (badge) {{ badge.className = 'badge ok'; badge.textContent = 'Connected'; }}
      const btn = document.getElementById('reset_oauth_btn');
      if (btn) btn.style.display = 'block';
    }}
    showToast(data.message || (data.ok ? 'Spotify Web API connected!' : 'OAuth failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }}
}}

async function resetOAuth() {{
  try {{
    const res = await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{
        spotify_client_id: '',
        spotify_client_secret: '',
        spotify_refresh_token: ''
      }})
    }});
    const data = await res.json();
    if (data.ok) {{
      document.getElementById('sp_client_id').value = '';
      document.getElementById('sp_client_secret').value = '';
      document.getElementById('sp_callback_url').value = '';
      const badge = document.getElementById('oauth_badge');
      if (badge) {{ badge.className = 'badge'; badge.textContent = 'Not set'; }}
      const btn = document.getElementById('reset_oauth_btn');
      if (btn) btn.style.display = 'none';
    }}
    showToast(data.ok ? 'Spotify Web API cleared.' : (data.message || 'Reset failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }}
}}
</script>
</body>
</html>"""


def render_portal_html(snapshot: Dict[str, Any]) -> str:
    """Render the Material Design 3 dark mobile setup portal."""
    device_name = html.escape(
        str(snapshot.get("device_name") or "Victoria"), quote=True
    )
    user_name = html.escape(str(snapshot.get("user_name", "")), quote=True)
    wake_phrase = html.escape(
        str(snapshot.get("wake_phrase", "hey victoria")), quote=True
    )
    raw_lang = str(snapshot.get("language", "vi-VN")).strip()
    lang_prefix = raw_lang.lower().split("-")[0]
    language = {"vi": "vi-VN", "en": "en-US", "ja": "ja-JP"}.get(
        lang_prefix, raw_lang or "vi-VN"
    )
    llm_provider = (
        normalize_provider_name(snapshot.get("llm_provider", "gemini")) or "gemini"
    )
    gemini_model = html.escape(
        str(snapshot.get("gemini_model") or DEFAULT_GEMINI_MODEL), quote=True
    )
    ollama_endpoint = html.escape(
        str(snapshot.get("ollama_endpoint", "http://localhost:11434/v1")), quote=True
    )
    ollama_model = html.escape(
        str(snapshot.get("ollama_model", "qwen2.5:0.5b")), quote=True
    )
    openai_base_url = html.escape(
        str(snapshot.get("openai_base_url") or "https://api.openai.com/v1"), quote=True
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
    has_gemini = bool(snapshot.get("has_gemini_api_key"))
    has_google_oauth = bool(snapshot.get("has_google_oauth"))
    has_openai = bool(snapshot.get("has_openai_api_key"))
    has_groq = bool(snapshot.get("has_groq_api_key"))
    has_ollama_key = bool(snapshot.get("has_ollama_api_key"))
    has_ha_token = bool(snapshot.get("has_ha_token"))
    has_soloist_key = bool(snapshot.get("has_spotify_soloist_api_key"))
    stt_engine = str(snapshot.get("stt_engine") or "faster_whisper").strip().lower()
    tts_engine = str(snapshot.get("tts_engine") or "piper").strip().lower()
    has_google_cloud_key = bool(snapshot.get("has_google_cloud_api_key"))
    smarthome_provider = (
        str(snapshot.get("smarthome_provider") or "homeassistant").strip().lower()
    )
    if smarthome_provider not in ("homeassistant", "tuya_ir"):
        smarthome_provider = "homeassistant"
    tuya_device_id = html.escape(str(snapshot.get("tuya_device_id") or ""), quote=True)
    tuya_ip = html.escape(str(snapshot.get("tuya_ip") or "Auto"), quote=True)
    tuya_version = str(snapshot.get("tuya_version") or 3.3)
    has_tuya_local_key = bool(snapshot.get("has_tuya_local_key"))
    tuya_ir_devices_json = json.dumps(snapshot.get("tuya_ir_devices") or []).replace(
        "<", "\\u003c"
    )

    def badge(ok: bool, extra_class: str = "") -> str:
        cls = f" {extra_class}" if extra_class else ""
        if ok:
            return f"<span class='badge ok{cls}'>[Configured]</span>"
        return f"<span class='badge{cls}'>Not set</span>"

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
<title>Victoria Setup</title>
<style>
  {_PORTAL_THEME_CSS}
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
    <div class="avatar" aria-hidden="true">
      <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
        <rect x="9" y="2" width="6" height="11" rx="3"/>
        <path d="M5 10a7 7 0 0 0 14 0"/>
        <line x1="12" y1="17" x2="12" y2="21"/>
        <line x1="8" y1="21" x2="16" y2="21"/>
      </svg>
    </div>
    <div>
      <h1>Victoria Phone Setup</h1>
      <p>Configure your assistant using your phone keyboard</p>
    </div>
  </div>

  <form id="setupForm" onsubmit="return saveAll(event)">
    <div class="card">
      <div class="card-head"><h2 class="card-title">Profile &amp; Language</h2></div>
      <div class="field">
        <label for="device_name">Device Name</label>
        <input id="device_name" name="device_name" value="{device_name}" placeholder="Victoria" maxlength="64">
      </div>
      <div class="field">
        <label for="user_name">Your Name</label>
        <input id="user_name" name="user_name" value="{user_name}" placeholder="Enter your name">
      </div>
      <div class="field">
        <label for="wake_phrase">Wake Phrase (Assistant Name)</label>
        <input id="wake_phrase" name="wake_phrase" value="{wake_phrase}" placeholder="hey victoria">
      </div>
      <label for="language">Language</label>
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
          <label>Google OAuth {badge(has_google_oauth)}</label>
        </div>
        <div class="field">
          <label for="gemini_api_key">Gemini API Key {badge(has_gemini)}</label>
          <input id="gemini_api_key" type="password" placeholder="Leave blank to keep existing">
          <label for="clear_gemini_api_key" style="justify-content:flex-start;gap:6px;margin-top:6px;"><input id="clear_gemini_api_key" type="checkbox" style="width:auto;">Clear saved Gemini API key</label>
        </div>
        <div class="field">
          <label for="gemini_model">Model</label>
          <input id="gemini_model" value="{gemini_model}">
        </div>
      </div>

      <div id="pane-local" class="pane">
        <div class="field">
          <label for="ollama_endpoint">Ollama / Local Endpoint</label>
          <input id="ollama_endpoint" value="{ollama_endpoint}">
        </div>
        <div class="field">
          <label for="ollama_model">Model</label>
          <input id="ollama_model" value="{ollama_model}">
        </div>
        <div class="field">
          <label for="ollama_api_key">Endpoint API Key (optional) {badge(has_ollama_key)}</label>
          <input id="ollama_api_key" type="password" placeholder="Leave blank to keep existing">
          <label for="clear_ollama_api_key" style="justify-content:flex-start;gap:6px;margin-top:6px;"><input id="clear_ollama_api_key" type="checkbox" style="width:auto;">Clear saved endpoint API key</label>
        </div>
      </div>

      <div id="pane-openai" class="pane">
        <div class="field">
          <label for="openai_api_key">OpenAI API Key {badge(has_openai)}</label>
          <input id="openai_api_key" type="password" placeholder="sk-... (leave blank to keep)">
          <label for="clear_openai_api_key" style="justify-content:flex-start;gap:6px;margin-top:6px;"><input id="clear_openai_api_key" type="checkbox" style="width:auto;">Clear saved OpenAI API key</label>
        </div>
        <div class="field">
          <label for="openai_base_url">Base URL</label>
          <input id="openai_base_url" value="{openai_base_url}">
        </div>
        <div class="field">
          <label for="openai_model">Model</label>
          <input id="openai_model" value="{openai_model}">
        </div>
      </div>

      <div id="pane-groq" class="pane">
        <div class="field">
          <label for="groq_api_key">Groq API Key {badge(has_groq)}</label>
          <input id="groq_api_key" type="password" placeholder="gsk_... (leave blank to keep)">
          <label for="clear_groq_api_key" style="justify-content:flex-start;gap:6px;margin-top:6px;"><input id="clear_groq_api_key" type="checkbox" style="width:auto;">Clear saved Groq API key</label>
        </div>
        <div class="field">
          <label for="groq_model">Model</label>
          <input id="groq_model" value="{groq_model}">
        </div>
      </div>
    </div>

    <div class="card">
      <div class="card-head">
        <h2 class="card-title">Voice &amp; Speech</h2>
        {badge(has_google_cloud_key)}
      </div>
      <div class="field">
        <label>Speech recognition (STT)</label>
        <div class="chips">
          {chip("stt", "auto", "Auto", stt_engine)}
          {chip("stt", "google", "Google Cloud", stt_engine)}
          {chip("stt", "groq", "Groq Whisper", stt_engine)}
          {chip("stt", "openai", "OpenAI Whisper", stt_engine)}
          {chip("stt", "faster_whisper", "Offline", stt_engine)}
        </div>
        <input id="stt_engine" type="hidden" value="{html.escape(stt_engine, quote=True)}">
      </div>
      <div class="field">
        <label>Assistant voice (TTS)</label>
        <div class="chips">
          {chip("tts", "auto", "Auto", tts_engine)}
          {chip("tts", "edge_tts", "Edge Neural", tts_engine)}
          {chip("tts", "google", "Google Voice", tts_engine)}
          {chip("tts", "piper", "Offline (Piper)", tts_engine)}
        </div>
        <input id="tts_engine" type="hidden" value="{html.escape(tts_engine, quote=True)}">
      </div>
      <div id="speech-pane-groq" class="field">
        <label for="stt_groq_api_key">Groq API Key (for Groq Whisper) {badge(has_groq)}</label>
        <input id="stt_groq_api_key" type="password" placeholder="gsk_... (free at console.groq.com)">
      </div>
      <div id="speech-pane-google" class="field">
        <label for="google_cloud_api_key">Google Cloud API Key (for Google STT/TTS) {badge(has_google_cloud_key)}</label>
        <input id="google_cloud_api_key" type="password" placeholder="AIza... (leave blank to keep)">
        <label for="clear_google_cloud_api_key" style="justify-content:flex-start;gap:6px;margin-top:6px;"><input id="clear_google_cloud_api_key" type="checkbox" style="width:auto;">Clear saved Google Cloud API key</label>
      </div>
      <p class="hint">
        Auto uses Groq/Google/OpenAI cloud speech and Edge Neural voice when online, and falls back to local faster-whisper and Piper offline.
      </p>
    </div>

    <div class="card">
      <div class="card-head">
        <h2 class="card-title">Smart Home</h2>
        {badge(has_ha_token if smarthome_provider == "homeassistant" else has_tuya_local_key)}
      </div>
      <div class="field">
        <label>Provider</label>
        <div class="chips">
          {chip("smarthome", "homeassistant", "Home Assistant", smarthome_provider)}
          {chip("smarthome", "tuya_ir", "Tuya Wi-Fi IR (Local LAN)", smarthome_provider)}
        </div>
        <input id="smarthome_provider" type="hidden" value="{smarthome_provider}">
      </div>

      <div id="sh-pane-homeassistant" class="pane">
        <div class="field">
          <label for="ha_url">Home Assistant URL</label>
          <input id="ha_url" value="{ha_url}" placeholder="http://homeassistant.local:8123">
        </div>
        <div class="field">
          <label for="ha_token">Long-Lived Access Token {badge(has_ha_token)}</label>
          <input id="ha_token" type="password" placeholder="Leave blank to keep existing">
        </div>
      </div>

      <div id="sh-pane-tuya_ir" class="pane">
        <p class="hint" style="margin-bottom:10px;">
          Works 100% offline over Wi-Fi using tinytuya. Save Device ID &amp; Local Key first, then learn buttons from your physical remote below.
        </p>
        <div class="field">
          <label for="tuya_device_id">Tuya Device ID</label>
          <input id="tuya_device_id" value="{tuya_device_id}" placeholder="bf...">
        </div>
        <div class="field">
          <label for="tuya_local_key">Tuya Local Key {badge(has_tuya_local_key)}</label>
          <input id="tuya_local_key" type="password" placeholder="16-char local key (leave blank to keep)">
          <label for="clear_tuya_local_key" style="justify-content:flex-start;gap:6px;margin-top:6px;"><input id="clear_tuya_local_key" type="checkbox" style="width:auto;">Clear saved Tuya local key</label>
        </div>
        <div class="field">
          <label for="tuya_ip">Blaster IP Address</label>
          <input id="tuya_ip" value="{tuya_ip}" placeholder="Auto or 192.168.1.50">
        </div>
        <div class="field">
          <label for="tuya_version">Protocol Version</label>
          <input id="tuya_version" value="{html.escape(tuya_version, quote=True)}" placeholder="3.3">
        </div>
        <hr style="border:0;border-top:1px solid rgba(255,255,255,0.1);margin:14px 0;">
        <div class="field">
          <label for="ir_dev_name">Learn Remote Button</label>
          <input id="ir_dev_name" placeholder="Device name (e.g. Bedroom AC, Living Room TV)">
        </div>
        <div style="display:flex;gap:8px;margin-bottom:10px;">
          <select id="ir_dev_type" style="flex:1;padding:10px;border-radius:10px;background:var(--surface-high);color:var(--on-surface);border:1px solid rgba(255,255,255,0.12);">
            <option value="climate">Air Conditioner</option>
            <option value="media_player">TV</option>
            <option value="fan">Fan</option>
            <option value="light">Light</option>
            <option value="switch">Switch</option>
          </select>
          <select id="ir_dev_room" style="flex:1;padding:10px;border-radius:10px;background:var(--surface-high);color:var(--on-surface);border:1px solid rgba(255,255,255,0.12);">
            <option value="living_room">Living Room</option>
            <option value="bedroom">Bedroom</option>
            <option value="kitchen">Kitchen</option>
          </select>
          <select id="ir_dev_action" style="flex:1;padding:10px;border-radius:10px;background:var(--surface-high);color:var(--on-surface);border:1px solid rgba(255,255,255,0.12);">
            <option value="on">Power On</option>
            <option value="off">Power Off</option>
            <option value="toggle">Power Toggle</option>
          </select>
        </div>
        <button type="button" id="btn-ir-learn" class="btn btn-tonal" onclick="learnTuyaIr()">
          Learn from Remote (15s)
        </button>
        <div id="tuya_ir_list" style="margin-top:12px;"></div>
      </div>
    </div>

    <div class="card">
      <div class="card-head">
        <h2 class="card-title">Spotify Soloist</h2>
        {badge(has_soloist_key, "soloist-badge")}
      </div>
      <p class="hint" style="margin-bottom:10px;">
        1. Open the Spotify Soloist Dashboard on your phone, generate a
        <code>spak_...</code> key, then paste it below:
      </p>
      <a class="btn btn-spotify" href="https://developer.spotify.com/dashboard/soloist" target="_blank" style="margin-bottom:12px;">
        Open Spotify Soloist Dashboard
      </a>
      <div class="field">
        <label for="spotify_soloist_api_key">Soloist API Key {badge(has_soloist_key, "soloist-badge")}</label>
        <input id="spotify_soloist_api_key" type="password" placeholder="spak_... (Leave blank to keep existing)">
      </div>
      <button type="button" class="btn btn-tonal" onclick="saveSoloistKey()">
        Save Soloist Key
      </button>
    </div>

    <div class="card">
      <div class="card-head"><h2 class="card-title">Web Hosting &amp; SSH</h2></div>
      <div class="field">
        <label for="webhost_enabled"><input id="webhost_enabled" type="checkbox" style="width:auto;margin-right:8px;" {"checked" if snapshot.get("webhost_enabled") else ""}>Enable static web server</label>
      </div>
      <div class="field">
        <label for="webhost_port">Port</label>
        <input id="webhost_port" type="number" value="{int(snapshot.get("webhost_port") or 8080)}">
      </div>
      <div class="field">
        <label for="webhost_sftp_enabled"><input id="webhost_sftp_enabled" type="checkbox" style="width:auto;margin-right:8px;" {"checked" if snapshot.get("webhost_sftp_enabled") else ""}>Enable SFTP deploy (chrooted webhost user)</label>
      </div>
      <div class="field">
        <label for="webhost_developer_ssh_enabled"><input id="webhost_developer_ssh_enabled" type="checkbox" style="width:auto;margin-right:8px;" {"checked" if snapshot.get("webhost_developer_ssh_enabled") else ""}>Enable Developer SSH (victoria shell)</label>
      </div>
      <div class="field">
        <label for="webhost_ssh_public_key">SSH Public Key {badge(bool(snapshot.get("has_webhost_ssh_public_key")))}</label>
        <input id="webhost_ssh_public_key" type="text" placeholder="ssh-ed25519 AAAA... (Leave blank to keep existing)">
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
  if (group === 'stt') {{
    document.getElementById('stt_engine').value = val;
    updateSpeechPanes();
  }}
  if (group === 'tts') {{
    document.getElementById('tts_engine').value = val;
    updateSpeechPanes();
  }}
  if (group === 'smarthome') {{
    document.getElementById('smarthome_provider').value = val;
    updateSmartHomePanes();
  }}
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
function updateSmartHomePanes() {{
  const p = document.getElementById('smarthome_provider').value;
  ['homeassistant','tuya_ir'].forEach(k => {{
    const el = document.getElementById('sh-pane-' + k);
    if (el) el.classList.toggle('hidden', k !== p);
  }});
}}
function updateSpeechPanes() {{
  const stt = document.getElementById('stt_engine').value;
  const tts = document.getElementById('tts_engine').value;
  const groqEl = document.getElementById('speech-pane-groq');
  const googleEl = document.getElementById('speech-pane-google');
  if (groqEl) groqEl.classList.toggle('hidden', stt !== 'groq' && stt !== 'auto');
  if (googleEl) googleEl.classList.toggle('hidden', stt !== 'google' && tts !== 'google' && stt !== 'auto' && tts !== 'auto');
}}
updatePanes();
updateSmartHomePanes();
updateSpeechPanes();

let _tuyaDevices = {tuya_ir_devices_json};
function escPortalHtml(s) {{
  return String(s || '').replace(/[&<>"']/g, c => ({{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}}[c]));
}}
function renderTuyaIrList() {{
  const box = document.getElementById('tuya_ir_list');
  if (!box) return;
  if (!_tuyaDevices || !_tuyaDevices.length) {{
    box.innerHTML = '<p class="hint">No learned IR devices yet.</p>';
    return;
  }}
  box.innerHTML = _tuyaDevices.map(d => {{
    const actions = (d.actions || []).join(', ');
    const id = escPortalHtml(d.id);
    return '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px 10px;margin-bottom:6px;border-radius:10px;background:var(--surface-high);">'
      + '<div><div style="font-weight:600;font-size:14px;">' + escPortalHtml(d.name) + '</div>'
      + '<div class="hint">' + escPortalHtml(d.device_type) + ' · ' + escPortalHtml(d.room) + ' · [' + escPortalHtml(actions) + ']</div></div>'
      + '<div style="display:flex;gap:6px;">'
      + '<button type="button" class="chip" onclick="testTuyaIr(\\'' + id + '\\',\\'on\\')">On</button>'
      + '<button type="button" class="chip" onclick="testTuyaIr(\\'' + id + '\\',\\'off\\')">Off</button>'
      + '<button type="button" class="chip" onclick="deleteTuyaIr(\\'' + id + '\\')">Del</button>'
      + '</div></div>';
  }}).join('');
}}
renderTuyaIrList();

async function learnTuyaIr() {{
  const btn = document.getElementById('btn-ir-learn');
  const name = document.getElementById('ir_dev_name').value.trim();
  if (!name) {{ showToast('Enter a device name first.'); return; }}
  btn.disabled = true;
  btn.textContent = 'Point remote at blaster & press button...';
  try {{
    const res = await fetch('/api/tuya-ir/learn', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{
        name: name,
        device_type: document.getElementById('ir_dev_type').value,
        room: document.getElementById('ir_dev_room').value,
        action: document.getElementById('ir_dev_action').value
      }})
    }});
    const data = await res.json();
    if (data.devices) {{ _tuyaDevices = data.devices; renderTuyaIrList(); }}
    showToast(data.message || (data.ok ? 'IR button saved!' : 'Learn failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }} finally {{
    btn.disabled = false;
    btn.textContent = 'Learn from Remote (15s)';
  }}
}}

async function testTuyaIr(devId, state) {{
  try {{
    const res = await fetch('/api/tuya-ir/test', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{device_id: devId, state: state}})
    }});
    const data = await res.json();
    if (data.devices) {{ _tuyaDevices = data.devices; renderTuyaIrList(); }}
    showToast(data.message || (data.ok ? 'Sent!' : 'Failed'));
  }} catch (e) {{ showToast('Connection error: ' + e); }}
}}

async function deleteTuyaIr(devId) {{
  try {{
    const res = await fetch('/api/tuya-ir/delete', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{device_id: devId}})
    }});
    const data = await res.json();
    if (data.devices) {{ _tuyaDevices = data.devices; renderTuyaIrList(); }}
    showToast(data.message || (data.ok ? 'Deleted' : 'Failed'));
  }} catch (e) {{ showToast('Connection error: ' + e); }}
}}

function collectPayload() {{
  const out = {{
    device_name: document.getElementById('device_name').value.trim(),
    user_name: document.getElementById('user_name').value.trim(),
    wake_phrase: document.getElementById('wake_phrase').value.trim(),
    language: document.getElementById('language').value,
    stt_engine: document.getElementById('stt_engine').value,
    tts_engine: document.getElementById('tts_engine').value,
    llm_provider: document.getElementById('llm_provider').value,
    gemini_model: document.getElementById('gemini_model').value.trim(),
    ollama_endpoint: document.getElementById('ollama_endpoint').value.trim(),
    ollama_model: document.getElementById('ollama_model').value.trim(),
    openai_base_url: document.getElementById('openai_base_url').value.trim(),
    openai_model: document.getElementById('openai_model').value.trim(),
    groq_model: document.getElementById('groq_model').value.trim(),
    smarthome_provider: document.getElementById('smarthome_provider').value,
    ha_url: document.getElementById('ha_url').value.trim(),
    tuya_device_id: document.getElementById('tuya_device_id').value.trim(),
    tuya_ip: document.getElementById('tuya_ip').value.trim() || 'Auto',
    tuya_version: parseFloat(document.getElementById('tuya_version').value || '3.3'),
    webhost_enabled: document.getElementById('webhost_enabled').checked,
    webhost_port: parseInt(document.getElementById('webhost_port').value || '8080', 10),
    webhost_sftp_enabled: document.getElementById('webhost_sftp_enabled').checked,
    webhost_developer_ssh_enabled: document.getElementById('webhost_developer_ssh_enabled').checked
  }};
  ['gemini_api_key','openai_api_key','groq_api_key','ollama_api_key','google_cloud_api_key','ha_token','tuya_local_key','spotify_soloist_api_key','webhost_ssh_public_key'].forEach(id => {{
    const v = document.getElementById(id).value.trim();
    const clearEl = document.getElementById('clear_' + id);
    if (v) out[id] = v;
    else if (clearEl && clearEl.checked) out[id] = '';
  }});
  const sttGroqEl = document.getElementById('stt_groq_api_key');
  if (sttGroqEl && sttGroqEl.value.trim() && !out.groq_api_key) {{
    out.groq_api_key = sttGroqEl.value.trim();
  }}
  return out;
}}

async function saveSoloistKey() {{
  const key = document.getElementById('spotify_soloist_api_key').value.trim();
  if (!key) {{
    showToast('Paste your spak_... Soloist API key first.');
    return;
  }}
  try {{
    const res = await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify({{spotify_soloist_api_key: key}})
    }});
    const data = await res.json();
    if (data.ok) {{
      document.querySelectorAll('.soloist-badge').forEach(el => {{
        el.className = 'badge ok soloist-badge';
        el.textContent = '[Configured]';
      }});
    }}
    showToast(data.message || (data.ok ? 'Spotify configured!' : 'Save failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }}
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
</script>
</body>
</html>"""


def render_webhost_portal_html(snapshot: Dict[str, Any]) -> str:
    """Render a dedicated Web Hosting & SSH setup page."""
    lan_ip = html.escape(get_lan_ip(), quote=True)
    port = int(snapshot.get("webhost_port") or 8080)
    enabled = bool(snapshot.get("webhost_enabled"))
    sftp_enabled = bool(snapshot.get("webhost_sftp_enabled"))
    dev_ssh_enabled = bool(snapshot.get("webhost_developer_ssh_enabled"))
    has_key = bool(snapshot.get("has_webhost_ssh_public_key"))
    badge = (
        "<span class='badge ok'>[Configured]</span>"
        if has_key
        else "<span class='badge'>Not set</span>"
    )
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Victoria Web Hosting Setup</title>
<style>
  {_PORTAL_THEME_CSS}
  * {{ box-sizing: border-box; margin: 0; padding: 0; }}
  body {{
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    background: var(--bg); color: var(--on-surface);
    padding: 20px 16px 40px; line-height: 1.45;
  }}
  .wrap {{ max-width: 480px; margin: 0 auto; }}
  h1 {{ font-size: 22px; font-weight: 600; margin-bottom: 6px; }}
  .sub {{ color: var(--on-surface-variant); font-size: 13px; margin-bottom: 18px; }}
  .card {{
    background: var(--surface-container); border: 1px solid var(--outline-variant);
    border-radius: 18px; padding: 16px; margin-bottom: 14px;
  }}
  .field {{ margin-bottom: 12px; }}
  .field:last-child {{ margin-bottom: 0; }}
  label {{ display: block; font-size: 13px; color: var(--on-surface-variant); margin-bottom: 6px; }}
  input[type=text], input[type=number] {{
    width: 100%; background: var(--surface); color: var(--on-surface);
    border: 1px solid var(--outline-variant); border-radius: 12px;
    padding: 11px 12px; font-size: 14px;
  }}
  input:focus {{ border-color: var(--primary); }}
  .badge {{
    display: inline-block; font-size: 11px; padding: 2px 7px; border-radius: 999px;
    background: var(--surface-high); color: var(--on-surface-variant); margin-left: 6px;
  }}
  .badge.ok {{ background: rgba(129,201,149,0.16); color: var(--green); }}
  .btn {{
    width: 100%; border: 0; border-radius: 999px; padding: 13px 16px;
    font-size: 14px; font-weight: 600; cursor: pointer;
    background: var(--primary); color: var(--on-primary);
  }}
  code {{ background: var(--bg); padding: 2px 6px; border-radius: 6px; font-size: 12px; }}
  .toast {{
    position: fixed; left: 50%; bottom: 20px; transform: translateX(-50%);
    background: var(--surface-high); color: var(--on-surface);
    border: 1px solid var(--primary); padding: 10px 18px;
    border-radius: 999px; font-size: 13px; display: none;
  }}
</style>
</head>
<body>
<div class="wrap">
  <h1>Web Hosting &amp; SSH</h1>
  <p class="sub">Static site root: <code>/srv/victoria/www/html</code> &bull; URL: <code>http://{lan_ip}:{port}</code></p>
  <form onsubmit="return saveWebhost(event)">
    <div class="card">
      <div class="field">
        <label for="webhost_enabled"><input id="webhost_enabled" type="checkbox" style="width:auto;margin-right:8px;" {"checked" if enabled else ""}>Enable static web server</label>
      </div>
      <div class="field">
        <label for="webhost_port">Port</label>
        <input id="webhost_port" type="number" value="{port}">
      </div>
      <div class="field">
        <label for="webhost_sftp_enabled"><input id="webhost_sftp_enabled" type="checkbox" style="width:auto;margin-right:8px;" {"checked" if sftp_enabled else ""}>SFTP deploy (<code>sftp webhost@{lan_ip}:/html</code>)</label>
      </div>
      <div class="field">
        <label for="webhost_developer_ssh_enabled"><input id="webhost_developer_ssh_enabled" type="checkbox" style="width:auto;margin-right:8px;" {"checked" if dev_ssh_enabled else ""}>Developer SSH (<code>ssh victoria@{lan_ip}</code>)</label>
      </div>
      <div class="field">
        <label for="webhost_ssh_public_key">SSH Public Key {badge}</label>
        <input id="webhost_ssh_public_key" type="text" placeholder="ssh-ed25519 AAAA... (Leave blank to keep existing)">
      </div>
    </div>
    <button type="submit" class="btn">Save &amp; Apply</button>
  </form>
</div>
<div id="toast" class="toast"></div>
<script>
function showToast(msg) {{
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.style.display = 'block';
  setTimeout(() => {{ el.style.display = 'none'; }}, 3000);
}}
async function saveWebhost(ev) {{
  ev.preventDefault();
  const body = {{
    webhost_enabled: document.getElementById('webhost_enabled').checked,
    webhost_port: parseInt(document.getElementById('webhost_port').value || '8080', 10),
    webhost_sftp_enabled: document.getElementById('webhost_sftp_enabled').checked,
    webhost_developer_ssh_enabled: document.getElementById('webhost_developer_ssh_enabled').checked
  }};
  const key = document.getElementById('webhost_ssh_public_key').value.trim();
  if (key) body.webhost_ssh_public_key = key;
  try {{
    const res = await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify(body)
    }});
    const data = await res.json();
    showToast(data.message || (data.ok ? 'Saved!' : 'Save failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }}
  return false;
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
        get_secret: Optional[Callable[[str], str]] = None,
        session_token: Optional[str] = None,
        on_stop: Optional[Callable[[], None]] = None,
        on_tuya_ir: Optional[
            Callable[[str, Dict[str, Any]], Tuple[bool, str, Dict[str, Any]]]
        ] = None,
    ):
        self.port = port
        self._get_snapshot = get_snapshot
        self._on_save = on_save
        self._get_secret = get_secret
        self.session_token = session_token
        self._on_stop = on_stop
        self._on_tuya_ir = on_tuya_ir
        self._server: Optional[ThreadingHTTPServer] = None
        self._timer: Optional[threading.Timer] = None
        self._lock = threading.Lock()
        self._spotify_states: Dict[str, float] = {}

    def _issue_spotify_state(self, ttl_seconds: float = 600.0) -> str:
        now = time.monotonic()
        state = secrets.token_urlsafe(24)
        with self._lock:
            self._spotify_states = {
                k: exp for k, exp in self._spotify_states.items() if exp > now
            }
            self._spotify_states[state] = now + ttl_seconds
        return state

    def _consume_spotify_state(self, state: str) -> bool:
        if not state:
            return False
        now = time.monotonic()
        with self._lock:
            self._spotify_states = {
                k: exp for k, exp in self._spotify_states.items() if exp > now
            }
            return self._spotify_states.pop(state, None) is not None

    def start(self, timeout_seconds: int = 900) -> str:
        with self._lock:
            self._stop_locked()
            portal = self

            class Handler(BaseHTTPRequestHandler):
                timeout = 10

                def _is_authorized(self) -> bool:
                    expected = portal.session_token
                    if not expected:
                        return True
                    header_tok = self.headers.get("X-Victoria-Token", "")
                    if header_tok and hmac.compare_digest(header_tok, expected):
                        return True
                    qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
                    query_tok = (qs.get("token") or [""])[0]
                    return bool(query_tok and hmac.compare_digest(query_tok, expected))

                def _send_html(self, status: int, body_text: str) -> None:
                    if status == 200 and portal.session_token:
                        tok_js = json.dumps(portal.session_token)
                        shim = (
                            "<script>(function(){var t="
                            + tok_js
                            + ";var f=window.fetch;window.fetch=function(u,o){o=o||{};"
                            + "o.headers=Object.assign({},o.headers||{},{'X-Victoria-Token':t});"
                            + "return f(u,o);};})();</script>"
                        )
                        if "</body>" in body_text:
                            body_text = body_text.replace(
                                "</body>", f"{shim}</body>", 1
                            )
                        else:
                            body_text += shim
                    body = body_text.encode("utf-8")
                    self.send_response(status)
                    self.send_header("Content-Type", "text/html; charset=utf-8")
                    self.send_header("Referrer-Policy", "no-referrer")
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

                def _read_json(self) -> Optional[Dict[str, Any]]:
                    try:
                        raw_len = int(self.headers.get("Content-Length", "0") or 0)
                    except (ValueError, TypeError):
                        return None
                    if raw_len < 0:
                        return None
                    length = min(raw_len, 32768)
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
                        if not self._is_authorized():
                            self._send_html(403, "<h2>Unauthorized</h2>")
                            return
                        self._send_html(200, render_portal_html(portal._get_snapshot()))
                        return
                    if self.path == "/spotify" or self.path.startswith("/spotify?"):
                        if not self._is_authorized():
                            self._send_html(403, "<h2>Unauthorized</h2>")
                            return
                        self._send_html(
                            200, render_spotify_portal_html(portal._get_snapshot())
                        )
                        return
                    if self.path.startswith("/spotify/auth"):
                        if not self._is_authorized():
                            self._send_html(403, "<h2>Unauthorized</h2>")
                            return
                        snap = portal._get_snapshot()
                        cid = str(snap.get("spotify_client_id", "")).strip()
                        default_cb = f"http://127.0.0.1:{portal.port}/spotify/callback"
                        tok_q = (
                            f"?token={urllib.parse.quote(portal.session_token)}"
                            if portal.session_token
                            else ""
                        )
                        if not cid:
                            self.send_response(302)
                            self.send_header("Location", f"/spotify{tok_q}")
                            self.end_headers()
                            return
                        state = portal._issue_spotify_state()
                        self.send_response(302)
                        self.send_header(
                            "Location",
                            build_spotify_auth_url(cid, default_cb, state=state),
                        )
                        self.end_headers()
                        return
                    if self.path.startswith("/spotify/callback"):
                        parsed = urllib.parse.urlparse(self.path)
                        qs = urllib.parse.parse_qs(parsed.query)
                        state = (qs.get("state") or [""])[0]
                        if not portal._consume_spotify_state(state):
                            self._send_html(
                                403, "<h2>Invalid or expired OAuth state</h2>"
                            )
                            return
                        code = (qs.get("code") or [""])[0]
                        redirect_uri = (
                            f"http://127.0.0.1:{portal.port}/spotify/callback"
                        )
                        if code:
                            snap = portal._get_snapshot()
                            cid = str(snap.get("spotify_client_id", "")).strip()
                            secret = (
                                portal._get_secret("spotify_client_secret")
                                if portal._get_secret
                                else ""
                            )
                            tokens = exchange_spotify_code(
                                cid, secret, code, redirect_uri
                            )
                            if tokens and tokens.get("refresh_token"):
                                portal._on_save(
                                    {"spotify_refresh_token": tokens["refresh_token"]}
                                )
                                tok_suffix = (
                                    f"&token={urllib.parse.quote(portal.session_token)}"
                                    if portal.session_token
                                    else ""
                                )
                                self.send_response(302)
                                self.send_header(
                                    "Location", f"/spotify?connected=1{tok_suffix}"
                                )
                                self.end_headers()
                                return
                        tok_query = (
                            f"?token={urllib.parse.quote(portal.session_token)}"
                            if portal.session_token
                            else ""
                        )
                        self._send_html(
                            400,
                            f"<h2>Spotify OAuth failed</h2><p>Missing code or token exchange failed. <a href='/spotify{tok_query}'>Back</a></p>",
                        )
                        return
                    if self.path == "/webhost" or self.path.startswith("/webhost?"):
                        if not self._is_authorized():
                            self._send_html(403, "<h2>Unauthorized</h2>")
                            return
                        self._send_html(
                            200, render_webhost_portal_html(portal._get_snapshot())
                        )
                        return
                    self.send_error(404)

                def do_POST(self) -> None:
                    if not self._is_authorized():
                        self._send_json(
                            403,
                            {
                                "ok": False,
                                "message": "Invalid or missing session token",
                            },
                        )
                        return
                    if self.path == "/api/save":
                        data = self._read_json()
                        if data is None:
                            self._send_json(
                                400, {"ok": False, "message": "Invalid Content-Length"}
                            )
                            return
                        ok, msg = portal._on_save(data)
                        self._send_json(200 if ok else 400, {"ok": ok, "message": msg})
                        return
                    if self.path in (
                        "/api/tuya-ir/learn",
                        "/api/tuya-ir/test",
                        "/api/tuya-ir/delete",
                    ):
                        data = self._read_json()
                        if data is None:
                            self._send_json(
                                400, {"ok": False, "message": "Invalid Content-Length"}
                            )
                            return
                        if portal._on_tuya_ir is None:
                            self._send_json(
                                400,
                                {"ok": False, "message": "Tuya IR is unavailable"},
                            )
                            return
                        ir_action = self.path.rsplit("/", 1)[-1]
                        ok, msg, extra = portal._on_tuya_ir(ir_action, data)
                        body = {"ok": ok, "message": msg}
                        if extra:
                            body.update(extra)
                        self._send_json(200 if ok else 400, body)
                        return
                    if self.path == "/api/spotify/exchange":
                        data = self._read_json()
                        if data is None:
                            self._send_json(
                                400, {"ok": False, "message": "Invalid Content-Length"}
                            )
                            return
                        raw_cb = str(data.get("callback_url") or "").strip()
                        redirect_uri = str(
                            data.get("redirect_uri")
                            or f"http://127.0.0.1:{portal.port}/spotify/callback"
                        )
                        code = raw_cb
                        if "code=" in raw_cb:
                            parsed = urllib.parse.urlparse(raw_cb)
                            qs = urllib.parse.parse_qs(parsed.query)
                            code = (qs.get("code") or [""])[0]
                            if parsed.scheme and parsed.netloc and parsed.path:
                                redirect_uri = (
                                    f"{parsed.scheme}://{parsed.netloc}{parsed.path}"
                                )
                        snap = portal._get_snapshot()
                        cid = str(snap.get("spotify_client_id", "")).strip()
                        secret = (
                            portal._get_secret("spotify_client_secret")
                            if portal._get_secret
                            else ""
                        )
                        if not cid or not code:
                            self._send_json(
                                400,
                                {"ok": False, "message": "Missing Client ID or code."},
                            )
                            return
                        tokens = exchange_spotify_code(cid, secret, code, redirect_uri)
                        if tokens and tokens.get("refresh_token"):
                            portal._on_save(
                                {"spotify_refresh_token": tokens["refresh_token"]}
                            )
                            self._send_json(
                                200,
                                {"ok": True, "message": "Spotify Web API connected!"},
                            )
                            return
                        self._send_json(
                            400,
                            {
                                "ok": False,
                                "message": "Token exchange failed. Check Client ID, Secret, and Redirect URI.",
                            },
                        )
                        return
                    self.send_error(404)

                def log_message(self, format: str, *args: Any) -> None:
                    return

            class _PortalHTTPServer(ThreadingHTTPServer):
                allow_reuse_address = True
                daemon_threads = True

            server = _PortalHTTPServer(("0.0.0.0", self.port), Handler)
            self._server = server
            self.port = int(server.server_address[1])
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self._timer = threading.Timer(timeout_seconds, self.stop)
            self._timer.daemon = True
            self._timer.start()
            lan_ip = get_lan_ip()
            base = (
                f"http://{lan_ip}:{self.port}/"
                if lan_ip
                else f"http://127.0.0.1:{self.port}/"
            )
            if self.session_token:
                return f"{base}?token={urllib.parse.quote(self.session_token)}"
            return base

    def stop(self) -> None:
        with self._lock:
            on_stop = self._stop_locked()
        if on_stop is not None:
            try:
                on_stop()
            except Exception:
                logger.debug("Portal on_stop callback failed", exc_info=True)

    def _stop_locked(self) -> Optional[Callable[[], None]]:
        if self._timer:
            self._timer.cancel()
            self._timer = None
        server = self._server
        if server:
            self._server = None
            try:
                server.shutdown()
            except Exception:
                pass
            try:
                server.server_close()
            except Exception:
                pass
            return self._on_stop
        return None
