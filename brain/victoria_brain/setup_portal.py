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
    color-scheme: dark;
    --surface: #111318;
    --surface-container-low: #191C22;
    --surface-container: #1D2026;
    --surface-container-high: #272A31;
    --surface-container-highest: #32353C;
    --primary: #A8C7FA;
    --on-primary: #062E6F;
    --primary-hover: #BDD6FF;
    --primary-container: #174EA6;
    --on-primary-container: #D3E3FD;
    --secondary-container: #2B3B54;
    --on-secondary-container: #D6E3F7;
    --on-surface: #E3E2E9;
    --on-surface-variant: #C4C6D0;
    --outline: #8E9099;
    --outline-variant: #44474E;
    --status-ok-bg: rgba(129, 201, 149, 0.16);
    --status-ok-fg: #81C995;
    --spotify: #1DB954;
    --spotify-hover: #25CC60;
    --on-spotify: #041F0D;
    --state-hover: rgba(227, 226, 233, 0.08);
    --state-active: rgba(227, 226, 233, 0.12);
    --radius-sm: 8px;
    --radius-md: 12px;
    --radius-lg: 16px;
    --radius-full: 9999px;
  }
  :root[data-theme="light"] {
    color-scheme: light;
    --surface: #F9F9FF;
    --surface-container-low: #F3F3FA;
    --surface-container: #EDEDF4;
    --surface-container-high: #E2E2EC;
    --surface-container-highest: #D6D7E2;
    --primary: #1A56C4;
    --on-primary: #FFFFFF;
    --primary-hover: #1446A3;
    --primary-container: #D8E2FF;
    --on-primary-container: #001A41;
    --secondary-container: #D7E3F8;
    --on-secondary-container: #101C2B;
    --on-surface: #1A1B20;
    --on-surface-variant: #44474E;
    --outline: #74777F;
    --outline-variant: #C4C6D0;
    --status-ok-bg: #D7F5DF;
    --status-ok-fg: #135D2E;
    --spotify: #15803D;
    --spotify-hover: #166534;
    --on-spotify: #FFFFFF;
    --state-hover: rgba(26, 27, 32, 0.06);
    --state-active: rgba(26, 27, 32, 0.11);
  }
  *, *::before, *::after { box-sizing: border-box; }
  body {
    margin: 0;
    min-height: 100vh;
    background: var(--surface);
    color: var(--on-surface);
    font-family: "Google Sans", "Roboto", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
    font-size: 14px;
    line-height: 1.45;
    -webkit-font-smoothing: antialiased;
    padding: 16px 16px 56px;
  }
  a[href], button, select, label[for], input[type="checkbox"] {
    cursor: pointer;
  }
  button:disabled, input:disabled, select:disabled {
    cursor: not-allowed;
    opacity: 0.55;
  }
  input:focus-visible, select:focus-visible, button:focus-visible, a:focus-visible {
    outline: 2px solid var(--primary);
    outline-offset: 2px;
  }
  .wrap { width: 100%; max-width: 520px; margin: 0 auto; }
  .app-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    padding: 8px 2px 20px;
  }
  .brand {
    display: flex;
    align-items: center;
    gap: 14px;
    min-width: 0;
  }
  .brand-mark {
    width: 44px;
    height: 44px;
    flex-shrink: 0;
    border-radius: var(--radius-md);
    background: var(--primary-container);
    color: var(--on-primary-container);
    display: grid;
    place-items: center;
  }
  .brand-mark.spotify {
    background: transparent;
  }
  .app-bar h1 {
    margin: 0;
    font-size: 22px;
    font-weight: 600;
    line-height: 1.25;
    letter-spacing: -0.01em;
  }
  .app-bar .sub {
    margin: 2px 0 0;
    font-size: 13px;
    color: var(--on-surface-variant);
  }
  .icon-btn {
    min-width: 44px;
    min-height: 44px;
    border-radius: var(--radius-full);
    border: 1px solid var(--outline-variant);
    background: var(--surface-container);
    color: var(--on-surface);
    display: inline-grid;
    place-items: center;
    padding: 0;
    flex-shrink: 0;
    transition: background-color 0.15s ease;
  }
  .icon-btn:hover { background: var(--surface-container-high); }
  .icon-btn:active { background: var(--surface-container-highest); }
  .section {
    background: var(--surface-container);
    border-radius: var(--radius-lg);
    padding: 20px;
    margin-bottom: 16px;
  }
  .section-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    margin-bottom: 14px;
  }
  .section-title {
    margin: 0;
    font-size: 16px;
    font-weight: 600;
    line-height: 1.35;
    color: var(--on-surface);
  }
  .section-step {
    font-size: 13px;
    font-weight: 600;
    color: var(--primary);
    margin: 0 0 4px;
  }
  .section-step.spotify { color: var(--spotify); }
  .badge {
    display: inline-flex;
    align-items: center;
    font-size: 12px;
    font-weight: 500;
    padding: 3px 10px;
    border-radius: var(--radius-full);
    background: var(--surface-container-high);
    color: var(--on-surface-variant);
    white-space: nowrap;
  }
  .badge.ok {
    background: var(--status-ok-bg);
    color: var(--status-ok-fg);
  }
  .field { margin-bottom: 14px; }
  .field:last-child { margin-bottom: 0; }
  .field > label, .field-label {
    display: flex;
    justify-content: space-between;
    align-items: center;
    gap: 8px;
    font-size: 12px;
    font-weight: 500;
    color: var(--on-surface-variant);
    margin-bottom: 6px;
  }
  input[type="text"],
  input[type="password"],
  input[type="number"],
  input:not([type]),
  select {
    width: 100%;
    min-height: 44px;
    padding: 10px 14px;
    border-radius: var(--radius-md);
    border: 1px solid var(--outline-variant);
    background: var(--surface-container-low);
    color: var(--on-surface);
    font-family: inherit;
    font-size: 14px;
    transition: border-color 0.15s ease, background-color 0.15s ease;
  }
  input:hover:not(:disabled), select:hover:not(:disabled) {
    border-color: var(--outline);
  }
  input:focus, select:focus {
    border-color: var(--primary);
    background: var(--surface);
  }
  .chips {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    margin-bottom: 14px;
  }
  .chips:last-child { margin-bottom: 0; }
  .chip {
    min-height: 44px;
    padding: 8px 16px;
    border-radius: var(--radius-sm);
    border: 1px solid var(--outline-variant);
    background: transparent;
    color: var(--on-surface-variant);
    font-family: inherit;
    font-size: 13px;
    font-weight: 500;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    transition: background-color 0.15s ease, border-color 0.15s ease, color 0.15s ease;
  }
  .chip:hover:not(:disabled) { background: var(--state-hover); color: var(--on-surface); }
  .chip:active:not(:disabled) { background: var(--state-active); }
  .chip.active {
    background: var(--secondary-container);
    color: var(--on-secondary-container);
    border-color: transparent;
    font-weight: 600;
  }
  .chip.compact {
    min-height: 36px;
    padding: 6px 12px;
    font-size: 12px;
  }
  .switch-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    min-height: 44px;
    padding: 6px 2px;
    color: var(--on-surface);
    font-size: 14px;
    font-weight: 400;
    margin-bottom: 0;
  }
  .switch-row.subtle {
    font-size: 13px;
    color: var(--on-surface-variant);
    margin-top: 4px;
  }
  .md3-switch {
    appearance: none;
    -webkit-appearance: none;
    position: relative;
    width: 48px;
    height: 28px;
    flex-shrink: 0;
    margin: 0;
    border-radius: var(--radius-full);
    border: 2px solid var(--outline);
    background: var(--surface-container-highest);
    transition: background-color 0.18s ease, border-color 0.18s ease;
  }
  .md3-switch::after {
    content: "";
    position: absolute;
    top: 4px;
    left: 4px;
    width: 16px;
    height: 16px;
    border-radius: var(--radius-full);
    background: var(--outline);
    transition: transform 0.18s ease, background-color 0.18s ease, width 0.18s ease, height 0.18s ease, top 0.18s ease;
  }
  .md3-switch:checked {
    background: var(--primary);
    border-color: var(--primary);
  }
  .md3-switch:checked::after {
    top: 2px;
    width: 20px;
    height: 20px;
    transform: translateX(18px);
    background: var(--on-primary);
  }
  .btn {
    width: 100%;
    min-height: 46px;
    border: 0;
    border-radius: var(--radius-full);
    padding: 12px 20px;
    font-family: inherit;
    font-size: 14px;
    font-weight: 600;
    display: inline-flex;
    justify-content: center;
    align-items: center;
    gap: 8px;
    text-decoration: none;
    transition: background-color 0.15s ease, transform 0.1s ease, opacity 0.15s ease;
  }
  .btn:active:not(:disabled) { transform: scale(0.99); }
  .btn-primary { background: var(--primary); color: var(--on-primary); }
  .btn-primary:hover:not(:disabled) { background: var(--primary-hover); }
  .btn-tonal {
    background: var(--surface-container-high);
    color: var(--on-surface);
  }
  .btn-tonal:hover:not(:disabled) { background: var(--surface-container-highest); }
  .btn-outlined {
    background: transparent;
    color: var(--on-surface);
    border: 1px solid var(--outline-variant);
  }
  .btn-outlined:hover:not(:disabled) { background: var(--state-hover); }
  .btn-spotify { background: var(--spotify); color: var(--on-spotify); }
  .btn-spotify:hover:not(:disabled) { background: var(--spotify-hover); }
  .btn-stack { display: flex; flex-direction: column; gap: 10px; }
  .hidden { display: none; }
  .hint {
    font-size: 13px;
    color: var(--on-surface-variant);
    margin: 0 0 12px;
    line-height: 1.45;
  }
  .hint:last-child { margin-bottom: 0; }
  .divider {
    border: 0;
    border-top: 1px solid var(--outline-variant);
    margin: 16px 0;
  }
  .select-row {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
    gap: 8px;
    margin-bottom: 12px;
  }
  .ir-item {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
    padding: 10px 12px;
    margin-bottom: 8px;
    border-radius: var(--radius-md);
    background: var(--surface-container-high);
  }
  .ir-name { font-weight: 600; font-size: 14px; }
  .ir-actions { display: flex; gap: 6px; flex-shrink: 0; }
  code {
    background: var(--surface-container-high);
    color: var(--on-surface);
    padding: 2px 6px;
    border-radius: 6px;
    font-size: 12px;
    word-break: break-all;
  }
  .toast {
    position: fixed;
    left: 50%;
    bottom: 20px;
    transform: translateX(-50%);
    background: var(--surface-container-highest);
    color: var(--on-surface);
    border: 1px solid var(--outline-variant);
    padding: 12px 18px;
    border-radius: var(--radius-md);
    font-size: 13px;
    font-weight: 500;
    box-shadow: 0 4px 12px rgba(0, 0, 0, 0.32);
    display: none;
    max-width: min(90vw, 480px);
    text-align: center;
    z-index: 50;
  }
  @media (max-width: 420px) {
    .select-row { grid-template-columns: 1fr; }
  }
  @media (prefers-reduced-motion: reduce) {
    *, *::before, *::after {
      transition-duration: 0.01ms !important;
      animation-duration: 0.01ms !important;
    }
  }
