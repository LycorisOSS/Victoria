//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

pub trait AudioDriver: Send {
    fn next_frame(&mut self) -> Option<Vec<i16>>;
    #[allow(dead_code)]
    fn sample_rate(&self) -> u32;
    #[allow(dead_code)]
    fn channels(&self) -> u16;
}

pub struct VirtualAudioDriver {
    sample_rate: u32,
    #[allow(dead_code)]
    channels: u16,
    frame_size: usize,
    sample_index: usize,
    pulse_interval_frames: usize,
    current_frame: usize,
}

impl VirtualAudioDriver {
    pub fn new(sample_rate: u32, frame_size: usize, pulse_interval_frames: usize) -> Self {
        Self {
            sample_rate,
            channels: 1,
            frame_size,
            sample_index: 0,
            pulse_interval_frames,
            current_frame: 0,
        }
    }
}

impl Default for VirtualAudioDriver {
    fn default() -> Self {
        Self::new(16000, 512, 100)
    }
}

impl AudioDriver for VirtualAudioDriver {
    fn next_frame(&mut self) -> Option<Vec<i16>> {
        let mut buffer = Vec::with_capacity(self.frame_size);
        let burst_length = if self.pulse_interval_frames > 3 { 2 } else { 1 };
        let inject_energy = self.pulse_interval_frames > 0
            && (self.current_frame % self.pulse_interval_frames < burst_length);

        for _ in 0..self.frame_size {
            let sample = if inject_energy {
                // High-amplitude tone burst to trigger energy detector
                let rad = (self.sample_index as f32 * 440.0 * 2.0 * std::f32::consts::PI)
                    / self.sample_rate as f32;
                (rad.sin() * 8000.0) as i16
            } else {
                // Background floor noise simulation
                ((self.sample_index % 31) as i16) - 15
            };
            buffer.push(sample);
            self.sample_index = self.sample_index.wrapping_add(1);
        }

        self.current_frame += 1;
        Some(buffer)
    }

    fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    fn channels(&self) -> u16 {
        self.channels
    }
}

use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::io::AsyncReadExt;
use tokio::process::{Child, Command};

pub struct AlsaAudioDriver {
    sample_rate: u32,
    channels: u16,
    frame_size: usize,
    byte_buf: Vec<u8>,
    child: Option<Child>,
}

impl AlsaAudioDriver {
    pub async fn new(device: &str, sample_rate: u32, channels: u16, frame_size: usize) -> Self {
        let mut child = Command::new("arecord")
            .args([
                "-q",
                "-t",
                "raw",
                "-f",
                "S16_LE",
                "-r",
                &sample_rate.to_string(),
                "-c",
                &channels.to_string(),
                "-D",
                device,
            ])
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .ok();

        if let Some(ref mut c) = child {
            tokio::time::sleep(Duration::from_millis(30)).await;
            if let Ok(Some(_)) = c.try_wait() {
                child = None;
            }
        }

        Self {
            sample_rate,
            channels,
            frame_size,
            byte_buf: vec![0u8; frame_size * 2],
            child,
        }
    }

    pub async fn is_alive(&mut self) -> bool {
        if let Some(ref mut c) = self.child {
            match c.try_wait() {
                Ok(None) => true,
                _ => {
                    if let Some(mut child) = self.child.take() {
                        let _ = child.kill().await;
                    }
                    false
                }
            }
        } else {
            false
        }
    }

    pub async fn next_frame_into(
        &mut self,
        out_samples: &mut Vec<i16>,
        out_raw: &mut Vec<u8>,
    ) -> bool {
        if let Some(child) = &mut self.child {
            if let Some(stdout) = child.stdout.as_mut() {
                let expected = self.frame_size * 2;
                if self.byte_buf.len() != expected {
                    self.byte_buf.resize(expected, 0);
                }
                if stdout.read_exact(&mut self.byte_buf).await.is_ok() {
                    out_raw.clear();
                    out_raw.extend_from_slice(&self.byte_buf);
                    out_samples.clear();
                    out_samples.extend(
                        self.byte_buf
                            .as_chunks::<2>()
                            .0
                            .iter()
                            .map(|c| i16::from_le_bytes(*c)),
                    );
                    return true;
                }
            }
            if let Some(mut child) = self.child.take() {
                let _ = child.kill().await;
            }
        }
        false
    }

    #[allow(dead_code)]
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    #[allow(dead_code)]
    pub fn channels(&self) -> u16 {
        self.channels
    }
}

