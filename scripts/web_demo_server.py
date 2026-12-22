#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""
Standalone Web GUI Demo Server for Victoria Smart Assistant.
Provides a browser-based OLED interface accessible at http://localhost:8080
with live state sync to the Assistant Engine, Smart Home, and Spotify modules.
"""

import argparse
import http.server
import json
import os
import socketserver
import sys

# Ensure brain module is importable
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "brain"))

from victoria_brain.cli import build_engine
from victoria_brain.config import AppConfig
from victoria_brain.i18n import detect_language, get_i18n, t

# Load application configuration and build engine
config = AppConfig.find_and_load()
engine = build_engine(db_path=config.brain.db_path, config=config)
sh_manager = engine.smarthome_manager
sp_client = engine.spotify_client
db = engine.db

HTML_PAGE = """<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Victoria Assistant - OLED Preview</title>
  <style>
    :root {
      --bg: #000000;
      --card-bg: #121212;
      --card-border: #242424;
      --primary-blue: #4285F4;
      --primary-red: #EA4335;
      --primary-yellow: #FBBC05;
      --primary-green: #34A853;
      --spotify-green: #1DB954;
      --text-muted: rgba(255, 255, 255, 0.55);
    }

    * {
      box-sizing: border-box;
      margin: 0;
      padding: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
      -webkit-font-smoothing: antialiased;
    }

    body {
      background-color: #070707;
      color: #ffffff;
      min-height: 100vh;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      padding: 24px 16px;
    }

    /* Screen Wrapper with Edge Glow */
    .screen-wrapper {
      position: relative;
      width: 480px;
      height: 480px;
      margin-bottom: 24px;
    }

    .screen {
      position: relative;
      width: 480px;
      height: 480px;
      background: var(--bg);
      border: 1.5px solid #222222;
      border-radius: 44px;
      overflow: hidden;
      display: flex;
      flex-direction: column;
      padding: 24px;
      /* Edge Glow: clean perimeter glow hugging the edges of the OLED frame */
      box-shadow: 0 0 16px rgba(66, 133, 244, 0.22),
                  inset 0 0 16px rgba(66, 133, 244, 0.08);
      transition: box-shadow 0.3s ease, border-color 0.3s ease;
    }

    /* Edge Glow active states */
    .screen.listening {
      border-color: rgba(66, 133, 244, 0.7);
      box-shadow: 0 0 28px rgba(66, 133, 244, 0.55),
                  0 0 55px rgba(52, 168, 83, 0.25),
                  inset 0 0 24px rgba(66, 133, 244, 0.25);
    }

    .screen.speaking {
      border-color: rgba(52, 168, 83, 0.7);
      box-shadow: 0 0 28px rgba(52, 168, 83, 0.55),
                  0 0 55px rgba(251, 188, 5, 0.25),
                  inset 0 0 24px rgba(52, 168, 83, 0.2);
    }

    /* Ambient bottom edge lightbar */
    .edge-glow-bar {
      position: absolute;
      bottom: 0;
      left: 28px;
      right: 28px;
      height: 3px;
      border-radius: 3px 3px 0 0;
      background: linear-gradient(
        90deg,
        #4285F4 0%,
        #4285F4 25%,
        #EA4335 25%,
        #EA4335 50%,
        #FBBC05 50%,
        #FBBC05 75%,
        #34A853 75%,
        #34A853 100%
      );
      box-shadow: 0 -2px 14px rgba(66, 133, 244, 0.8),
                  0 -2px 20px rgba(52, 168, 83, 0.6);
      opacity: 0.8;
      transition: height 0.3s ease, opacity 0.3s ease, box-shadow 0.3s ease;
      z-index: 10;
      pointer-events: none;
    }

    .screen.listening .edge-glow-bar {
      height: 5px;
      opacity: 1;
      box-shadow: 0 -4px 24px rgba(66, 133, 244, 1),
                  0 -4px 32px rgba(234, 67, 53, 0.8),
                  0 -4px 32px rgba(52, 168, 83, 0.9);
    }

    .screen.speaking .edge-glow-bar {
      height: 4px;
      opacity: 0.95;
      box-shadow: 0 -3px 20px rgba(52, 168, 83, 0.9),
                  0 -3px 28px rgba(251, 188, 5, 0.8);
    }

    /* Top Bar */
    .top-bar {
      display: flex;
      justify-content: space-between;
      align-items: center;
      margin-bottom: 12px;
    }

    .status-badge {
      display: flex;
      align-items: center;
      gap: 6px;
      font-size: 11px;
      color: var(--text-muted);
      letter-spacing: 0.5px;
      font-weight: 600;
    }

    .status-dot {
      width: 7px;
      height: 7px;
      border-radius: 50%;
      background-color: var(--primary-green);
      box-shadow: 0 0 6px var(--primary-green);
    }

    .lang-selector {
      display: flex;
      gap: 3px;
      background: #141414;
      border: 1px solid #282828;
      border-radius: 12px;
      padding: 2px;
    }

    .lang-btn {
      background: transparent;
      border: none;
      color: var(--text-muted);
      cursor: pointer;
      padding: 3px 8px;
      border-radius: 9px;
      font-size: 10px;
      font-weight: 700;
      letter-spacing: 0.5px;
      transition: all 0.2s;
    }

    .lang-btn.active {
      color: #fff;
      background: rgba(255, 255, 255, 0.16);
    }

    .nav-tabs {
      display: flex;
      gap: 6px;
    }

    .tab-btn {
      background: transparent;
      border: 1px solid transparent;
      color: var(--text-muted);
      cursor: pointer;
      padding: 6px 12px;
      border-radius: 14px;
      font-size: 11px;
      font-weight: 600;
      letter-spacing: 0.5px;
      text-transform: uppercase;
      transition: all 0.2s;
    }

    .tab-btn.active {
      color: #fff;
      background: rgba(255, 255, 255, 0.1);
      border-color: #333;
    }

    /* Views */
    .view-container {
      flex: 1;
      display: none;
      flex-direction: column;
      overflow-y: auto;
    }

    .view-container.active {
      display: flex;
    }

    /* Tab 0: Assistant Core */
    .assistant-view {
      align-items: center;
      justify-content: center;
      text-align: center;
      padding: 20px 0;
    }

    .google-dots {
      display: flex;
      gap: 12px;
      margin-bottom: 24px;
      align-items: center;
    }

    .dot {
      width: 12px;
      height: 12px;
      border-radius: 50%;
      transition: all 0.3s cubic-bezier(0.175, 0.885, 0.32, 1.275);
    }

    .dot.blue { background-color: var(--primary-blue); }
    .dot.red { background-color: var(--primary-red); }
    .dot.yellow { background-color: var(--primary-yellow); }
    .dot.green { background-color: var(--primary-green); }

    .listening .dot {
      animation: pulse-dot 1.2s infinite ease-in-out;
    }
    .listening .dot:nth-child(1) { animation-delay: 0s; }
    .listening .dot:nth-child(2) { animation-delay: 0.15s; }
    .listening .dot:nth-child(3) { animation-delay: 0.3s; }
    .listening .dot:nth-child(4) { animation-delay: 0.45s; }

    @keyframes pulse-dot {
      0%, 100% { transform: scale(1); }
      50% { transform: scale(1.6); }
    }

    .query-text {
      color: rgba(255, 255, 255, 0.6);
      font-size: 13px;
      margin-bottom: 12px;
      max-width: 90%;
    }

    .response-text {
      color: #ffffff;
      font-size: 19px;
      font-weight: 500;
      line-height: 1.35;
      margin-bottom: 16px;
      max-width: 90%;
    }

    /* Tab 1: Smart Home Devices */
    .devices-grid {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 10px;
      padding: 2px 0;
    }

    .device-card {
      background: var(--card-bg);
      border: 1px solid var(--card-border);
      border-radius: 16px;
      padding: 12px 14px;
      cursor: pointer;
      display: flex;
      flex-direction: column;
      justify-content: space-between;
      height: 94px;
      transition: all 0.15s ease;
    }

    .device-card.on {
      border-color: #3b82f6;
      background: rgba(59, 130, 246, 0.12);
    }

    .dev-top {
      display: flex;
      justify-content: space-between;
      align-items: center;
    }

    .dev-type-badge {
      font-size: 10px;
      font-weight: 700;
      color: #888888;
      letter-spacing: 0.8px;
      text-transform: uppercase;
    }

    .dev-pill {
      font-size: 10px;
      font-weight: 700;
      padding: 2px 8px;
      border-radius: 10px;
      letter-spacing: 0.5px;
      background: #1e1e1e;
      color: #777777;
      border: 1px solid #333333;
    }

    .device-card.on .dev-pill {
      background: #143320;
      color: #4ade80;
      border-color: #22c55e;
    }

    .dev-name {
      font-size: 13px;
      font-weight: 600;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }

    .dev-detail {
      font-size: 11px;
      color: var(--text-muted);
      margin-top: 2px;
    }

    /* Unconfigured Card Alert */
    .unconfigured-card {
      background: #101010;
      border: 1px dashed #333333;
      border-radius: 18px;
      padding: 28px 20px;
      text-align: center;
      margin-top: 24px;
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 10px;
    }

    .unconf-title {
      font-size: 13px;
      font-weight: 700;
      color: #EA4335;
      letter-spacing: 0.8px;
    }

    .unconf-desc {
      font-size: 12px;
      color: var(--text-muted);
      line-height: 1.5;
      max-width: 320px;
    }

    .unconf-code {
      font-family: monospace;
      font-size: 11px;
      background: #181818;
      border: 1px solid #282828;
      padding: 5px 12px;
      border-radius: 8px;
      color: #aaa;
      margin-top: 4px;
    }

    /* Tab 2: Spotify */
    .spotify-view {
      align-items: center;
      justify-content: center;
      text-align: center;
    }

    /* Bottom Input Console */
    .interaction-panel {
      width: 480px;
      display: flex;
      flex-direction: column;
      gap: 8px;
    }

    .input-row {
      display: flex;
      gap: 8px;
    }

    input[type="text"] {
      flex: 1;
      background: #121212;
      border: 1px solid #282828;
      border-radius: 12px;
      padding: 12px 14px;
      color: #fff;
      font-size: 13px;
      outline: none;
    }

    input[type="text"]:focus {
      border-color: var(--primary-blue);
    }

    .send-btn {
      background: var(--primary-blue);
      color: #fff;
      border: none;
      border-radius: 12px;
      padding: 0 18px;
      font-weight: 600;
      font-size: 12px;
      letter-spacing: 0.5px;
      cursor: pointer;
    }

    .quick-chips {
      display: flex;
      flex-wrap: wrap;
      gap: 6px;
    }

    .chip {
      background: #141414;
      border: 1px solid #282828;
      border-radius: 12px;
      color: rgba(255, 255, 255, 0.7);
      padding: 6px 10px;
      font-size: 11px;
      cursor: pointer;
      transition: all 0.15s;
    }

    .chip:hover {
      background: #202020;
      color: #fff;
      border-color: #444;
    }
  </style>
