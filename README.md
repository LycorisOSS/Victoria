# Victoria

## Supported platforms

Victoria is designed to run across multiple device and operating-system environments.

The reference device is a Raspberry Pi 4B in kiosk mode: a Rust audio daemon
talks to ALSA, a Python brain handles speech, the LLM providers and smart home
control, and a Flutter GUI painted by flutter-pi fills the DRM framebuffer. The
appliance image carries an offline speech stack (faster-whisper, Piper voices,
openWakeWord), the Spotify Soloist Connect receiver and, when built with the
LLM bundle, a local Qwen2.5 model, so a freshly flashed card listens, speaks
and answers without network access.

## Features

- Voice assistant with wake gating, Vietnamese, English and Japanese speech
- Gemini, OpenAI, Groq and Ollama providers, switchable in Setup
- Local OpenAI-compatible models (Ollama or llama.cpp) for offline answers
- Home Assistant devices with live state, toggling and light brightness
- Spotify playback control plus a local Connect receiver
- Automatic USB audio hot-plug and split microphone/playback routing
- Timers and alarms that survive restarts
- First-run Setup wizard for Wi-Fi, provider keys and language

## Credits

- Assets are Google's, reused under fair use. Not affiliated with Google.
- The optional Qwen2.5 model is distributed under Apache-2.0; llama.cpp is MIT.
- [Hemma](https://github.com/willsanderson/Hemma) by Will (@willsanderson),
  GPL-3.0, for the home dashboard design.
- @R0rt1z2 for [Froggy](https://github.com/R0rt1z2/Froggy)

## Usage

Refer to [USAGE.md](USAGE.md) for build, execution, and testing instructions.

## Contributing
### Responsibility

The human submitter is responsible for:

- Reviewing all AI-generated code
- Ensuring compliance with licensing requirements
- Accepting accountability for any licensing issues arising from the contribution
- Addressing any feedback and requests for changes raised by reviewers, until the contribution is
  approved and merged

### Annotation

All generated code MUST comply with the following standards:

- Inline comments MUST focus on non-obvious logic, complex algorithms,
  or non-trivial side effects. MUST not contain self-evident explanations or narrative comments
- Commit messages MUST be concise and meaningful. Long winded explanation SHOULD only be used to annotate the non-obvious.
- All code submitted MUST be understood and explainable by the human submitter during the review process

### Attribution

When AI tools contribute to Victoria development, proper attribution helps track the evolving role
of AI in the development process. Contributions MUST include an `Assisted-by` tag in the following
format:

```
Assisted-by: LLM
```
