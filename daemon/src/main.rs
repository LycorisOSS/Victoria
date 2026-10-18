//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

mod audio;
mod config;
mod protocol;
mod server;
mod trigger;

use audio::{AlsaAudioDriver, AudioDriver, VirtualAudioDriver};
use clap::Parser;
use config::DaemonConfig;
use protocol::DaemonEvent;
use server::IpcServer;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::time::Duration;
use trigger::SoundTrigger;

#[derive(Parser, Debug)]
#[command(author, version, about = "Daqiao Audio & Trigger Daemon")]
struct Cli {
    #[arg(long)]
    config: Option<PathBuf>,

    #[arg(long)]
    host: Option<String>,

    #[arg(long)]
    port: Option<u16>,

    #[arg(long)]
    threshold: Option<f32>,

    #[arg(long)]
    silence_frames: Option<usize>,

    #[arg(long)]
    pulse_interval: Option<usize>,

    #[arg(long)]
    preroll_frames: Option<usize>,

    #[arg(long)]
    test_query: Option<String>,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let cli = Cli::parse();
    let file_cfg = DaemonConfig::find_and_load(cli.config.as_deref());

    let server_cfg = file_cfg.daemon.unwrap_or_default();
    let audio_cfg = file_cfg.audio.unwrap_or_default();

    let host = cli.host.unwrap_or(server_cfg.host);
    let port = cli.port.unwrap_or(server_cfg.port);
    let threshold = cli.threshold.unwrap_or(audio_cfg.energy_threshold);
    let silence_frames = cli.silence_frames.unwrap_or(audio_cfg.silence_frames);
    let pulse_interval = cli.pulse_interval.unwrap_or(audio_cfg.pulse_interval);
    let preroll_frames = cli.preroll_frames.unwrap_or(audio_cfg.preroll_frames);
    let capture_device = audio_cfg.capture_device;
    let sample_rate = audio_cfg.sample_rate;
    let device_hints = audio_cfg.device_hints.clone();

    let addr: SocketAddr = format!("{}:{}", host, port).parse()?;

    let server = IpcServer::new(addr);
    let event_tx = server.event_sender();

    // Start background audio processing and trigger pipeline
    let test_query = cli.test_query;
    let event_tx_clone = event_tx.clone();

    tokio::spawn(async move {
        let active_device =
            audio::detect_best_capture_device(&capture_device, &device_hints);
        let mut alsa = AlsaAudioDriver::new(&active_device, sample_rate, 1, 512);
        let use_alsa = alsa.is_alive();
        if use_alsa {
            println!("[Audio Daemon] Capturing from ALSA device: {}", active_device);
        } else {
            println!(
                "[Audio Daemon] Using virtual audio driver (pulse_interval={})",
                pulse_interval
            );
        }

        let mut virtual_driver = VirtualAudioDriver::new(sample_rate, 512, pulse_interval);
        let mut trigger = SoundTrigger::new(threshold, silence_frames);
        let mut interval = tokio::time::interval(Duration::from_millis(32));
        let mut utterance_samples: Vec<i16> = Vec::new();
        let mut preroll_buffer: std::collections::VecDeque<Vec<i16>> =
            std::collections::VecDeque::with_capacity(preroll_frames + 1);

        loop {
            interval.tick().await;

            let frame = if use_alsa {
                alsa.next_frame()
            } else {
                virtual_driver.next_frame()
            };

            if let Some(samples) = frame {
                let (state, started, ended) = trigger.process_frame(&samples);

                if started {
                    println!("[Audio Daemon] Sound trigger started!");
                    utterance_samples.clear();
                    // Prepend pre-roll frames to preserve initial plosives and onset syllables
                    for pre_frame in preroll_buffer.drain(..) {
                        utterance_samples.extend(pre_frame);
                    }
                    utterance_samples.extend_from_slice(&samples);
                    let _ = event_tx_clone.send(DaemonEvent::TriggerDetected {
                        trigger_type: "energy_peak".to_string(),
                        confidence: 0.95,
                    });
                } else if state == trigger::TriggerState::Active {
                    utterance_samples.extend_from_slice(&samples);
                } else if preroll_frames > 0 {
                    preroll_buffer.push_back(samples.clone());
                    if preroll_buffer.len() > preroll_frames {
                        preroll_buffer.pop_front();
                    }
                }

                if ended {
                    println!("[Audio Daemon] Utterance finished (silence detected).");
                    preroll_buffer.clear();

                    if let Some(ref q) = test_query {
                        let _ = event_tx_clone.send(DaemonEvent::TextQuery { text: q.clone() });
                    } else if !utterance_samples.is_empty() {
                        let wav_bytes = audio::encode_pcm_to_wav(&utterance_samples, sample_rate, 1);
                        use base64::Engine;
                        let b64 = base64::engine::general_purpose::STANDARD.encode(&wav_bytes);
                        let _ = event_tx_clone.send(DaemonEvent::UtteranceAudio {
                            format: "wav".to_string(),
                            data_base64: b64,
                        });
                    } else {
                        let _ = event_tx_clone.send(DaemonEvent::TextQuery {
                            text: "what time is it".to_string(),
                        });
                    }
                    utterance_samples.clear();
                }
            }
        }
    });


    server.run().await?;
    Ok(())
}