pub fn synthesize_test_tone(sample_rate: u32) -> Vec<i16> {
    let note_length = 0.45f32;
    let total = (sample_rate as f32 * note_length * 2.0) as usize;
    let mut samples = Vec::with_capacity(total);
    for index in 0..total {
        let t = index as f32 / sample_rate as f32;
        let (local_t, frequency) = if t < note_length {
            (t, 880.0f32)
        } else {
            (t - note_length, 1174.66f32)
        };
        let envelope = if local_t < 0.02 {
            local_t / 0.02
        } else if local_t > note_length - 0.08 {
            ((note_length - local_t) / 0.08).max(0.0)
        } else {
            1.0
        };
        let sample = (frequency * 2.0 * std::f32::consts::PI * local_t).sin() * envelope * 0.25;
        samples.push((sample * i16::MAX as f32) as i16);
    }
    samples
}

pub fn test_tone_wav() -> Vec<u8> {
    encode_pcm_to_wav(&synthesize_test_tone(16000), 16000, 1)
}

pub fn encode_pcm_to_wav(samples: &[i16], sample_rate: u32, channels: u16) -> Vec<u8> {
    let byte_rate = sample_rate * channels as u32 * 2;
    let block_align = channels * 2;
    let data_size = (samples.len() * 2) as u32;
    let chunk_size = 36 + data_size;

    let mut header = Vec::with_capacity(44 + samples.len() * 2);
    header.extend_from_slice(b"RIFF");
    header.extend_from_slice(&chunk_size.to_le_bytes());
    header.extend_from_slice(b"WAVEfmt ");
    header.extend_from_slice(&16u32.to_le_bytes());
    header.extend_from_slice(&1u16.to_le_bytes());
    header.extend_from_slice(&channels.to_le_bytes());
    header.extend_from_slice(&sample_rate.to_le_bytes());
    header.extend_from_slice(&byte_rate.to_le_bytes());
    header.extend_from_slice(&block_align.to_le_bytes());
    header.extend_from_slice(&16u16.to_le_bytes());
    header.extend_from_slice(b"data");
    header.extend_from_slice(&data_size.to_le_bytes());

    for &s in samples {
        header.extend_from_slice(&s.to_le_bytes());
    }
    header
}

pub fn parse_wav_pcm(bytes: &[u8]) -> Option<(u32, u16, &[u8])> {
    if bytes.len() < 12 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return None;
    }
    let mut offset = 12usize;
    let mut sample_rate = 0u32;
    let mut channels = 0u16;
    let mut pcm_ok = false;

    while offset + 8 <= bytes.len() {
        let chunk_id = &bytes[offset..offset + 4];
        let chunk_size = u32::from_le_bytes([
            bytes[offset + 4],
            bytes[offset + 5],
            bytes[offset + 6],
            bytes[offset + 7],
        ]) as usize;
        let data_start = offset + 8;

        if chunk_id == b"fmt " {
            if chunk_size < 16 || data_start + 16 > bytes.len() {
                return None;
            }
            let audio_format = u16::from_le_bytes([bytes[data_start], bytes[data_start + 1]]);
            channels = u16::from_le_bytes([bytes[data_start + 2], bytes[data_start + 3]]);
            sample_rate = u32::from_le_bytes([
                bytes[data_start + 4],
                bytes[data_start + 5],
                bytes[data_start + 6],
                bytes[data_start + 7],
            ]);
            let bits_per_sample =
                u16::from_le_bytes([bytes[data_start + 14], bytes[data_start + 15]]);
            pcm_ok = audio_format == 1 && bits_per_sample == 16 && channels > 0 && sample_rate > 0;
        } else if chunk_id == b"data" {
            if !pcm_ok {
                return None;
            }
            let data_end = if chunk_size == 0 || data_start.saturating_add(chunk_size) > bytes.len()
            {
                bytes.len()
            } else {
                data_start + chunk_size
            };
            return Some((sample_rate, channels, &bytes[data_start..data_end]));
        }

        let padded = chunk_size.saturating_add(chunk_size & 1);
        offset = data_start.checked_add(padded)?;
    }

    None
}

#[cfg(test)]
pub fn parse_asound_cards(content: &str, hints: &[String]) -> Option<String> {
    parse_asound_cards_for_direction(content, hints, Path::new("/proc/asound"), false)
}

fn card_supports_direction(asound_root: &Path, card_num: &str, is_playback: bool) -> bool {
    let card_dir = asound_root.join(format!("card{card_num}"));
    if !card_dir.exists() {
        return true;
    }
    let pcm = if is_playback { "pcm0p" } else { "pcm0c" };
    card_dir.join(pcm).exists()
}

const HW_AEC_HINTS: &[&str] = &[
    "emeet",
    "luna",
    "jabra",
    "anker",
    "poly",
    "respeaker",
    "seeed",
];

