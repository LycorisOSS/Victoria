//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use serde::Deserialize;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Deserialize)]
pub struct DaemonServerConfig {
    #[serde(default = "default_host")]
    pub host: String,
    #[serde(default = "default_port")]
    pub port: u16,
    #[serde(default)]
    pub auth_token: Option<String>,
}

impl Default for DaemonServerConfig {
    fn default() -> Self {
        Self {
            host: default_host(),
            port: default_port(),
            auth_token: None,
        }
    }
}

#[derive(Debug, Clone, Deserialize)]
pub struct DaemonAudioConfig {
    #[serde(default = "default_capture_device")]
    pub capture_device: String,
    #[serde(default = "default_playback_device")]
    pub playback_device: String,
    #[serde(default = "default_sample_rate")]
    pub sample_rate: u32,
    #[allow(dead_code)]
    #[serde(default = "default_channels")]
    pub channels: u16,
    #[serde(default = "default_threshold")]
    pub energy_threshold: f32,
    #[serde(default = "default_silence_frames")]
    pub silence_frames: usize,
    #[serde(default = "default_pulse_interval")]
    pub pulse_interval: usize,
    #[serde(default = "default_preroll_frames")]
    pub preroll_frames: usize,
    #[serde(default = "default_min_speech_frames")]
    pub min_speech_frames: usize,
    #[serde(default = "default_max_utterance_frames")]
    pub max_utterance_frames: usize,
    #[serde(default = "default_hysteresis_ratio")]
    pub hysteresis_ratio: f32,
    #[serde(default = "default_preamble_ms")]
    pub preamble_ms: usize,
    #[serde(default = "default_adaptive_noise")]
    pub adaptive_noise: bool,
    #[serde(default = "default_max_adaptive_threshold_ratio")]
    pub max_adaptive_threshold_ratio: f32,
    #[serde(default = "default_device_hints")]
    pub device_hints: Vec<String>,
    #[serde(default)]
    pub post_tts_holdoff_frames: Option<usize>,
    #[serde(default)]
    pub voice_barge_in: Option<bool>,
}

impl Default for DaemonAudioConfig {
    fn default() -> Self {
        Self {
            capture_device: default_capture_device(),
            playback_device: default_playback_device(),
            sample_rate: default_sample_rate(),
            channels: default_channels(),
            energy_threshold: default_threshold(),
            silence_frames: default_silence_frames(),
            pulse_interval: default_pulse_interval(),
            preroll_frames: default_preroll_frames(),
            min_speech_frames: default_min_speech_frames(),
            max_utterance_frames: default_max_utterance_frames(),
            hysteresis_ratio: default_hysteresis_ratio(),
            preamble_ms: default_preamble_ms(),
            adaptive_noise: default_adaptive_noise(),
            max_adaptive_threshold_ratio: default_max_adaptive_threshold_ratio(),
            device_hints: default_device_hints(),
            post_tts_holdoff_frames: None,
            voice_barge_in: None,
        }
    }
}

#[derive(Debug, Clone, Deserialize, Default)]
pub struct DaemonConfig {
    #[serde(default)]
    pub daemon: Option<DaemonServerConfig>,
    #[serde(default)]
    pub audio: Option<DaemonAudioConfig>,
}

fn default_host() -> String {
    "127.0.0.1".to_string()
}

fn default_port() -> u16 {
    48123
}

fn default_capture_device() -> String {
    "auto".to_string()
}

fn default_playback_device() -> String {
    "auto".to_string()
}

fn default_sample_rate() -> u32 {
    16000
}

fn default_channels() -> u16 {
    1
}

fn default_threshold() -> f32 {
    750.0
}

fn default_silence_frames() -> usize {
    45
}

fn default_pulse_interval() -> usize {
    200
}

fn default_preroll_frames() -> usize {
    3
}

fn default_min_speech_frames() -> usize {
    5
}

fn default_max_utterance_frames() -> usize {
    1000
}

fn default_hysteresis_ratio() -> f32 {
    0.7
}

fn default_preamble_ms() -> usize {
    300
}

fn default_adaptive_noise() -> bool {
    true
}

fn default_max_adaptive_threshold_ratio() -> f32 {
    4.0
}

fn default_device_hints() -> Vec<String> {
    vec![
        "usb-audio".to_string(),
        "usb".to_string(),
        "respeaker".to_string(),
        "seeed".to_string(),
        "jabra".to_string(),
        "emeet".to_string(),
        "luna".to_string(),
    ]
}

impl DaemonConfig {
    pub fn find_and_load(explicit_path: Option<&Path>) -> Self {
        if let Some(path) = explicit_path {
            match fs::read_to_string(path) {
                Ok(content) => match toml::from_str(&content) {
                    Ok(cfg) => return cfg,
                    Err(e) => eprintln!("[WARN] Failed to parse config '{}': {e}", path.display()),
                },
                Err(e) => eprintln!("[WARN] Failed to read config '{}': {e}", path.display()),
            }
        }

        let candidates = [
            PathBuf::from("victoria.toml"),
            dirs_fallback().join("victoria/victoria.toml"),
            PathBuf::from("/etc/victoria/victoria.toml"),
        ];

        for candidate in candidates {
            if candidate.exists() {
                match fs::read_to_string(&candidate) {
                    Ok(content) => match toml::from_str(&content) {
                        Ok(cfg) => return cfg,
                        Err(e) => eprintln!(
                            "[WARN] Failed to parse config '{}': {e}",
                            candidate.display()
                        ),
                    },
                    Err(e) => eprintln!(
                        "[WARN] Failed to read config '{}': {e}",
                        candidate.display()
                    ),
                }
            }
        }

        DaemonConfig::default()
    }
}

fn dirs_fallback() -> PathBuf {
    if let Ok(home) = std::env::var("HOME") {
        PathBuf::from(home).join(".config")
    } else {
        PathBuf::from("/root/.config")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_toml_config() {
        let sample = r#"
[daemon]
host = "0.0.0.0"
port = 12345

[audio]
capture_device = "hw:1,0"
energy_threshold = 1500.0
"#;
        let cfg: DaemonConfig = toml::from_str(sample).unwrap();
        let daemon = cfg.daemon.unwrap();
        assert_eq!(daemon.host, "0.0.0.0");
        assert_eq!(daemon.port, 12345);

        let audio = cfg.audio.unwrap();
        assert_eq!(audio.capture_device, "hw:1,0");
        assert_eq!(audio.energy_threshold, 1500.0);
        assert_eq!(audio.sample_rate, 16000);
        assert_eq!(audio.preroll_frames, 3);
        assert_eq!(audio.min_speech_frames, 5);
        assert_eq!(audio.max_utterance_frames, 1000);
        assert_eq!(audio.preamble_ms, 300);
        assert!(audio.adaptive_noise);
    }
}