"""

_PORTAL_THEME_TOGGLE_BTN = """
  <button type="button" id="themeToggle" class="icon-btn" onclick="togglePortalTheme()" aria-label="Switch color theme" title="Switch color theme">
    <svg id="themeIconSun" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      <circle cx="12" cy="12" r="4"/>
      <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/>
    </svg>
    <svg id="themeIconMoon" class="hidden" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      <path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/>
    </svg>
  </button>
"""

_PORTAL_THEME_JS = """
(function initPortalTheme() {
  const saved = localStorage.getItem('victoria_portal_theme');
  const prefersLight = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches;
  const theme = saved || (prefersLight ? 'light' : 'dark');
  applyPortalTheme(theme);
})();
function applyPortalTheme(theme) {
  document.documentElement.setAttribute('data-theme', theme);
  const sun = document.getElementById('themeIconSun');
  const moon = document.getElementById('themeIconMoon');
  if (sun && moon) {
    sun.classList.toggle('hidden', theme === 'light');
    moon.classList.toggle('hidden', theme !== 'light');
  }
}
function togglePortalTheme() {
  const cur = document.documentElement.getAttribute('data-theme') || 'dark';
  const next = cur === 'dark' ? 'light' : 'dark';
  localStorage.setItem('victoria_portal_theme', next);
  applyPortalTheme(next);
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
    reset_soloist_disp = "inline-flex" if has_key else "none"
    reset_oauth_disp = "inline-flex" if (has_oauth or client_id) else "none"
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Configure Spotify | Victoria</title>
<style>
  {_PORTAL_THEME_CSS}
</style>
</head>
<body>
<div class="wrap">
  <header class="app-bar">
    <div class="brand">
      <div class="brand-mark spotify" aria-hidden="true">
        <svg width="44" height="44" viewBox="0 0 512 512" fill="none">
          <circle cx="256" cy="256" r="192" fill="#1ED760"/>
          <path d="M141 195 c75 -20 164 -15 238 24" stroke="#000" stroke-width="36" stroke-linecap="round"/>
          <path d="M152 257 c61 -17 144 -13 203 24" stroke="#000" stroke-width="31" stroke-linecap="round"/>
          <path d="M156 315 c54 -12 116 -17 178 20" stroke="#000" stroke-width="24" stroke-linecap="round"/>
        </svg>
      </div>
      <div>
        <h1>Spotify</h1>
        <p class="sub">Victoria Spotify Soloist and Web API</p>
      </div>
    </div>
    {_PORTAL_THEME_TOGGLE_BTN}
  </header>

  <main>
    <section class="section" aria-labelledby="sp-step1-title">
      <div class="section-head">
        <div>
          <p class="section-step spotify">Step 1</p>
          <h2 id="sp-step1-title" class="section-title">Soloist speaker</h2>
        </div>
        {badge}
      </div>
      <p class="hint">Open the Spotify Developer dashboard, copy your Soloist API key (<code>spak_...</code>), and send it to Victoria.</p>
      <div class="field">
        <label for="soloist_key">Soloist API key</label>
        <input id="soloist_key" type="password" placeholder="spak_... (leave blank to keep existing)" autocomplete="off">
      </div>
      <div class="btn-stack">
        <a class="btn btn-outlined" href="https://developer.spotify.com/dashboard/soloist" target="_blank" rel="noopener">
          Open Spotify Developer dashboard
        </a>
        <button id="save_soloist_btn" type="button" class="btn btn-spotify" onclick="configureSpotify(this)">
          Save Soloist key
        </button>
        <button id="reset_soloist_btn" type="button" class="btn btn-tonal" style="display:{reset_soloist_disp};" onclick="resetSoloist(this)">
          Reset Soloist key
        </button>
      </div>
    </section>

    <section class="section" aria-labelledby="sp-step2-title">
      <div class="section-head">
        <div>
          <p class="section-step spotify">Step 2</p>
          <h2 id="sp-step2-title" class="section-title">Web API</h2>
        </div>
        {oauth_badge}
      </div>
      <p class="hint">Add Redirect URI <code id="cb_hint">http://127.0.0.1:13337/spotify/callback</code> in your Spotify app, enter Client ID and Secret, then authorize.</p>
      <div class="field">
        <label for="sp_client_id">Spotify Client ID</label>
        <input id="sp_client_id" type="text" placeholder="Enter Spotify Client ID" value="{client_id}" autocomplete="off">
      </div>
      <div class="field">
        <label for="sp_client_secret">Spotify Client Secret</label>
        <input id="sp_client_secret" type="password" placeholder="Leave blank to keep existing" autocomplete="off">
      </div>
      <div class="btn-stack" style="margin-bottom:16px;">
        <button id="oauth_start_btn" type="button" class="btn btn-spotify" onclick="startSpotifyOAuth(this)">
          Authorize with Spotify
        </button>
      </div>
      <hr class="divider">
      <div class="field">
        <label for="sp_callback_url">Callback URL (if redirected to 127.0.0.1 on phone)</label>
        <input id="sp_callback_url" type="text" placeholder="http://127.0.0.1:13337/spotify/callback?code=..." autocomplete="off">
      </div>
      <div class="btn-stack">
        <button id="oauth_exchange_btn" type="button" class="btn btn-tonal" onclick="exchangeCallbackUrl(this)">
          Complete OAuth
        </button>
        <button id="reset_oauth_btn" type="button" class="btn btn-outlined" style="display:{reset_oauth_disp};" onclick="resetOAuth(this)">
          Reset Web API OAuth
        </button>
      </div>
    </section>
  </main>
</div>
<div id="toast" class="toast" role="status" aria-live="polite"></div>
<script>
{_PORTAL_THEME_JS}
const cbEl = document.getElementById('cb_hint');
const spotifyRedirectUri = 'http://127.0.0.1:' + (location.port || '13337') + '/spotify/callback';
if (cbEl) cbEl.textContent = spotifyRedirectUri;
if (new URLSearchParams(location.search).get('connected') === '1') {{
  setTimeout(() => showToast('Spotify Web API connected.'), 150);
}}

function showToast(msg) {{
  const t = document.getElementById('toast');
  t.textContent = msg;
  t.style.display = 'block';
  clearTimeout(t._timer);
  t._timer = setTimeout(() => {{ t.style.display = 'none'; }}, 4000);
}}

async function withBusy(btn, busyLabel, fn) {{
  const orig = btn ? btn.textContent : '';
  if (btn) {{ btn.disabled = true; btn.textContent = busyLabel; }}
  try {{ return await fn(); }}
  finally {{ if (btn) {{ btn.disabled = false; btn.textContent = orig; }} }}
}}

async function configureSpotify(btn) {{
  const key = document.getElementById('soloist_key').value.trim();
  if (!key) {{
    showToast('Paste your spak_... Soloist API key first.');
    return;
  }}
  await withBusy(btn, 'Saving...', async () => {{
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
        const rbtn = document.getElementById('reset_soloist_btn');
        if (rbtn) rbtn.style.display = 'inline-flex';
      }}
      showToast(data.ok ? 'Spotify Soloist configured on Victoria.' : (data.message || 'Save failed'));
    }} catch (e) {{
      showToast('Connection error: ' + e);
    }}
  }});
}}

