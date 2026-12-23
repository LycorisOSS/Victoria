<!--
SPDX-FileCopyrightText: LycorisOSS
SPDX-License-Identifier: Apache-2.0
-->

# Usage guide

## 1. Prerequisites

- Rust 1.75+ (`rustc` and `cargo`)
- Python 3.10+

## 2. Configuration (optional)

Copy the example configuration to customize audio devices, ports, or models:

```bash
cp victoria.example.toml victoria.toml
```

Both the daemon and the brain look for `victoria.toml` in:
1. `--config <path>`
2. `./victoria.toml`
3. `~/.config/victoria/victoria.toml`
4. `/etc/victoria/victoria.toml`
5. Built-in defaults (zero-config)

The GUI Setup screen (`8` or `W`) reads the current values from this file and
saves changes through the brain. Secret fields left blank keep their saved
values.

Gemini can use an API key or a Google OAuth device-flow client. Enter the OAuth
client ID and secret in Setup; the refresh token is stored under `[google]`.

## 3. Build and run the audio daemon (Rust)

Works natively on Linux and macOS:

```bash
cargo build --release
cargo run -p victoria-daemon -- --port 48123
```

## 4. Run the assistant brain (Python)

### Speech engines

The brain needs faster-whisper for speech-to-text and Piper for
text-to-speech. Without them the assistant answers on screen only, and the CLI
prints the missing piece at startup:

```
[ERROR] Speech-to-text is unavailable; install faster-whisper or bundle the offline models
```

Install the extras on a machine with network access:

```bash
pip install -e 'brain[speech]'
pip install piper-tts
```

Models are resolved from the bundle first (`/opt/victoria/models` for whisper,
`/opt/victoria/models/piper` for voices, then the matching `models/` directories
next to the repo) and downloaded to the Hugging Face cache only when nothing
local matches. `stt_model_path = "base"` in `[speech]` accepts any
faster-whisper size name or a local CTranslate2 directory. `tts_model_path`
accepts a voice alias such as `vi_VN-25hours_single-low` or a path to an ONNX
file beside its `.onnx.json` config.

`scripts/speech_bundle.sh` fetches the exact set the appliance image ships,
pinned by SHA-256:

```bash
scripts/speech_bundle.sh ~/.cache/victoria-build/speech vi
```

It writes `wheels-aarch64/`, `models/faster-whisper-tiny/`,
`models/faster-whisper-base/`, `models/piper/` (Vietnamese and English voices,
Japanese when the language is `ja`) and `bin/soloist`. Pass the directory to
the image builder with `--speech-bundle`; the build falls back to
`$VICTORIA_CACHE_DIR/speech`.

espeak-ng is the last-resort TTS engine and only needs `espeak-ng` on `PATH`
(`tts_engine = "espeak"`).

### Offline LLM

The brain accepts any OpenAI-compatible chat endpoint, so a local model keeps
general answers working without a cloud provider.

For a 4 GB Raspberry Pi 4B, use Qwen2.5-1.5B-Instruct at Q4_K_M: it leaves
memory for whisper, Piper, the GUI and soloist. `scripts/llm_bundle.sh`
builds an aarch64 llama.cpp server and downloads the model, whose checksum is
read from the Hugging Face API:

```bash
scripts/llm_bundle.sh ~/.cache/victoria-build/llm
```

Pass the directory to the image builder with `--llm-bundle`; the build falls
back to `$VICTORIA_CACHE_DIR/llm`. The image then starts
`victoria-llm.service` on port 11434 and sets `default_provider = "local"`.
Building the server requires `cmake`, `git`, `python3` and
`g++-aarch64-linux-gnu`; set `LLAMA_CPP_REF` to pin a release tag, or pass
`--server <path>` to use a prebuilt aarch64 binary instead.

To run the server manually for development:

```bash
llama-server -m qwen2.5-1.5b-instruct-q4_k_m.gguf \
    --host 127.0.0.1 --port 11434 \
    --ctx-size 2048 --threads 3 --n-predict 128
```

