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
cp daqiao.example.toml daqiao.toml
```

Both the daemon and the brain look for `daqiao.toml` in:
1. `--config <path>`
2. `./daqiao.toml`
3. `~/.config/daqiao/daqiao.toml`
4. `/etc/daqiao/daqiao.toml`
5. Built-in defaults (zero-config)

## 3. Build and run the audio daemon (Rust)

Works natively on Linux and macOS:

```bash
cargo build --release
cargo run -p daqiao-daemon -- --port 48123
```

## 4. Run the assistant brain (Python)

### Recommended setup

Install the brain package in editable mode:
```bash
pip install -e brain
```

Once installed, use the CLI directly:
- Interactive REPL:
  ```bash
  daqiao-brain repl
  ```
- Connect to the daemon:
  ```bash
  daqiao-brain connect --port 48123
  ```
- Test offline speech (faster-whisper & piper):
  ```bash
  daqiao-brain voice --say "Xin chào, tôi là trợ lý ảo Daqiao."
  daqiao-brain voice --wav input.wav
  ```

### Alternative (without installing package)

```bash
PYTHONPATH=brain python3 -m daqiao_brain.cli repl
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
- `D`: Toggle debug overlay panel

### Embedded Linux / Raspberry Pi (flutter-pi)

Build the bundle and run directly on DRM/KMS:
```bash
cd gui
flutter build bundle
flutter-pi --release build/flutter_assets
```