pub fn parse_hardware_aec_cards(content: &str, asound_root: &Path) -> bool {
    for line in content.lines() {
        let lower = line.to_lowercase();
        if !HW_AEC_HINTS.iter().any(|hint| lower.contains(hint)) {
            continue;
        }
        if let Some(card_num) = line.split_whitespace().next() {
            if card_num.parse::<u32>().is_ok()
                && card_supports_direction(asound_root, card_num, false)
                && card_supports_direction(asound_root, card_num, true)
            {
                return true;
            }
        }
    }
    false
}

pub fn has_hardware_aec_device() -> bool {
    match std::fs::read_to_string("/proc/asound/cards") {
        Ok(content) => parse_hardware_aec_cards(&content, Path::new("/proc/asound")),
        Err(_) => false,
    }
}

pub fn parse_asound_cards_for_direction(
    content: &str,
    hints: &[String],
    asound_root: &Path,
    is_playback: bool,
) -> Option<String> {
    let lines: Vec<&str> = content.lines().collect();

    for hint in hints {
        let hint_lower = hint.to_lowercase();
        for line in &lines {
            let lower = line.to_lowercase();
            if lower.contains(&hint_lower) {
                if let Some(card_num) = line.split_whitespace().next() {
                    if card_num.parse::<u32>().is_ok()
                        && card_supports_direction(asound_root, card_num, is_playback)
                    {
                        return Some(format!("plughw:{card_num},0"));
                    }
                }
            }
        }
    }

    for line in &lines {
        let lower = line.to_lowercase();
        let skip_bcm = !is_playback && lower.contains("bcm2835");
        if !lower.contains("dummy")
            && !lower.contains("loopback")
            && !skip_bcm
            && !lower.contains("hdmi")
            && !lower.contains("nvidia")
            && line.contains('[')
        {
            if let Some(card_num) = line.split_whitespace().next() {
                if card_num.parse::<u32>().is_ok()
                    && card_supports_direction(asound_root, card_num, is_playback)
                {
                    return Some(format!("plughw:{card_num},0"));
                }
            }
        }
    }

    None
}

const ALSA_CONF_PATH: &str = "/etc/asound.conf";
const ALSA_PROFILE_MARKER: &str = "victoria_dmix";
const ALSA_CAPTURE_PROFILE_MARKER: &str = "victoria_dsnoop";

/// True when the appliance audio profile is installed, meaning `default`
/// already routes through dmix/dsnoop and every process should use it.
#[cfg(test)]
fn shared_profile_available(path: &str) -> bool {
    shared_playback_profile_available(path)
}

fn shared_playback_profile_available(path: &str) -> bool {
    std::fs::read_to_string(path)
        .map(|content| content.contains(ALSA_PROFILE_MARKER))
        .unwrap_or(false)
}

fn shared_capture_profile_available(path: &str) -> bool {
    std::fs::read_to_string(path)
        .map(|content| content.contains(ALSA_CAPTURE_PROFILE_MARKER))
        .unwrap_or(false)
}

pub fn detect_best_capture_device(preferred: &str, hints: &[String]) -> String {
    if preferred != "auto" && !preferred.is_empty() {
        return preferred.to_string();
    }

    if shared_capture_profile_available(ALSA_CONF_PATH) {
        return "default".to_string();
    }

    if let Ok(content) = std::fs::read_to_string("/proc/asound/cards") {
        if let Some(dev) =
            parse_asound_cards_for_direction(&content, hints, Path::new("/proc/asound"), false)
        {
            return dev;
        }
    }

    "default".to_string()
}