Ollama works too (`ollama pull qwen2.5:1.5b`); set `OLLAMA_KEEP_ALIVE=-1` so
the model stays resident. Then select **Ollama** in Setup, or configure it
directly:

```toml
[brain]
default_provider = "local"

[providers.ollama]
base_url = "http://127.0.0.1:11434/v1"
model = "qwen2.5:1.5b"
max_tokens = 128
```

`max_tokens` caps reply length; the built-in system prompt already asks for
short answers. Set `[brain].system_prompt` to override it. Keep one CPU core
free (`--threads 3`) and use a heatsink: sustained inference will otherwise
throttle the Pi. `llama-server` answers the same `/v1/chat/completions` API as
Ollama, so the `ollama` provider settings apply to both.

### Recommended setup

Install the brain package in editable mode:
```bash
pip install -e brain
```

Once installed, use the CLI directly:
- Interactive REPL:
  ```bash
  victoria-brain repl
  ```
- Connect to the daemon:
  ```bash
  victoria-brain connect --port 48123
  ```
- Test offline speech (faster-whisper & piper):
  ```bash
  victoria-brain voice --say "Xin chào, tôi là trợ lý ảo Victoria."
  victoria-brain voice --wav input.wav
  ```

### Alternative (without installing package)

```bash
PYTHONPATH=brain python3 -m victoria_brain.cli repl
```


## 5. Running tests

- Rust tests:
  ```bash
  cargo test
  ```

- Python tests:
  ```bash
  PYTHONPATH=brain python3 -m unittest discover -s brain/tests
  ```

## 6. Run the assistant GUI (Flutter)

The GUI provides an OLED dark interface with an animated 4-color glowing border.

The weather chip uses `[weather]` in `victoria.toml`: `latitude`, `longitude`, and
`units = "metric"` or `"imperial"`. Without real data the chip is hidden.

The idle screen uses `[display]`: `dim_after_seconds`, `blank_after_seconds`,
and `wake_on_voice`. Touch, key presses, and assistant activity wake the screen.
Set either timeout to 0 to disable that stage.

### Desktop debugging (Linux)

Run locally on your desktop machine:
```bash
cd gui
flutter run
```

Desktop simulation shortcuts:
- `1`: Simulate idle state
- `2`: Simulate listening state
- `3`: Simulate thinking state
- `4`: Simulate speaking state
- `5`: Navigate to Voice Assistant card
- `6`: Navigate to Smart Home Dashboard
- `7`: Navigate to Spotify Now Playing card
- `F`: Toggle Froggy ambient screen
- `M`: Toggle Spotify playback
- `D`: Toggle debug overlay panel
- `8` / `W`: Toggle Setup Wizard screen

### Embedded Linux / Raspberry Pi (flutter-pi)

Build the bundle and run directly on DRM/KMS:
```bash
cd gui
flutter build bundle
flutter-pi --release build/flutter_assets
```

## 7. Smart Home Integration

Victoria supports multi-language (Vietnamese & English) smart home voice commands:
- **Lights**: `"Bật đèn phòng khách"`, `"Turn off bedroom light"`
- **Climate / AC**: `"Bật điều hòa"`, `"Set AC to 24 degrees"`
- **Security**: `"Khóa cửa chính"`, `"Unlock front door"`
- **Sensors**: `"Nhiệt độ hiện tại là bao nhiêu"`, `"What is the temperature?"`

Configure in `victoria.toml` under `[smarthome]` with provider `"homeassistant"`. The MQTT provider is not implemented yet. Home Assistant device state changes are pushed live over the WebSocket API when the provider is configured.

The touch UI toggles the exact Home Assistant entity behind each tile. Lights
also have a brightness slider, available from the tune button or a long press.

## 8. Spotify Integration

Control music playback through voice:
- `"Phát nhạc lofi"` / `"Play jazz music"`
- `"Tạm dừng nhạc"` / `"Pause music"`
- `"Tiếp tục"` / `"Resume playback"`
- `"Chuyển bài"` / `"Skip song"`
- `"Đang phát bài gì"` / `"What song is playing?"`
- `"Âm lượng 80"` / `"Set volume to 80"`

