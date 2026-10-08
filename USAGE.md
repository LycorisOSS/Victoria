<!--
SPDX-FileCopyrightText: LycorisOSS
SPDX-License-Identifier: Apache-2.0
-->

# Usage guide

## 1. Prerequisites

- Rust 1.75+ (`rustc` and `cargo`)
- Python 3.10+

## 2. Build and run the audio daemon (Rust)

Works natively on Linux and macOS:

```bash
cargo build --release
cargo run -p daqiao-daemon -- --port 48123
```

## 3. Run the assistant brain (Python)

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

### Alternative (without installing package)

```bash
PYTHONPATH=brain python3 -m daqiao_brain.cli repl
```

## 4. Running tests

- Rust tests:
  ```bash
  cargo test
  ```

- Python tests:
  ```bash
  PYTHONPATH=brain python3 -m unittest discover -s brain/tests
  ```