async function resetSoloist(btn) {{
  await withBusy(btn, 'Clearing...', async () => {{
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
        const rbtn = document.getElementById('reset_soloist_btn');
        if (rbtn) rbtn.style.display = 'none';
      }}
      showToast(data.ok ? 'Soloist key cleared.' : (data.message || 'Reset failed'));
    }} catch (e) {{
      showToast('Connection error: ' + e);
    }}
  }});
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

async function startSpotifyOAuth(btn) {{
  await withBusy(btn, 'Opening Spotify...', async () => {{
    const cid = await saveOAuthFields();
    if (!cid) {{
      showToast('Enter your Spotify Client ID first.');
      return;
    }}
    const redirectUri = encodeURIComponent(spotifyRedirectUri);
    const tok = new URLSearchParams(location.search).get('token');
    const tokParam = tok ? '&token=' + encodeURIComponent(tok) : '';
    location.href = '/spotify/auth?redirect_uri=' + redirectUri + tokParam;
  }});
}}

async function exchangeCallbackUrl(btn) {{
  const raw = document.getElementById('sp_callback_url').value.trim();
  if (!raw) {{
    showToast('Paste the callback URL or code first.');
    return;
  }}
  await withBusy(btn, 'Completing OAuth...', async () => {{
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
        const rbtn = document.getElementById('reset_oauth_btn');
        if (rbtn) rbtn.style.display = 'inline-flex';
      }}
      showToast(data.message || (data.ok ? 'Spotify Web API connected.' : 'OAuth failed'));
    }} catch (e) {{
      showToast('Connection error: ' + e);
    }}
  }});
}}