For headless Spotify Connect streaming outputting to your connected speaker:
```bash
soloist --device-name "Victoria" --api-key "spak_your_key" \
    --ws 127.0.0.1:9455 --initial-volume 75
```

`systemd/soloist.service` runs this on the appliance (reading
`SOLOIST_API_KEY` from `/etc/default/soloist`) and advertises your device name
(default "Victoria") over Spotify Connect, so any phone on the same network can
pick it as the playback target while the GUI and brain control it via its local
WebSocket API.
The image ships the `soloist` binary from the speech bundle
(`https://soloist-builds.spotifycdn.com/soloist_release_arm64.tar.gz`); generate
your Soloist API key at `https://developer.spotify.com/dashboard/soloist`.

Playback control requires a user refresh token with the `user-read-playback-state`,
`user-modify-playback-state`, `user-library-read`, `user-library-modify`, and
`playlist-read-private` scopes. Client credentials alone cannot access user playback.

To sign in with PKCE:
1. Create an app in the Spotify Developer Dashboard and add the redirect URI from
   `[spotify].redirect_uri` (default `http://127.0.0.1:8888/callback`).
2. In Setup, enter the Client ID. The Client Secret is optional for PKCE.
3. Select **Sign in with Spotify**, open the displayed link on another device, and
   approve access.
4. Paste the full URL from the browser address bar into the callback field and
   select **Finish**. The refresh token is saved to `victoria.toml` automatically.

A refresh token obtained elsewhere can also be set manually in `[spotify]`.

## 9. Timers and alarms

Timers are handled locally without the LLM:

- `"Đặt hẹn giờ 10 phút"` / `"Set a timer for 10 minutes"`
- `"Còn bao lâu"` / `"How much time is left"`
- `"Danh sách hẹn giờ"` / `"List timers"`
- `"Hủy hẹn giờ"` / `"Cancel the timer"`

Timers are persisted in SQLite, survive brain restarts, and announce through TTS
when they fire. The Timer pill on the ambient screen opens a sheet with preset
durations and per-timer cancellation. Select **Stop** on the response screen to
end an announcement early.

## 10. Wake word

Wake word gating requires "Hey Victoria" before a spoken command is processed.
Configure it in `victoria.toml`:

```toml
[wake]
enabled = true
engine = "openwakeword"
model_path = "/var/lib/victoria/models/hey_victoria.onnx"
threshold = 0.5
phrase = "hey victoria"
```

Install the optional engine and its shared models:
```bash
pip install -e 'brain[wake]'
python -m openwakeword.utils.download_models
```

