#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""
Standalone Web GUI Demo Server for Daqiao Smart Assistant.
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

from daqiao_brain.cli import build_engine
from daqiao_brain.config import AppConfig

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
  <title>Daqiao Assistant - OLED Preview</title>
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

    /* Hardware Chassis with Visible RGBY Halo */
    .chassis {
      position: relative;
      width: 480px;
      height: 480px;
      display: flex;
      align-items: center;
      justify-content: center;
      margin-bottom: 24px;
    }

    .glow-ring {
      position: absolute;
      inset: -8px;
      border-radius: 52px;
      background: conic-gradient(
        from 0deg,
        #4285F4 0deg,
        #EA4335 90deg,
        #FBBC05 180deg,
        #34A853 270deg,
        #4285F4 360deg
      );
      filter: blur(14px);
      opacity: 0.9;
      animation: rotate-glow 4s linear infinite;
      z-index: 1;
      pointer-events: none;
      transition: filter 0.3s ease, opacity 0.3s ease;
    }

    .glow-ring.listening {
      opacity: 1;
      filter: blur(22px);
      animation-duration: 1.8s;
    }

    .glow-ring.speaking {
      opacity: 1;
      filter: blur(18px);
      animation-duration: 2.6s;
    }

    @keyframes rotate-glow {
      from { transform: rotate(0deg); }
      to { transform: rotate(360deg); }
    }

    .screen {
      position: relative;
      z-index: 2;
      width: 480px;
      height: 480px;
      background: var(--bg);
      border: 1px solid #262626;
      border-radius: 44px;
      overflow: hidden;
      display: flex;
      flex-direction: column;
      padding: 24px;
      box-shadow: inset 0 0 20px rgba(0, 0, 0, 0.8);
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

    /* Tab 1: Smart Home Devices (No Icons, Pure Industrial) */
    .devices-header {
      font-size: 11px;
      font-weight: 700;
      color: var(--text-muted);
      letter-spacing: 1px;
      margin-bottom: 10px;
    }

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

    /* Tab 2: Spotify (No Icons, Pure Industrial) */
    .spotify-view {
      align-items: center;
      justify-content: center;
      text-align: center;
    }

    .vinyl-disc {
      width: 110px;
      height: 110px;
      border-radius: 50%;
      background: radial-gradient(circle, var(--spotify-green) 16%, #181818 18%, #262626 65%, #0f0f0f 100%);
      display: flex;
      align-items: center;
      justify-content: center;
      margin-bottom: 16px;
      box-shadow: 0 8px 24px rgba(0, 0, 0, 0.8);
      animation: spin-vinyl 10s linear infinite;
      animation-play-state: paused;
    }

    .vinyl-disc.playing {
      animation-play-state: running;
      box-shadow: 0 8px 28px rgba(29, 185, 84, 0.35);
    }

    @keyframes spin-vinyl {
      from { transform: rotate(0deg); }
      to { transform: rotate(360deg); }
    }

    .vinyl-center {
      width: 26px;
      height: 26px;
      background: #000;
      border-radius: 50%;
      border: 2px solid rgba(255, 255, 255, 0.3);
    }

    .track-title {
      font-size: 16px;
      font-weight: 600;
      margin-bottom: 4px;
    }

    .track-artist {
      font-size: 12px;
      color: var(--text-muted);
      margin-bottom: 16px;
    }

    .media-controls {
      display: flex;
      align-items: center;
      gap: 12px;
      margin-top: 6px;
    }

    .btn-ctrl {
      background: rgba(255, 255, 255, 0.08);
      border: 1px solid #333333;
      color: #ffffff;
      padding: 8px 14px;
      border-radius: 12px;
      font-size: 11px;
      font-weight: 700;
      letter-spacing: 0.8px;
      cursor: pointer;
      transition: all 0.2s;
    }

    .btn-ctrl:hover {
      background: rgba(255, 255, 255, 0.16);
    }

    .btn-ctrl.btn-main {
      background: var(--spotify-green);
      color: #000000;
      border-color: var(--spotify-green);
      padding: 10px 20px;
      font-size: 12px;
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

  <!-- Chassis with Visible Glowing Halo -->
  <div class="chassis">
    <div class="glow-ring" id="glow"></div>
    <div class="screen" id="screen">

      <!-- Top Bar -->
      <div class="top-bar">
        <div class="status-badge">
          <div class="status-dot"></div>
          <span id="conn-text">ONLINE</span>
        </div>
        <div class="nav-tabs">
          <button class="tab-btn active" onclick="switchTab(0)">Voice</button>
          <button class="tab-btn" onclick="switchTab(1)">Home</button>
          <button class="tab-btn" onclick="switchTab(2)">Spotify</button>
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
        <div class="query-text" id="query-disp">"Xin chào, tôi là trợ lý ảo Daqiao."</div>
        <div class="response-text" id="resp-disp">Daqiao Assistant sẵn sàng hỗ trợ.</div>
      </div>

      <!-- Tab 1: Smart Home Dashboard -->
      <div class="view-container" id="tab-1">
        <div class="devices-header">SMART HOME DEVICES</div>
        <div class="devices-grid" id="devices-list"></div>
      </div>

      <!-- Tab 2: Spotify Player -->
      <div class="view-container spotify-view" id="tab-2">
        <div class="vinyl-disc" id="vinyl">
          <div class="vinyl-center"></div>
        </div>
        <div class="track-title" id="track-title">CHƯA CẤU HÌNH</div>
        <div class="track-artist" id="track-artist">Thêm Client ID & Secret trong daqiao.toml</div>
        <div class="media-controls">
          <button class="btn-ctrl" onclick="mediaAction('prev')">PREV</button>
          <button class="btn-ctrl btn-main" id="play-btn" onclick="mediaAction('toggle')">PLAY</button>
          <button class="btn-ctrl" onclick="mediaAction('next')">NEXT</button>
        </div>
      </div>

    </div>
  </div>

  <!-- Interactive Console (No Emojis) -->
  <div class="interaction-panel">
    <div class="input-row">
      <input type="text" id="query-input" placeholder="Nhập câu lệnh voice..." onkeydown="if(event.key==='Enter') sendQuery()">
      <button class="send-btn" onclick="sendQuery()">GỬI</button>
    </div>
    <div class="quick-chips">
      <div class="chip" onclick="ask('Bật đèn phòng khách')">Bật đèn phòng khách</div>
      <div class="chip" onclick="ask('Tắt đèn phòng khách')">Tắt đèn phòng khách</div>
      <div class="chip" onclick="ask('Nhiệt độ hiện tại là bao nhiêu')">Nhiệt độ phòng</div>
      <div class="chip" onclick="ask('Phát nhạc lofi')">Phát nhạc lofi</div>
      <div class="chip" onclick="ask('Dừng phát nhạc')">Dừng phát nhạc</div>
      <div class="chip" onclick="ask('Chuyển bài tiếp theo')">Chuyển bài</div>
      <div class="chip" onclick="ask('Mấy giờ rồi')">Mấy giờ rồi</div>
      <div class="chip" onclick="ask('Bạn là ai')">Giới thiệu</div>
      <div class="chip" onclick="ask('Turn on living room light')">Turn on light</div>
    </div>
  </div>

  <script>
    let currentTab = 0;
    let isPlaying = false;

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
      const glow = document.getElementById('glow');
      glow.className = 'glow-ring listening';
      document.getElementById('query-disp').textContent = `"${q}"`;
      document.getElementById('resp-disp').textContent = 'Đang xử lý...';

      try {
        const res = await fetch('/api/query', {
          method: 'POST',
          headers: {'Content-Type': 'application/json'},
          body: JSON.stringify({query: q})
        });
        const data = await res.json();

        glow.className = 'glow-ring speaking';
        document.getElementById('resp-disp').textContent = data.response;

        if ('speechSynthesis' in window) {
          const utterance = new SpeechSynthesisUtterance(data.response);
          utterance.lang = data.language === 'en' ? 'en-US' : 'vi-VN';
          window.speechSynthesis.speak(utterance);
        }

        refreshState();

        setTimeout(() => {
          glow.className = 'glow-ring';
        }, 3500);
      } catch (err) {
        document.getElementById('resp-disp').textContent = 'Lỗi kết nối tới trợ lý ảo.';
        glow.className = 'glow-ring';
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

    async function mediaAction(act) {
      await fetch('/api/media/action', {
        method: 'POST',
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({action: act})
      });
      refreshState();
    }

    async function refreshState() {
      try {
        const res = await fetch('/api/state');
        const data = await res.json();

        const grid = document.getElementById('devices-list');
        grid.innerHTML = '';
        data.devices.forEach(dev => {
          const on = dev.state === 'on' || dev.state === 'unlocked';
          const card = document.createElement('div');
          card.className = `device-card ${on ? 'on' : ''}`;
          card.onclick = () => toggleDevice(dev.id);

          const typeName = (dev.device_type || 'device').replace('DeviceType.', '');
          const statusText = dev.device_type === 'sensor' ? (dev.state + '°C') : (on ? 'ON' : 'OFF');

          card.innerHTML = `
            <div class="dev-top">
              <span class="dev-type-badge">${typeName}</span>
              <span class="dev-pill">${statusText}</span>
            </div>
            <div>
              <div class="dev-name">${dev.name}</div>
              <div class="dev-detail">${dev.room || 'Default Room'}</div>
            </div>
          `;
          grid.appendChild(card);
        });

        const pb = data.playback;
        isPlaying = pb.is_playing;
        if (!pb.is_configured) {
          document.getElementById('track-title').textContent = 'CHƯA CẤU HÌNH';
          document.getElementById('track-artist').textContent = 'Thêm Client ID & Secret trong daqiao.toml';
          document.getElementById('play-btn').textContent = 'UNCONFIGURED';
          document.getElementById('play-btn').style.opacity = '0.5';
          document.getElementById('vinyl').className = 'vinyl-disc';
        } else {
          document.getElementById('track-title').textContent = pb.current_track ? pb.current_track.title : 'Chưa phát nhạc';
          document.getElementById('track-artist').textContent = pb.current_track ? pb.current_track.artist : 'Spotify';
          document.getElementById('play-btn').textContent = isPlaying ? 'PAUSE' : 'PLAY';
          document.getElementById('play-btn').style.opacity = '1';
          document.getElementById('vinyl').className = `vinyl-disc ${isPlaying ? 'playing' : ''}`;
        }
      } catch (e) {
        console.error(e);
      }
    }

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
        elif self.path == "/api/state":
            devices = [d.to_dict() for d in sh_manager.list_devices()]
            playback = sp_client.get_playback_state().to_dict()
            payload = {
                "devices": devices,
                "playback": playback,
            }
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(payload).encode("utf-8"))
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
        content_len = int(self.headers.get("Content-Length", 0))
        post_data = self.rfile.read(content_len)
        data = json.loads(post_data.decode("utf-8")) if post_data else {}

        if self.path == "/api/query":
            query = data.get("query", "")
            result = engine.process_query(query)
            is_en = any(
                w in query.lower() for w in ["what", "how", "time", "turn", "light"]
            )
            response = {
                "query": result.query,
                "response": result.response,
                "source": result.source,
                "latency_ms": result.latency_ms,
                "language": "en" if is_en else "vi",
            }
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(response).encode("utf-8"))

        elif self.path == "/api/device/toggle":
            dev_id = data.get("id")
            if dev_id:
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
    parser = argparse.ArgumentParser(description="Daqiao Web Demo Server")
    parser.add_argument("--host", default="0.0.0.0", help="Host address to bind")
    parser.add_argument(
        "--port",
        "-p",
        type=int,
        default=8080,
        help="Port to listen on (default: 8080)",
    )
    args, unknown = parser.parse_known_args()
    if unknown and unknown[0].isdigit():
        port = int(unknown[0])
    else:
        port = args.port
    start_server(host=args.host, port=port)