pub fn detect_best_playback_device(preferred: &str, hints: &[String]) -> String {
    if preferred != "auto" && !preferred.is_empty() {
        return preferred.to_string();
    }

    if shared_playback_profile_available(ALSA_CONF_PATH) {
        return "default".to_string();
    }

    if let Ok(content) = std::fs::read_to_string("/proc/asound/cards") {
        if let Some(dev) =
            parse_asound_cards_for_direction(&content, hints, Path::new("/proc/asound"), true)
        {
            return dev;
        }
    }

    "default".to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_synthesize_test_tone() {
        let samples = synthesize_test_tone(16000);
        assert_eq!(samples.len(), 14400);
        assert!(samples.iter().any(|sample| *sample != 0));
        assert!(samples
            .iter()
            .all(|sample| (*sample as i32).abs() <= i16::MAX as i32));
    }

    #[test]
    fn test_parse_asound_cards_with_hints() {
        let sample_cards = r#"
 0 [bcm2835_headpho]: bcm2835 - bcm2835 Headphones
                      bcm2835 Headphones
 1 [seeed2micvoicec ]: seeed-2mic-voic - seeed-2mic-voicecard
                      seeed-2mic-voicecard
 2 [USB            ]: USB-Audio - Generic USB Audio Device
                      Generic USB Audio Device
"#;
        let hints = vec!["seeed".to_string(), "usb".to_string()];
        let dev = parse_asound_cards(sample_cards, &hints);
        assert_eq!(dev, Some("plughw:1,0".to_string()));

        let usb_hints = vec!["usb".to_string()];
        let dev_usb = parse_asound_cards(sample_cards, &usb_hints);
        assert_eq!(dev_usb, Some("plughw:2,0".to_string()));
    }

    #[test]
    fn test_parse_asound_cards_fallback() {
        let sample_cards = r#"
 0 [bcm2835_headpho]: bcm2835 - bcm2835 Headphones
 3 [CustomDAC      ]: CustomDAC - I2S Master Audio
"#;
        let hints: Vec<String> = vec![];
        let dev = parse_asound_cards(sample_cards, &hints);
        assert_eq!(dev, Some("plughw:3,0".to_string()));
    }

    #[test]
    fn test_explicit_devices_are_preserved() {
        let hints = vec!["usb".to_string()];
        assert_eq!(
            detect_best_playback_device("plughw:2,0", &hints),
            "plughw:2,0"
        );
        assert_eq!(detect_best_capture_device("hw:1,0", &hints), "hw:1,0");
    }

    #[test]
    fn test_shared_profile_is_detected() {
        let dir = std::env::temp_dir().join(format!("victoria-asound-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let conf = dir.join("asound.conf");
        std::fs::write(&conf, "pcm.victoria_dmix {\n    type dmix\n}\n").unwrap();
        assert!(shared_profile_available(conf.to_str().unwrap()));
        std::fs::write(&conf, "pcm.victoria_dsnoop {\n    type dsnoop\n}\n").unwrap();
        assert!(shared_capture_profile_available(conf.to_str().unwrap()));
        assert!(!shared_playback_profile_available(conf.to_str().unwrap()));
        std::fs::write(&conf, "pcm.!default {\n    type hw\n}\n").unwrap();
        assert!(!shared_profile_available(conf.to_str().unwrap()));
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn test_split_capture_and_playback_cards() {
        let dir = std::env::temp_dir().join(format!("victoria-cards-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("card0/pcm0p")).unwrap();
        std::fs::create_dir_all(dir.join("card1/pcm0c")).unwrap();
        let cards = r#"
 0 [bcm2835_headpho]: bcm2835 - bcm2835 Headphones
 1 [USB            ]: USB-Audio - USB Microphone
"#;
        let hints = vec!["usb".to_string()];
        assert_eq!(
            parse_asound_cards_for_direction(cards, &hints, &dir, false),
            Some("plughw:1,0".to_string())
        );
        assert_eq!(
            parse_asound_cards_for_direction(cards, &hints, &dir, true),
            Some("plughw:0,0".to_string())
        );
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn test_parse_wav_pcm_preserves_rate_and_channels() {
        let samples = vec![100i16, -200, 300, -400];
        let wav_22k = encode_pcm_to_wav(&samples, 22050, 1);
        let (rate, ch, pcm) = parse_wav_pcm(&wav_22k).expect("valid 22.05kHz WAV");
        assert_eq!(rate, 22050);
        assert_eq!(ch, 1);
        assert_eq!(pcm.len(), samples.len() * 2);

        let wav_24k = encode_pcm_to_wav(&samples, 24000, 2);
        let (rate2, ch2, pcm2) = parse_wav_pcm(&wav_24k).expect("valid 24kHz stereo WAV");
        assert_eq!(rate2, 24000);
        assert_eq!(ch2, 2);
        assert_eq!(pcm2.len(), samples.len() * 2);

        assert!(parse_wav_pcm(b"not a wav").is_none());
    }

    #[test]
    fn test_hardware_aec_device_detection() {
        let dir = std::env::temp_dir().join(format!("victoria-aec-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("card1/pcm0c")).unwrap();
        std::fs::create_dir_all(dir.join("card1/pcm0p")).unwrap();
        std::fs::create_dir_all(dir.join("card2/pcm0c")).unwrap();
        let luna_cards = " 1 [Luna           ]: USB-Audio - EMEET OfficeCore Luna\n";
        assert!(parse_hardware_aec_cards(luna_cards, &dir));
        let mic_only = " 2 [Luna           ]: USB-Audio - EMEET Mic Only\n";
        assert!(!parse_hardware_aec_cards(mic_only, &dir));
        let plain_usb = " 1 [USB            ]: USB-Audio - Generic USB Audio\n";
        assert!(!parse_hardware_aec_cards(plain_usb, &dir));
        std::fs::remove_dir_all(&dir).ok();
    }
}