async function resetOAuth(btn) {{
  await withBusy(btn, 'Clearing...', async () => {{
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
        const rbtn = document.getElementById('reset_oauth_btn');
        if (rbtn) rbtn.style.display = 'none';
      }}
      showToast(data.ok ? 'Spotify Web API cleared.' : (data.message || 'Reset failed'));
    }} catch (e) {{
      showToast('Connection error: ' + e);
    }}
  }});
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
            return f"<span class='badge ok{cls}'>Configured</span>"
        return f"<span class='badge{cls}'>Not set</span>"

    def chip(group: str, val: str, label: str, current: str) -> str:
        active = " active" if current == val else ""
        pressed = "true" if current == val else "false"
        return (
            f"<button type='button' class='chip{active}' "
            f"aria-pressed='{pressed}' "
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
</style>
</head>
<body>
<div class="wrap">
  <header class="app-bar">
    <div class="brand">
      <div class="brand-mark" aria-hidden="true">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
          <rect x="9" y="2" width="6" height="11" rx="3"/>
          <path d="M5 10a7 7 0 0 0 14 0"/>
          <line x1="12" y1="17" x2="12" y2="21"/>
          <line x1="8" y1="21" x2="16" y2="21"/>
        </svg>
      </div>
      <div>
        <h1>Victoria Setup</h1>
        <p class="sub">Configure your assistant from your phone</p>
      </div>
    </div>
    {_PORTAL_THEME_TOGGLE_BTN}
  </header>

  <main>
  <form id="setupForm" onsubmit="return saveAll(event)">
    <section class="section" aria-labelledby="sec-profile">
      <div class="section-head"><h2 id="sec-profile" class="section-title">Profile</h2></div>
      <div class="field">
        <label for="device_name">Device name</label>
        <input id="device_name" name="device_name" value="{device_name}" placeholder="Victoria" maxlength="64">
      </div>
      <div class="field">
        <label for="user_name">Your name</label>
        <input id="user_name" name="user_name" value="{user_name}" placeholder="Enter your name">
      </div>
      <div class="field">
        <label for="wake_phrase">Wake phrase</label>
        <input id="wake_phrase" name="wake_phrase" value="{wake_phrase}" placeholder="hey victoria">
      </div>
      <div class="field">
        <span class="field-label">Language</span>
        <div class="chips" role="group" aria-label="Language">
          {chip("language", "vi-VN", "Tiếng Việt", language)}
          {chip("language", "en-US", "English", language)}
          {chip("language", "ja-JP", "日本語", language)}
        </div>
        <input type="hidden" id="language" value="{html.escape(language, quote=True)}">
      </div>
    </section>

    <section class="section" aria-labelledby="sec-ai">
      <div class="section-head"><h2 id="sec-ai" class="section-title">AI model</h2></div>
      <div class="chips" role="group" aria-label="AI provider">
        {chip("llm", "gemini", "Google Gemini", llm_provider)}
        {chip("llm", "local", "Offline AI", llm_provider)}
        {chip("llm", "openai", "OpenAI", llm_provider)}
        {chip("llm", "groq", "Groq", llm_provider)}
      </div>
      <input type="hidden" id="llm_provider" value="{html.escape(llm_provider, quote=True)}">

      <div id="pane-gemini" class="pane">
        <div class="field">
          <div class="field-label"><span>Google OAuth</span> {badge(has_google_oauth)}</div>
        </div>
        <div class="field">
          <label for="gemini_api_key">Gemini API key {badge(has_gemini)}</label>
          <input id="gemini_api_key" type="password" placeholder="Leave blank to keep existing">
          <label class="switch-row subtle" for="clear_gemini_api_key">
            <span>Clear saved Gemini API key</span>
            <input id="clear_gemini_api_key" type="checkbox" role="switch" class="md3-switch">
          </label>
        </div>
        <div class="field">
          <label for="gemini_model">Model</label>
          <input id="gemini_model" value="{gemini_model}">
        </div>
      </div>

      <div id="pane-local" class="pane">
        <div class="field">
          <label for="ollama_endpoint">Ollama endpoint</label>
          <input id="ollama_endpoint" value="{ollama_endpoint}">
        </div>
        <div class="field">
          <label for="ollama_model">Model</label>
          <input id="ollama_model" value="{ollama_model}">
        </div>
        <div class="field">
          <label for="ollama_api_key">Endpoint API key (optional) {badge(has_ollama_key)}</label>
          <input id="ollama_api_key" type="password" placeholder="Leave blank to keep existing">
          <label class="switch-row subtle" for="clear_ollama_api_key">
            <span>Clear saved endpoint API key</span>
            <input id="clear_ollama_api_key" type="checkbox" role="switch" class="md3-switch">
          </label>
        </div>
      </div>

      <div id="pane-openai" class="pane">
        <div class="field">
          <label for="openai_api_key">OpenAI API key {badge(has_openai)}</label>
          <input id="openai_api_key" type="password" placeholder="sk-... (leave blank to keep)">
          <label class="switch-row subtle" for="clear_openai_api_key">
            <span>Clear saved OpenAI API key</span>
            <input id="clear_openai_api_key" type="checkbox" role="switch" class="md3-switch">
          </label>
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
          <label for="groq_api_key">Groq API key {badge(has_groq)}</label>
          <input id="groq_api_key" type="password" placeholder="gsk_... (leave blank to keep)">
          <label class="switch-row subtle" for="clear_groq_api_key">
            <span>Clear saved Groq API key</span>
            <input id="clear_groq_api_key" type="checkbox" role="switch" class="md3-switch">
          </label>
        </div>
        <div class="field">
          <label for="groq_model">Model</label>
          <input id="groq_model" value="{groq_model}">
        </div>
      </div>
    </section>

    <section class="section" aria-labelledby="sec-speech">
      <div class="section-head">
        <h2 id="sec-speech" class="section-title">Speech</h2>
      </div>
      <div class="field">
        <span class="field-label">Speech recognition (STT)</span>
        <div class="chips" role="group" aria-label="Speech recognition">
          {chip("stt", "auto", "Auto", stt_engine)}
          {chip("stt", "google", "Google Cloud", stt_engine)}
          {chip("stt", "groq", "Groq Whisper", stt_engine)}
          {chip("stt", "openai", "OpenAI Whisper", stt_engine)}
          {chip("stt", "faster_whisper", "Offline", stt_engine)}
        </div>
        <input id="stt_engine" type="hidden" value="{html.escape(stt_engine, quote=True)}">
      </div>
      <div class="field">
        <span class="field-label">Assistant voice (TTS)</span>
        <div class="chips" role="group" aria-label="Assistant voice">
          {chip("tts", "auto", "Auto", tts_engine)}
          {chip("tts", "edge_tts", "Edge Neural", tts_engine)}
          {chip("tts", "google", "Google Voice", tts_engine)}
          {chip("tts", "piper", "Offline (Piper)", tts_engine)}
        </div>
        <input id="tts_engine" type="hidden" value="{html.escape(tts_engine, quote=True)}">
      </div>
      <div id="speech-pane-groq" class="field">
        <label for="stt_groq_api_key">Groq API key (for Groq Whisper) {badge(has_groq)}</label>
        <input id="stt_groq_api_key" type="password" placeholder="gsk_... (free at console.groq.com)">
      </div>
      <div id="speech-pane-google" class="field">
        <label for="google_cloud_api_key">Google Cloud API key (for Google STT/TTS) {badge(has_google_cloud_key)}</label>
        <input id="google_cloud_api_key" type="password" placeholder="AIza... (leave blank to keep)">
        <label class="switch-row subtle" for="clear_google_cloud_api_key">
          <span>Clear saved Google Cloud API key</span>
          <input id="clear_google_cloud_api_key" type="checkbox" role="switch" class="md3-switch">
        </label>
      </div>
      <p class="hint">
        Auto uses Groq, Google, or OpenAI cloud speech and Edge Neural voice when online, and falls back to local faster-whisper and Piper offline.
      </p>
    </section>

    <section class="section" aria-labelledby="sec-smarthome">
      <div class="section-head">
        <h2 id="sec-smarthome" class="section-title">Smart home</h2>
        {badge(has_ha_token if smarthome_provider == "homeassistant" else has_tuya_local_key)}
      </div>
      <div class="field">
        <span class="field-label">Provider</span>
        <div class="chips" role="group" aria-label="Smart home provider">
          {chip("smarthome", "homeassistant", "Home Assistant", smarthome_provider)}
          {chip("smarthome", "tuya_ir", "Tuya Wi-Fi IR (LAN)", smarthome_provider)}
        </div>
        <input id="smarthome_provider" type="hidden" value="{smarthome_provider}">
      </div>

      <div id="sh-pane-homeassistant" class="pane">
        <div class="field">
          <label for="ha_url">Home Assistant URL</label>
          <input id="ha_url" value="{ha_url}" placeholder="http://homeassistant.local:8123">
        </div>
        <div class="field">
          <label for="ha_token">Long-lived access token {badge(has_ha_token)}</label>
          <input id="ha_token" type="password" placeholder="Leave blank to keep existing">
        </div>
      </div>

      <div id="sh-pane-tuya_ir" class="pane">
        <p class="hint">
          Works offline over Wi-Fi using tinytuya. Save Device ID and local key first, then learn buttons from your physical remote below.
        </p>
        <div class="field">
          <label for="tuya_device_id">Tuya device ID</label>
          <input id="tuya_device_id" value="{tuya_device_id}" placeholder="bf...">
        </div>
        <div class="field">
          <label for="tuya_local_key">Tuya local key {badge(has_tuya_local_key)}</label>
          <input id="tuya_local_key" type="password" placeholder="16-char local key (leave blank to keep)">
          <label class="switch-row subtle" for="clear_tuya_local_key">
            <span>Clear saved Tuya local key</span>
            <input id="clear_tuya_local_key" type="checkbox" role="switch" class="md3-switch">
          </label>
        </div>
        <div class="field">
          <label for="tuya_ip">Blaster IP address</label>
          <input id="tuya_ip" value="{tuya_ip}" placeholder="Auto or 192.168.1.50">
        </div>
        <div class="field">
          <label for="tuya_version">Protocol version</label>
          <input id="tuya_version" value="{html.escape(tuya_version, quote=True)}" placeholder="3.3">
        </div>
        <hr class="divider">
        <div class="field">
          <label for="ir_dev_name">Learn remote button</label>
          <input id="ir_dev_name" placeholder="Device name (e.g. Bedroom AC, Living Room TV)">
        </div>
        <div class="select-row">
          <select id="ir_dev_type" aria-label="IR device type">
            <option value="climate">Air conditioner</option>
            <option value="media_player">TV</option>
            <option value="fan">Fan</option>
            <option value="light">Light</option>
            <option value="switch">Switch</option>
          </select>
          <select id="ir_dev_room" aria-label="IR room">
            <option value="living_room">Living room</option>
            <option value="bedroom">Bedroom</option>
            <option value="kitchen">Kitchen</option>
          </select>
          <select id="ir_dev_action" aria-label="IR action">
            <option value="on">Power on</option>
            <option value="off">Power off</option>
            <option value="toggle">Power toggle</option>
          </select>
        </div>
        <button type="button" id="btn-ir-learn" class="btn btn-tonal" onclick="learnTuyaIr()">
          Learn from remote (15s)
        </button>
        <div id="tuya_ir_list" style="margin-top:12px;"></div>
      </div>
    </section>

    <section class="section" aria-labelledby="sec-spotify">
      <div class="section-head">
        <h2 id="sec-spotify" class="section-title">Spotify Soloist</h2>
        {badge(has_soloist_key, "soloist-badge")}
      </div>
      <p class="hint">
        Open the Spotify Soloist dashboard on your phone, generate a
        <code>spak_...</code> key, then paste it below:
      </p>
      <div class="field">
        <label for="spotify_soloist_api_key">Soloist API key</label>
        <input id="spotify_soloist_api_key" type="password" placeholder="spak_... (leave blank to keep existing)">
      </div>
      <div class="btn-stack">
        <a class="btn btn-spotify" href="https://developer.spotify.com/dashboard/soloist" target="_blank" rel="noopener">
          Open Spotify Soloist dashboard
        </a>
        <button type="button" id="btn-save-soloist" class="btn btn-tonal" onclick="saveSoloistKey(this)">
          Save Soloist key
        </button>
      </div>
    </section>

    <section class="section" aria-labelledby="sec-webhost">
      <div class="section-head"><h2 id="sec-webhost" class="section-title">Web hosting</h2></div>
      <div class="field">
        <label class="switch-row" for="webhost_enabled">
          <span>Enable static web server</span>
          <input id="webhost_enabled" type="checkbox" role="switch" class="md3-switch" {"checked" if snapshot.get("webhost_enabled") else ""}>
        </label>
      </div>
      <div class="field">
        <label for="webhost_port">Port</label>
        <input id="webhost_port" type="number" value="{int(snapshot.get("webhost_port") or 8080)}">
      </div>
      <div class="field">
        <label class="switch-row" for="webhost_sftp_enabled">
          <span>Enable SFTP deploy (chrooted webhost user)</span>
          <input id="webhost_sftp_enabled" type="checkbox" role="switch" class="md3-switch" {"checked" if snapshot.get("webhost_sftp_enabled") else ""}>
        </label>
      </div>
      <div class="field">
        <label class="switch-row" for="webhost_developer_ssh_enabled">
          <span>Enable Developer SSH (victoria shell)</span>
          <input id="webhost_developer_ssh_enabled" type="checkbox" role="switch" class="md3-switch" {"checked" if snapshot.get("webhost_developer_ssh_enabled") else ""}>
        </label>
      </div>
      <div class="field">
        <label for="webhost_ssh_public_key">SSH public key {badge(bool(snapshot.get("has_webhost_ssh_public_key")))}</label>
        <input id="webhost_ssh_public_key" type="text" placeholder="ssh-ed25519 AAAA... (leave blank to keep existing)">
      </div>
    </section>

    <button id="btn-save-all" type="submit" class="btn btn-primary">Save changes</button>
  </form>
  </main>
</div>
<div id="toast" class="toast" role="status" aria-live="polite"></div>

<script>
{_PORTAL_THEME_JS}
function showToast(msg) {{
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.style.display = 'block';
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => el.style.display = 'none', 3500);
}}