</head>
<body>

  <!-- Screen Frame with Authentic Edge Glow -->
  <div class="screen-wrapper">
    <div class="screen" id="screen">
      <div class="edge-glow-bar"></div>

      <!-- Top Bar -->
      <div class="top-bar">
        <div class="status-badge">
          <div class="status-dot"></div>
          <span id="conn-text">ONLINE</span>
        </div>
        <div class="lang-selector">
          <button class="lang-btn active" id="btn-lang-vi" onclick="setLanguage('vi')">VI</button>
          <button class="lang-btn" id="btn-lang-en" onclick="setLanguage('en')">EN</button>
          <button class="lang-btn" id="btn-lang-ja" onclick="setLanguage('ja')">JA</button>
        </div>
        <div class="nav-tabs">
          <button class="tab-btn active" id="tab-nav-0" onclick="switchTab(0)">Voice</button>
          <button class="tab-btn" id="tab-nav-1" onclick="switchTab(1)">Home</button>
          <button class="tab-btn" id="tab-nav-2" onclick="switchTab(2)">Spotify</button>
        </div>
      </div>

      <!-- Tab 0: Voice Assistant -->
      <div class="view-container active assistant-view" id="tab-0">
        <div class="google-dots">
          <div class="dot blue"></div>
          <div class="dot red"></div>
          <div class="dot yellow"></div>
          <div class="dot green"></div>
        </div>
        <div class="query-text" id="query-disp">"Xin chào, tôi là trợ lý ảo Victoria."</div>
        <div class="response-text" id="resp-disp">Victoria Assistant sẵn sàng hỗ trợ.</div>
      </div>

      <!-- Tab 1: Smart Home Dashboard -->
      <div class="view-container" id="tab-1">
        <div class="devices-grid" id="devices-list"></div>
      </div>

      <!-- Tab 2: Spotify Player -->
      <div class="view-container spotify-view" id="tab-2">
        <div id="spotify-container" style="width: 100%;"></div>
      </div>

    </div>
  </div>

  <!-- Interactive Console -->
  <div class="interaction-panel">
    <div class="input-row">
      <input type="text" id="query-input" placeholder="Nhập câu lệnh voice..." onkeydown="if(event.key==='Enter') sendQuery()">
      <button class="send-btn" id="send-btn" onclick="sendQuery()">GỬI</button>
    </div>
    <div class="quick-chips" id="quick-chips"></div>
  </div>

  <script>
    let currentTab = 0;
    let currentLang = 'vi';

    const CHIPS_BY_LANG = {
      vi: [
        { label: "Bật đèn phòng khách", query: "Bật đèn phòng khách" },
        { label: "Tắt đèn phòng khách", query: "Tắt đèn phòng khách" },
        { label: "Nhiệt độ phòng", query: "Nhiệt độ hiện tại là bao nhiêu" },
        { label: "Phát nhạc lofi", query: "Phát nhạc lofi" },
        { label: "Mấy giờ rồi", query: "Mấy giờ rồi" },
        { label: "Giới thiệu", query: "Bạn là ai" }
      ],
      en: [
        { label: "Turn on light", query: "Turn on the living room light" },
        { label: "Turn off light", query: "Turn off the living room light" },
        { label: "Room temperature", query: "What is the room temperature?" },
        { label: "Play music", query: "Play jazz music" },
        { label: "What time is it", query: "What time is it?" },
        { label: "Introduce yourself", query: "Who are you?" }
      ],
      ja: [
        { label: "電気をつけて", query: "リビングの電気をつけて" },
        { label: "電気を消して", query: "リビングの電気を消して" },
        { label: "部屋の温度", query: "現在の部屋の温度は何度ですか" },
        { label: "音楽を再生", query: "音楽を再生して" },
        { label: "今何時", query: "今何時ですか" },
        { label: "自己紹介", query: "あなたは誰ですか" }
      ]
    };

    function renderChips() {
      const container = document.getElementById('quick-chips');
      container.innerHTML = '';
      const chips = CHIPS_BY_LANG[currentLang] || CHIPS_BY_LANG.en;
      chips.forEach(c => {
        const div = document.createElement('div');
        div.className = 'chip';
        div.textContent = c.label;
        div.onclick = () => ask(c.query);
        container.appendChild(div);
      });
    }

    async function setLanguage(lang) {
      currentLang = lang;
      document.querySelectorAll('.lang-btn').forEach(btn => {
        btn.classList.toggle('active', btn.id === `btn-lang-${lang}`);
      });
      renderChips();
      try {
        await fetch('/api/settings/language', {
          method: 'POST',
          headers: {'Content-Type': 'application/json'},
          body: JSON.stringify({language: lang})
        });
      } catch (e) {
        console.error(e);
      }
      refreshState();
    }

    function switchTab(index) {
      currentTab = index;
      document.querySelectorAll('.tab-btn').forEach((btn, i) => {
        btn.classList.toggle('active', i === index);
      });
      document.querySelectorAll('.view-container').forEach((view, i) => {
        view.classList.toggle('active', i === index);
      });
    }

    function ask(text) {
      document.getElementById('query-input').value = text;
      sendQuery();
    }

    async function sendQuery() {
      const input = document.getElementById('query-input');
      const q = input.value.trim();
      if (!q) return;

      switchTab(0);
      const scr = document.getElementById('screen');
      scr.className = 'screen listening';
      document.getElementById('query-disp').textContent = `"${q}"`;
      document.getElementById('resp-disp').textContent = '...';

      try {
        const res = await fetch('/api/query', {
          method: 'POST',
          headers: {'Content-Type': 'application/json'},
          body: JSON.stringify({query: q, language: currentLang})
        });
        const data = await res.json();

        scr.className = 'screen speaking';
        document.getElementById('resp-disp').textContent = data.response;

        if ('speechSynthesis' in window) {
          const utterance = new SpeechSynthesisUtterance(data.response);
          const langMap = { vi: 'vi-VN', en: 'en-US', ja: 'ja-JP' };
          utterance.lang = langMap[data.language || currentLang] || 'vi-VN';
          window.speechSynthesis.speak(utterance);
        }

        refreshState();

        setTimeout(() => {
          scr.className = 'screen';
        }, 3500);
      } catch (err) {
        const errMap = {
          vi: 'Lỗi kết nối tới trợ lý ảo.',
          en: 'Failed to connect to assistant engine.',
          ja: 'アシスタントへの接続に失敗しました。'
        };
        document.getElementById('resp-disp').textContent = errMap[currentLang] || errMap.en;
        scr.className = 'screen';
      }
      input.value = '';
    }

    async function toggleDevice(id) {
      await fetch('/api/device/toggle', {
        method: 'POST',
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({id: id})
      });
      refreshState();
    }

    async function refreshState() {
      try {
        const res = await fetch('/api/state');
        const data = await res.json();

        if (data.language && data.language !== currentLang) {
          currentLang = data.language;
          document.querySelectorAll('.lang-btn').forEach(btn => {
            btn.classList.toggle('active', btn.id === `btn-lang-${currentLang}`);
          });
          renderChips();
        }

        const i18n = data.i18n || {};
        if (i18n.tab_assistant) document.getElementById('tab-nav-0').textContent = i18n.tab_assistant;
        if (i18n.tab_home) document.getElementById('tab-nav-1').textContent = i18n.tab_home;
        if (i18n.tab_spotify) document.getElementById('tab-nav-2').textContent = i18n.tab_spotify;
        if (i18n.status_ready) document.getElementById('conn-text').textContent = i18n.status_ready;
        if (i18n.hint_prompt) document.getElementById('query-input').placeholder = i18n.hint_prompt;
        if (i18n.btn_send) document.getElementById('send-btn').textContent = i18n.btn_send;

        const escHtml = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

        // 1. Render Smart Home
        const grid = document.getElementById('devices-list');
        grid.innerHTML = '';
        if (!data.smarthome_configured || !data.devices || data.devices.length === 0) {
          grid.innerHTML = `
            <div class="unconfigured-card" style="grid-column: 1 / -1;">
              <div class="unconf-title">${i18n.smarthome_unconfigured_title || 'SMART HOME NOT CONFIGURED'}</div>
              <div class="unconf-desc">${i18n.smarthome_unconfigured_desc || 'Home Assistant or MQTT is not connected. Configure credentials in victoria.toml to sync and control devices.'}</div>
              <div class="unconf-code">[smarthome] provider = "homeassistant"</div>
            </div>
          `;
        } else {
          data.devices.forEach(dev => {
            const on = dev.state === 'on' || dev.state === 'unlocked';
            const card = document.createElement('div');
            card.className = `device-card ${on ? 'on' : ''}`;
            card.onclick = () => toggleDevice(dev.id);

            const typeName = escHtml((dev.device_type || 'device').replace('DeviceType.', ''));
            const statusText = escHtml(dev.device_type === 'sensor' ? (dev.state + '°C') : (on ? 'ON' : 'OFF'));

            card.innerHTML = `
              <div class="dev-top">
                <span class="dev-type-badge">${typeName}</span>
                <span class="dev-pill">${statusText}</span>
              </div>
              <div>
                <div class="dev-name">${escHtml(dev.name)}</div>
                <div class="dev-detail">${escHtml(dev.room || 'Default Room')}</div>
              </div>
            `;
            grid.appendChild(card);
          });
        }

        // 2. Render Spotify
        const spCont = document.getElementById('spotify-container');
        const pb = data.playback;
        if (!pb.is_configured) {
          spCont.innerHTML = `
            <div class="unconfigured-card">
              <div class="unconf-title">${i18n.spotify_unconfigured_title || 'SPOTIFY NOT CONFIGURED'}</div>
              <div class="unconf-desc">${i18n.spotify_unconfigured_desc || 'Spotify credentials not set. Please add client_id and client_secret to victoria.toml to play music.'}</div>
              <div class="unconf-code">[spotify] client_id = "..."</div>
            </div>
          `;
        } else {
          spCont.innerHTML = `
            <div style="font-size: 15px; font-weight: 600; margin-bottom: 4px;">${escHtml(pb.current_track ? pb.current_track.title : (i18n.no_music || 'No track playing'))}</div>
            <div style="font-size: 12px; color: var(--text-muted); margin-bottom: 16px;">${escHtml(pb.current_track ? pb.current_track.artist : 'Spotify')}</div>
          `;
        }
      } catch (e) {
        console.error(e);
      }
    }

    renderChips();
    refreshState();
  </script>
