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

use std::io::Read;
use std::process::{Child, Command, Stdio};

pub struct AlsaAudioDriver {
    sample_rate: u32,
    channels: u16,
    frame_size: usize,
    child: Option<Child>,
}

impl AlsaAudioDriver {
    pub fn new(device: &str, sample_rate: u32, channels: u16, frame_size: usize) -> Self {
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
            .spawn()
            .ok();

        if let Some(ref mut c) = child {
            std::thread::sleep(std::time::Duration::from_millis(30));
            if let Ok(Some(_)) = c.try_wait() {
                child = None;
            }
        }

        Self {
            sample_rate,
            channels,
            frame_size,
            child,
        }
    }

    pub fn is_alive(&mut self) -> bool {
        if let Some(ref mut c) = self.child {
            match c.try_wait() {
                Ok(None) => true,
                _ => {
                    self.child = None;
                    false
                }
            }
        } else {
            false
        }
    }
}

impl Drop for AlsaAudioDriver {
    fn drop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
        }
    }
}

impl AudioDriver for AlsaAudioDriver {
    fn next_frame(&mut self) -> Option<Vec<i16>> {
        if let Some(child) = &mut self.child {
            if let Some(stdout) = child.stdout.as_mut() {
                let mut byte_buf = vec![0u8; self.frame_size * 2];
                if stdout.read_exact(&mut byte_buf).is_ok() {
                    let samples: Vec<i16> = byte_buf
                        .as_chunks::<2>()
                        .0
                        .iter()
                        .map(|c| i16::from_le_bytes(*c))
                        .collect();
                    return Some(samples);
                }
            }
            self.child = None;
        }
        None
    }

    fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    fn channels(&self) -> u16 {
        self.channels
    }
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

pub fn parse_asound_cards(content: &str, hints: &[String]) -> Option<String> {
    let lines: Vec<&str> = content.lines().collect();

    for hint in hints {
        let hint_lower = hint.to_lowercase();
        for line in &lines {
            let lower = line.to_lowercase();
            if lower.contains(&hint_lower) {
                if let Some(card_num) = line.split_whitespace().next() {
                    if card_num.parse::<u32>().is_ok() {
                        return Some(format!("hw:{},0", card_num));
                    }
                }
            }
        }
    }

    for line in &lines {
        let lower = line.to_lowercase();
        if !lower.contains("dummy")
            && !lower.contains("loopback")
            && !lower.contains("bcm2835")
            && line.contains('[')
        {
            if let Some(card_num) = line.split_whitespace().next() {
                if card_num.parse::<u32>().is_ok() {
                    return Some(format!("hw:{},0", card_num));
                }
            }
        }
    }

    None
}

pub fn detect_best_capture_device(preferred: &str, hints: &[String]) -> String {
    if preferred != "default" && preferred != "auto" && !preferred.is_empty() {
        return preferred.to_string();
    }

    if let Ok(content) = std::fs::read_to_string("/proc/asound/cards") {
        if let Some(dev) = parse_asound_cards(&content, hints) {
            return dev;
        }
    }

    preferred.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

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
        assert_eq!(dev, Some("hw:1,0".to_string()));

        let usb_hints = vec!["usb".to_string()];
        let dev_usb = parse_asound_cards(sample_cards, &usb_hints);
        assert_eq!(dev_usb, Some("hw:2,0".to_string()));
    }

    #[test]
    fn test_parse_asound_cards_fallback() {
        let sample_cards = r#"
 0 [bcm2835_headpho]: bcm2835 - bcm2835 Headphones
 3 [CustomDAC      ]: CustomDAC - I2S Master Audio
"#;
        let hints: Vec<String> = vec![];
        let dev = parse_asound_cards(sample_cards, &hints);
        assert_eq!(dev, Some("hw:3,0".to_string()));
    }
}