openWakeWord does not ship a "Hey Victoria" model. Train a custom model with the
official custom model notebook (https://github.com/dscripka/openWakeWord), then
point `model_path` at the resulting ONNX file. The wake engine only runs with
16 kHz audio.

Without a model, or with `engine = "phrase"`, the brain falls back to a
transcript phrase gate. It still requires the wake phrase and strips it before
processing the command, but it transcribes all detected speech instead of
running a low-power keyword spotter. Say the wake phrase and command in one
utterance in this mode. Non-matching utterances are discarded with
`utterance_rejected` and the UI returns to idle.

## 11. Modular Speaker & Audio Hardware Configuration

Victoria supports generic USB audio devices, conference speakerphones (eMeet Luna, Jabra Speak, Anker PowerConf), and Raspberry Pi microphone HATs (Seeed ReSpeaker):
1. Connect your audio device via USB or GPIO header.
2. Verify the card is detected:
   ```bash
   arecord -l
   aplay -l
   ```
3. Set `capture_device = "auto"` and `playback_device = "auto"` in `victoria.toml`. The daemon inspects `/proc/asound/cards` against priority hints (`device_hints = ["usb-audio", "usb", "respeaker", "seeed", "jabra", "emeet", "luna"]`) and binds the matching card as `plughw:<card>,0`. `plughw` lets ALSA resample and remix, so devices that only run at 48 kHz stereo (most USB speakerphones, including the eMeet Luna) work with the daemon's 16 kHz mono pipeline without extra configuration.

`victoria-audio-setup` runs at boot and writes `/etc/asound.conf` with a `dmix`
playback path and a `dsnoop` capture path. Every daemon, brain and soloist
process then shares the device as `default`, so speech and music can play at
the same time without a busy device. Auto mode prefers a single card with both
capture and playback (the USB speakerphone case); if none exists it pairs the
best capture card with the best playback card.

Split hardware is configured explicitly in `victoria.toml`:

```toml
[audio]
capture_device = "plughw:1,0"   # USB microphone
playback_device = "plughw:0,0"  # onboard 3.5 mm jack
```

Card names work too (`plughw:Luna,0`). The Pi 4B's 3.5 mm jack is output-only,
so a 3.5 mm headset needs a USB adapter that exposes microphone capture; a
separate USB microphone is the simpler option. `docs/asound.example.conf` is a
hand-written reference for the same routing.

The image also watches for sound-card add/remove events. After boot, a udev
rule starts `victoria-audio-hotplug.service`, which reruns the setup and
restarts `victoria-daemon` and `soloist`; the brain and GUI reconnect on their
own. To force a re-detect manually:

```bash
sudo victoria-audio-setup --force
sudo systemctl restart victoria-daemon victoria-brain soloist
```

At boot the script keeps the existing profile when no card is present; during
a hot-plug removal it deletes the generated profile so ALSA falls back to the
onboard output.

## 12. Performance Benchmarking

Run the end-to-end pipeline latency benchmark:
```bash
python3 scripts/benchmark_pipeline.py
```

## 13. Production systemd Deployment

To run Victoria automatically on Raspberry Pi boot:
```bash
sudo cp systemd/*.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now victoria-audio victoria-daemon victoria-brain victoria-gui soloist
```

The units start in dependency order: `victoria-audio.service` writes the ALSA
profile, `victoria-daemon.service` opens the microphone and speaker,
`victoria-brain.service` connects to the daemon socket, and `victoria-gui.service`
paints the framebuffer. `soloist.service` joins once ALSA is ready.
`victoria-llm.service` is enabled by the image builder when the LLM bundle is
present and stays on 127.0.0.1:11434. If you deploy the bundle outside the
image, enable that unit manually. `victoria-audio-hotplug.service` is started by
a udev rule when a sound card appears or disappears; do not enable it directly.

Check the speech stack after boot:

```bash
journalctl -u victoria-brain -b --no-pager | grep -E '\[INFO\]|\[ERROR\]'
```

A healthy start reports the STT engine, the TTS voice it resolved, and whether
the wake gate runs on openWakeWord or the phrase fallback.

### Building the appliance image

On a host with Docker or root access:

```bash
scripts/speech_bundle.sh ~/.cache/victoria-build/speech vi
scripts/llm_bundle.sh ~/.cache/victoria-build/llm
sudo ./scripts/build_image.sh \
    --flutter-assets gui/build/flutter_assets \
    --speech-bundle ~/.cache/victoria-build/speech \
    --llm-bundle ~/.cache/victoria-build/llm \
    --lang vi --wifi-ssid "MyNetwork" --wifi-pass "secret" \
    --output victoria-pi4b-arm64.img.xz
```

The image installs the offline wheels into `/opt/victoria/venv` on first boot, so
the device speaks, listens and answers without network access. The full list of
flags is in `scripts/build_image.sh --help`.

GitHub caps each release asset at 2 GiB, so the release workflow splits larger
images with `scripts/split_release_image.sh` into numbered parts and uploads a
README beside them. Rejoin and verify before flashing:

```bash
cat victoria-pi4b-arm64.img.xz.[0-9][0-9][0-9] > victoria-pi4b-arm64.img.xz
sha256sum -c victoria-pi4b-arm64.img.xz.sha256
xz -dc victoria-pi4b-arm64.img.xz | sudo dd of=/dev/sdX bs=4M status=progress
```

The checksum covers the joined image, not the individual parts.