function selectChip(group, val) {{
  document.querySelectorAll('.chip[data-group="' + group + '"]').forEach(c => {{
    const active = c.dataset.val === val;
    c.classList.toggle('active', active);
    c.setAttribute('aria-pressed', active ? 'true' : 'false');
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
    box.innerHTML = '<p class="hint">No learned IR devices yet. Enter a name above and tap Learn from Remote.</p>';
    return;
  }}
  box.innerHTML = _tuyaDevices.map(d => {{
    const actions = (d.actions || []).join(', ');
    const id = escPortalHtml(d.id);
    return '<div class="ir-item">'
      + '<div><div class="ir-name">' + escPortalHtml(d.name) + '</div>'
      + '<div class="hint">' + escPortalHtml(d.device_type) + ' · ' + escPortalHtml(d.room) + ' · [' + escPortalHtml(actions) + ']</div></div>'
      + '<div class="ir-actions">'
      + '<button type="button" class="chip compact" onclick="testTuyaIr(\\'' + id + '\\',\\'on\\')">On</button>'
      + '<button type="button" class="chip compact" onclick="testTuyaIr(\\'' + id + '\\',\\'off\\')">Off</button>'
      + '<button type="button" class="chip compact" onclick="deleteTuyaIr(\\'' + id + '\\')">Del</button>'
      + '</div></div>';
  }}).join('');
}}
renderTuyaIrList();

async function learnTuyaIr() {{
  const btn = document.getElementById('btn-ir-learn');
  const name = document.getElementById('ir_dev_name').value.trim();
  if (!name) {{ showToast('Enter a device name first.'); return; }}
  btn.disabled = true;
  btn.textContent = 'Point remote at blaster and press button...';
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
    showToast(data.message || (data.ok ? 'IR button saved.' : 'Learn failed'));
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
    showToast(data.message || (data.ok ? 'Sent.' : 'Failed'));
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
    showToast(data.message || (data.ok ? 'Deleted.' : 'Failed'));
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

async function saveSoloistKey(btn) {{
  const key = document.getElementById('spotify_soloist_api_key').value.trim();
  if (!key) {{
    showToast('Paste your spak_... Soloist API key first.');
    return;
  }}
  const orig = btn ? btn.textContent : '';
  if (btn) {{ btn.disabled = true; btn.textContent = 'Saving...'; }}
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
        el.textContent = 'Configured';
      }});
    }}
    showToast(data.message || (data.ok ? 'Spotify configured.' : 'Save failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }} finally {{
    if (btn) {{ btn.disabled = false; btn.textContent = orig; }}
  }}
}}