</body>
</html>
"""


class WebDemoHandler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path in ("/", "/index.html"):
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(HTML_PAGE.encode("utf-8"))
        elif self.path == "/api/settings/language":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            resp = {
                "language": get_i18n().default_language,
                "available": get_i18n().get_available_languages(),
            }
            self.wfile.write(json.dumps(resp).encode("utf-8"))
        elif self.path == "/api/state":
            devices = [d.to_dict() for d in sh_manager.list_devices()]
            playback = sp_client.get_playback_state().to_dict()
            playback.pop("access_token", None)
            cur_lang = get_i18n().default_language
            payload = {
                "language": cur_lang,
                "available_languages": get_i18n().get_available_languages(),
                "smarthome_configured": sh_manager.is_configured,
                "devices": devices,
                "playback": playback,
                "i18n": {
                    "tab_assistant": t("gui.tab_assistant", lang=cur_lang),
                    "tab_home": t("gui.tab_home", lang=cur_lang),
                    "tab_spotify": t("gui.tab_spotify", lang=cur_lang),
                    "status_ready": t("gui.status_ready", lang=cur_lang),
                    "status_listening": t("gui.status_listening", lang=cur_lang),
                    "status_speaking": t("gui.status_speaking", lang=cur_lang),
                    "hint_prompt": t("gui.hint_prompt", lang=cur_lang),
                    "btn_listen": t("gui.btn_listen", lang=cur_lang),
                    "btn_send": t("gui.btn_send", lang=cur_lang),
                    "smarthome_unconfigured_title": t(
                        "gui.smarthome_unconfigured_title", lang=cur_lang
                    ),
                    "smarthome_unconfigured_desc": t(
                        "gui.smarthome_unconfigured_desc", lang=cur_lang
                    ),
                    "spotify_unconfigured_title": t(
                        "gui.spotify_unconfigured_title", lang=cur_lang
                    ),
                    "spotify_unconfigured_desc": t(
                        "gui.spotify_unconfigured_desc", lang=cur_lang
                    ),
                    "no_music": t("gui.no_music", lang=cur_lang),
                },
            }
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(payload).encode("utf-8"))
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
        try:
            content_len = int(self.headers.get("Content-Length", 0))
        except ValueError:
            self.send_response(400)
            self.end_headers()
            return
        if content_len < 0 or content_len > 65536:
            self.send_response(413 if content_len > 65536 else 400)
            self.end_headers()
            return
        post_data = self.rfile.read(content_len) if content_len else b""
        try:
            data = json.loads(post_data.decode("utf-8")) if post_data else {}
        except (UnicodeDecodeError, json.JSONDecodeError):
            self.send_response(400)
            self.end_headers()
            return

        if self.path == "/api/query":
            query = data.get("query", "")
            req_lang = data.get("language") or get_i18n().default_language
            result = engine.process_query(query, context={"language": req_lang})
            det_lang = detect_language(query)
            effective_lang = req_lang or det_lang
            response = {
                "query": result.query,
                "response": result.response,
                "source": result.source,
                "latency_ms": result.latency_ms,
                "language": effective_lang,
            }
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(response).encode("utf-8"))

        elif self.path == "/api/settings/language":
            new_lang = data.get("language")
            if new_lang:
                get_i18n().set_default_language(new_lang)
                config.i18n.default_language = new_lang
                config.speech.language = new_lang
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(
                json.dumps(
                    {"status": "ok", "language": get_i18n().default_language}
                ).encode("utf-8")
            )

        elif self.path == "/api/device/toggle":
            dev_id = data.get("id")
            if dev_id and sh_manager.is_configured:
                dev = sh_manager.get_device(dev_id)
                if dev:
                    next_st = "off" if dev.state == "on" else "on"
                    sh_manager.client.set_state(dev_id, next_st)
                    dev.state = next_st
                    if db:
                        db.upsert_device(
                            device_id=dev.id,
                            name=dev.name,
                            device_type=str(dev.device_type),
                            state=next_st,
                            room=dev.room,
                            attributes=dev.attributes,
                        )
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"status": "ok"}')

        elif self.path == "/api/media/action":
            act = data.get("action")
            if sp_client.is_configured:
                if act == "toggle":
                    if sp_client.get_playback_state().is_playing:
                        sp_client.pause()
                    else:
                        sp_client.resume()
                elif act == "next":
                    sp_client.next_track()
                elif act == "prev":
                    sp_client.previous_track()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"status": "ok"}')

    def log_message(self, format, *args):
        pass


class ThreadingServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True


def start_server(host: str = "0.0.0.0", port: int = 8080):
    handler = WebDemoHandler
    with ThreadingServer((host, port), handler) as httpd:
        print(f"[INFO] Server listening on http://{host}:{port}/")
        httpd.serve_forever()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Victoria Web Demo Server")
    parser.add_argument("--host", default="0.0.0.0", help="Host address to bind")
    parser.add_argument(
        "--port",
        "-p",
        type=int,
        default=8080,
        help="Port to listen on (default: 8080)",
    )
    parser.add_argument(
        "--lang",
        "--language",
        dest="language",
        default=None,
        help="Initial language (vi, en, ja)",
    )
    args, unknown = parser.parse_known_args()
    if unknown and unknown[0].isdigit():
        port = int(unknown[0])
    else:
        port = args.port
    if args.language:
        get_i18n().set_default_language(args.language)
        config.i18n.default_language = args.language
        config.speech.language = args.language
    start_server(host=args.host, port=port)