async function saveAll(ev) {{
  ev.preventDefault();
  const btn = document.getElementById('btn-save-all');
  const orig = btn ? btn.textContent : '';
  if (btn) {{ btn.disabled = true; btn.textContent = 'Saving...'; }}
  try {{
    const res = await fetch('/api/save', {{
      method: 'POST',
      headers: {{'Content-Type': 'application/json'}},
      body: JSON.stringify(collectPayload())
    }});
    const data = await res.json();
    showToast(data.message || (data.ok ? 'Saved.' : 'Save failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }} finally {{
    if (btn) {{ btn.disabled = false; btn.textContent = orig; }}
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
        "<span class='badge ok'>Configured</span>"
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
</style>
</head>
<body>
<div class="wrap">
  <header class="app-bar">
    <div class="brand">
      <div class="brand-mark" aria-hidden="true">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
          <circle cx="12" cy="12" r="9"/>
          <path d="M3 12h18"/>
          <path d="M12 3a14 14 0 0 1 0 18"/>
          <path d="M12 3a14 14 0 0 0 0 18"/>
        </svg>
      </div>
      <div>
        <h1>Web hosting</h1>
        <p class="sub">Static site root: <code>/srv/victoria/www/html</code></p>
      </div>
    </div>
    {_PORTAL_THEME_TOGGLE_BTN}
  </header>

  <main>
  <form onsubmit="return saveWebhost(event)">
    <section class="section" aria-labelledby="wh-sec-title">
      <div class="section-head">
        <h2 id="wh-sec-title" class="section-title">Server</h2>
      </div>
      <p class="hint">LAN address: <code>http://{lan_ip}:{port}</code></p>
      <div class="field">
        <label class="switch-row" for="webhost_enabled">
          <span>Enable static web server</span>
          <input id="webhost_enabled" type="checkbox" role="switch" class="md3-switch" {"checked" if enabled else ""}>
        </label>
      </div>
      <div class="field">
        <label for="webhost_port">Port</label>
        <input id="webhost_port" type="number" value="{port}">
      </div>
      <div class="field">
        <label class="switch-row" for="webhost_sftp_enabled">
          <span>SFTP deploy (<code>sftp webhost@{lan_ip}:/html</code>)</span>
          <input id="webhost_sftp_enabled" type="checkbox" role="switch" class="md3-switch" {"checked" if sftp_enabled else ""}>
        </label>
      </div>
      <div class="field">
        <label class="switch-row" for="webhost_developer_ssh_enabled">
          <span>Developer SSH (<code>ssh victoria@{lan_ip}</code>)</span>
          <input id="webhost_developer_ssh_enabled" type="checkbox" role="switch" class="md3-switch" {"checked" if dev_ssh_enabled else ""}>
        </label>
      </div>
      <div class="field">
        <label for="webhost_ssh_public_key">SSH public key {badge}</label>
        <input id="webhost_ssh_public_key" type="text" placeholder="ssh-ed25519 AAAA... (leave blank to keep existing)">
      </div>
    </section>
    <button id="btn-save-webhost" type="submit" class="btn btn-primary">Save changes</button>
  </form>
  </main>
</div>
<div id="toast" class="toast" role="status" aria-live="polite"></div>
<script>
{_PORTAL_THEME_JS}
function showToast(msg) {{
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.style.display = 'block';
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => {{ el.style.display = 'none'; }}, 3000);
}}
async function saveWebhost(ev) {{
  ev.preventDefault();
  const btn = document.getElementById('btn-save-webhost');
  const orig = btn ? btn.textContent : '';
  if (btn) {{ btn.disabled = true; btn.textContent = 'Saving...'; }}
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
    showToast(data.message || (data.ok ? 'Saved.' : 'Save failed'));
  }} catch (e) {{
    showToast('Connection error: ' + e);
  }} finally {{
    if (btn) {{ btn.disabled = false; btn.textContent = orig; }}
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
