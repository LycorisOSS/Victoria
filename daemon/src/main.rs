//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

mod audio;
mod config;
mod protocol;
mod server;
mod trigger;
mod wake;

use audio::{AlsaAudioDriver, AudioDriver, VirtualAudioDriver};
use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine;
use clap::Parser;
use config::DaemonConfig;
use protocol::DaemonEvent;
use server::IpcServer;
use std::collections::VecDeque;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::time::Duration;
use trigger::{SoundTrigger, SoundTriggerConfig};
use wake::{WakeGate, WakeGateConfig, WakeGateEvent};

#[derive(Parser, Debug)]
#[command(name = "victoria-daemon")]
#[command(about = "Audio Capture and Wake-word Daemon for Victoria Assistant")]
struct Cli {
    #[arg(short = 'c', long, help = "Path to victoria.toml configuration file")]
    config: Option<PathBuf>,

    #[arg(long, help = "Host address to bind")]
    host: Option<String>,

    #[arg(short, long, help = "Port to listen on")]
    port: Option<u16>,

    #[arg(long, help = "Energy threshold for sound trigger")]
    threshold: Option<f32>,

    #[arg(long, help = "Number of silent frames to consider utterance ended")]
    silence_frames: Option<usize>,

    #[arg(
        long,
        help = "Interval of simulated voice frames (VirtualAudioDriver only)"
    )]
    pulse_interval: Option<usize>,

    #[arg(long, help = "Number of frames to buffer before trigger onset")]
    preroll_frames: Option<usize>,

    #[arg(
        long,
        help = "Test query text to send upon trigger instead of recording"
    )]
    test_query: Option<String>,

    #[arg(long, help = "Secret token required for IPC client authentication")]
    auth_token: Option<String>,

    #[arg(
        long,
        help = "Allow unauthenticated IPC listening on 0.0.0.0 (insecure)"
    )]
    allow_insecure: bool,

    #[arg(long, help = "Allow running as root (not recommended)")]
    allow_root: bool,
}

#[tokio::main(worker_threads = 2)]
async fn main() -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let cli = Cli::parse();

    #[cfg(unix)]
    {
        extern "C" {
            fn geteuid() -> u32;
        }
        if unsafe { geteuid() == 0 } && !cli.allow_root {
            eprintln!("[ERROR] Refusing to run as root for security reasons. Run as user 'victoria' or pass --allow-root.");
            std::process::exit(1);
        }
    }
    let config = DaemonConfig::find_and_load(cli.config.as_deref());

    let server_cfg = config.daemon.unwrap_or_default();
    let audio_cfg = config.audio.unwrap_or_default();

    let host = cli.host.unwrap_or(server_cfg.host);
    let port = cli.port.unwrap_or(server_cfg.port);
    let auth_token = cli
        .auth_token
        .or(server_cfg.auth_token)
        .or_else(|| std::env::var("VICTORIA_AUTH_TOKEN").ok())
        .filter(|t| !t.trim().is_empty());

    let addr: SocketAddr = format!("{host}:{port}").parse()?;

    if !addr.ip().is_loopback() && auth_token.is_none() {
        if !cli.allow_insecure {
            eprintln!("[ERROR] Refusing to bind IPC server to {host} without authentication. Set auth_token in victoria.toml, pass --auth-token, or pass --allow-insecure.");
            std::process::exit(1);
        } else {
            eprintln!(
                "[WARN] Binding daemon IPC to {host} without authentication (--allow-insecure passed)."
            );
        }
    }

    let threshold = cli.threshold.unwrap_or(audio_cfg.energy_threshold);
    let silence_frames = cli.silence_frames.unwrap_or(audio_cfg.silence_frames);
    let pulse_interval = cli.pulse_interval.unwrap_or(audio_cfg.pulse_interval);
    let preroll_frames = cli.preroll_frames.unwrap_or(audio_cfg.preroll_frames);
    let capture_device = audio_cfg.capture_device;
    let sample_rate = audio_cfg.sample_rate;
    let channels = audio_cfg.channels;
    let device_hints = audio_cfg.device_hints.clone();
    let playback_device =
        audio::detect_best_playback_device(&audio_cfg.playback_device, &device_hints);
    println!("[INFO] Playback device: {playback_device}");

    let preamble_frames = if let Some(explicit_preroll) = cli.preroll_frames {
        explicit_preroll
    } else if audio_cfg.preamble_ms > 0 {
        ((audio_cfg.preamble_ms as u32 * sample_rate) / (512 * 1000)).max(1) as usize
    } else {
        preroll_frames
    };

    let server = IpcServer::new(
        addr,
        auth_token,
        playback_device,
        device_hints.clone(),
        sample_rate,
        channels,
    );
    let event_tx = server.event_sender();
    let audio_frame_tx = server.audio_frame_sender();
    let is_playing = server.playback_state();
    let audio_monitor_count = server.audio_monitor_count();
    let wake_monitor_count = server.wake_monitor_count();
    let wake_detected = server.wake_detected();
    let clear_holdoff = server.clear_holdoff();
    let cancel_capture = server.cancel_capture();

    let test_query = cli.test_query;
    let event_tx_clone = event_tx.clone();
    let (utterance_tx, mut utterance_rx) = tokio::sync::mpsc::channel::<(Vec<i16>, bool)>(16);
    {
        let tx = event_tx_clone.clone();
        tokio::spawn(async move {
            while let Some((samples, continuation)) = utterance_rx.recv().await {
                let tx_inner = tx.clone();
                let _ = tokio::task::spawn_blocking(move || {
                    let wav_bytes = audio::encode_pcm_to_wav(&samples, sample_rate, 1);
                    let b64 = BASE64_STANDARD.encode(&wav_bytes);
                    IpcServer::broadcast_event(
                        &tx_inner,
                        0,
                        &DaemonEvent::UtteranceAudio {
                            format: "wav".to_string(),
                            data_base64: b64,
                            continuation,
                        },
                    );
                })
                .await;
            }
        });
    }

    let use_virtual = cli.pulse_interval.is_some() || capture_device == "virtual";
    let capture_disabled = capture_device == "none";

    let effective_min_speech_frames = if use_virtual {
        audio_cfg
            .min_speech_frames
            .min(if pulse_interval > 3 { 2 } else { 1 })
    } else {
        audio_cfg.min_speech_frames
    };

    let trigger_config = SoundTriggerConfig {
        energy_threshold: threshold,
        silence_timeout_frames: silence_frames,
        min_speech_frames: effective_min_speech_frames,
        max_utterance_frames: audio_cfg.max_utterance_frames,
        hysteresis_ratio: audio_cfg.hysteresis_ratio,
        adaptive_noise: audio_cfg.adaptive_noise,
        noise_adapt_rate: 0.05,
        max_adaptive_threshold_ratio: audio_cfg.max_adaptive_threshold_ratio,
        max_continuations: 4,
    };

    let wake_gate_config = WakeGateConfig {
        silence_timeout_frames: silence_frames,
        min_capture_frames: 8,
        max_utterance_frames: audio_cfg.max_utterance_frames,
        stop_threshold: threshold * audio_cfg.hysteresis_ratio,
        preroll_frames: preamble_frames,
        adaptive_noise: audio_cfg.adaptive_noise,
        max_adaptive_threshold_ratio: audio_cfg.max_adaptive_threshold_ratio,
        max_continuations: 4,
    };

    tokio::spawn(async move {
        let mut alsa = if !use_virtual && !capture_disabled {
            let active_device = audio::detect_best_capture_device(&capture_device, &device_hints);
            let mut driver = AlsaAudioDriver::new(&active_device, sample_rate, 1, 512).await;
            if !driver.is_alive().await && active_device != "default" {
                eprintln!("[WARN] ALSA capture on '{active_device}' failed; retrying 'default'");
                driver = AlsaAudioDriver::new("default", sample_rate, 1, 512).await;
                if driver.is_alive().await {
                    println!("[INFO] Capturing from ALSA device: default");
                }
            } else if driver.is_alive().await {
                println!("[INFO] Capturing from ALSA device: {active_device}");
            }
            if driver.is_alive().await {
                Some(driver)
            } else {
                eprintln!(
                    "[ERROR] ALSA capture on '{active_device}' is unavailable; audio input disabled"
                );
                None
            }
        } else {
            None
        };

        if use_virtual {
            println!("[INFO] Using virtual audio driver (pulse_interval={pulse_interval})");
        } else if capture_disabled {
            println!("[INFO] Audio capture disabled by configuration");
        }

        let mut input_unavailable = !use_virtual && alsa.is_none();
        let mut virtual_driver = VirtualAudioDriver::new(sample_rate, 512, pulse_interval);
        let mut trigger = SoundTrigger::with_config(trigger_config);
        let mut wake_gate = WakeGate::new(wake_gate_config);
        let frame_ms = ((512u64 * 1000) / u64::from(sample_rate.max(1))).max(1);
        let mut interval = tokio::time::interval(Duration::from_millis(frame_ms));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut utterance_samples: Vec<i16> = Vec::new();
        let mut preroll_buffer: VecDeque<Vec<i16>> = VecDeque::with_capacity(preamble_frames + 1);
        let mut frame_samples: Vec<i16> = Vec::with_capacity(512);
        let mut frame_raw: Vec<u8> = Vec::with_capacity(1024);
        let mut level_counter: usize = 0;
        let mut alsa_retry_ticks: usize = 0;
        let hw_aec = !use_virtual && audio::has_hardware_aec_device();
        let post_tts_holdoff_frames =
            audio_cfg
                .post_tts_holdoff_frames
                .unwrap_or(if hw_aec { 4 } else { 14 });
        let voice_barge_in = audio_cfg.voice_barge_in.unwrap_or(hw_aec);
        if hw_aec {
            println!(
                "[INFO] Hardware AEC speakerphone detected; holdoff={post_tts_holdoff_frames} frames, voice_barge_in={voice_barge_in}"
            );
        }
        let mut post_tts_holdoff: usize = 0;

        loop {
            if input_unavailable {
                tokio::time::sleep(Duration::from_millis(500)).await;
                if is_playing.load(Ordering::Acquire) {
                    trigger.reset();
                    wake_gate.reset();
                    wake_detected.store(false, Ordering::SeqCst);
                    preroll_buffer.clear();
                    utterance_samples.clear();
                    continue;
                }
                if !use_virtual && !capture_disabled {
                    alsa_retry_ticks = alsa_retry_ticks.saturating_add(1);
                    if alsa_retry_ticks >= 5 {
                        alsa_retry_ticks = 0;
                        let active_device =
                            audio::detect_best_capture_device(&capture_device, &device_hints);
                        let mut driver =
                            AlsaAudioDriver::new(&active_device, sample_rate, 1, 512).await;
                        if !driver.is_alive().await && active_device != "default" {
                            driver = AlsaAudioDriver::new("default", sample_rate, 1, 512).await;
                        }
                        if driver.is_alive().await {
                            println!("[INFO] Recovered ALSA capture on device: {active_device}");
                            alsa = Some(driver);
                            input_unavailable = false;
                            continue;
                        }
                    }
                }
                if audio_monitor_count.load(Ordering::Acquire) > 0 {
                    IpcServer::broadcast_event(
                        &event_tx_clone,
                        0,
                        &DaemonEvent::AudioLevel {
                            rms: 0.0,
                            noise_floor: 0.0,
                            virtual_source: false,
                            unavailable: true,
                        },
                    );
                }
                continue;
            }

            let has_frame = if let Some(ref mut driver) = alsa {
                // arecord stdout reads pace the loop to the hardware sample clock.
                // Drain frames even while playing so the pipe never stalls.
                if driver
                    .next_frame_into(&mut frame_samples, &mut frame_raw)
                    .await
                {
                    true
                } else {
                    eprintln!("[ERROR] ALSA capture stream ended; audio input disabled");
                    alsa = None;
                    input_unavailable = true;
                    false
                }
            } else {
                interval.tick().await;
                frame_raw.clear();
                if let Some(v) = virtual_driver.next_frame() {
                    frame_samples = v;
                    true
                } else {
                    false
                }
            };

            if is_playing.load(Ordering::Acquire) {
                if !use_virtual {
                    post_tts_holdoff = post_tts_holdoff_frames;
                }
                let had_capture =
                    wake_detected.swap(false, Ordering::SeqCst) || wake_gate.is_capturing();
                trigger.reset();
                wake_gate.reset();
                preroll_buffer.clear();
                utterance_samples.clear();
                if utterance_samples.capacity() > 32768 {
                    utterance_samples.shrink_to(16384);
                }
                if had_capture {
                    IpcServer::broadcast_event(&event_tx_clone, 0, &DaemonEvent::UtteranceRejected);
                }
                if voice_barge_in && has_frame && wake_monitor_count.load(Ordering::Acquire) > 0 {
                    let b64 = if !frame_raw.is_empty() {
                        BASE64_STANDARD.encode(&frame_raw)
                    } else {
                        let mut bytes = Vec::with_capacity(frame_samples.len() * 2);
                        for sample in &frame_samples {
                            bytes.extend_from_slice(&sample.to_le_bytes());
                        }
                        BASE64_STANDARD.encode(&bytes)
                    };
                    let timestamp = std::time::SystemTime::now()
                        .duration_since(std::time::UNIX_EPOCH)
                        .map(|duration| duration.as_secs_f64())
                        .unwrap_or(0.0);
                    IpcServer::broadcast_event(
                        &audio_frame_tx,
                        0,
                        &DaemonEvent::AudioFrame {
                            data_base64: b64,
                            timestamp,
                            playing: true,
                        },
                    );
                }
                continue;
            }

            if clear_holdoff.swap(false, Ordering::SeqCst) {
                post_tts_holdoff = 0;
            }

            if cancel_capture.swap(false, Ordering::SeqCst) {
                trigger.reset();
                wake_gate.reset();
                wake_detected.store(false, Ordering::SeqCst);
                preroll_buffer.clear();
                utterance_samples.clear();
                continue;
            }

            if post_tts_holdoff > 0 {
                post_tts_holdoff -= 1;
                trigger.reset();
                wake_gate.reset();
                wake_detected.store(false, Ordering::SeqCst);
                preroll_buffer.clear();
                utterance_samples.clear();
                continue;
            }

            if has_frame {
                if wake_monitor_count.load(Ordering::Acquire) > 0 {
                    if !utterance_samples.is_empty() || !preroll_buffer.is_empty() {
                        trigger.reset();
                        utterance_samples.clear();
                        if utterance_samples.capacity() > 32768 {
                            utterance_samples.shrink_to(16384);
                        }
                        preroll_buffer.clear();
                    }
                    let detected = wake_detected.swap(false, Ordering::SeqCst);
                    let wake_out = wake_gate.process_frame(&frame_samples, detected);

                    if audio_monitor_count.load(Ordering::Acquire) > 0 {
                        level_counter = level_counter.wrapping_add(1);
                        if level_counter.is_multiple_of(4) {
                            IpcServer::broadcast_event(
                                &event_tx_clone,
                                0,
                                &DaemonEvent::AudioLevel {
                                    rms: wake_out.rms,
                                    noise_floor: wake_out.noise_floor,
                                    virtual_source: use_virtual,
                                    unavailable: false,
                                },
                            );
                        }
                    }

                    match wake_out.event {
                        Some(WakeGateEvent::WakeStarted) => {
                            println!("[INFO] Wake word capture started");
                            IpcServer::broadcast_event(
                                &event_tx_clone,
                                0,
                                &DaemonEvent::TriggerDetected {
                                    trigger_type: "wake_word".to_string(),
                                    confidence: 1.0,
                                },
                            );
                        }
                        Some(WakeGateEvent::Utterance { samples, more }) => {
                            println!(
                                "[INFO] Wake word utterance finished ({} samples, continuation={})",
                                samples.len(),
                                more
                            );
                            if !samples.is_empty()
                                && utterance_tx.try_send((samples, more)).is_err()
                            {
                                eprintln!("[WARN] Utterance encoder queue full; dropping chunk");
                            }
                        }
                        None => {}
                    }

                    if wake_out.stream {
                        let b64 = if !frame_raw.is_empty() {
                            BASE64_STANDARD.encode(&frame_raw)
                        } else {
                            let mut bytes = Vec::with_capacity(frame_samples.len() * 2);
                            for sample in &frame_samples {
                                bytes.extend_from_slice(&sample.to_le_bytes());
                            }
                            BASE64_STANDARD.encode(&bytes)
                        };
                        let timestamp = std::time::SystemTime::now()
                            .duration_since(std::time::UNIX_EPOCH)
                            .map(|duration| duration.as_secs_f64())
                            .unwrap_or(0.0);
                        IpcServer::broadcast_event(
                            &audio_frame_tx,
                            0,
                            &DaemonEvent::AudioFrame {
                                data_base64: b64,
                                timestamp,
                                playing: false,
                            },
                        );
                    }
                    continue;
                }

                if wake_gate.is_active() {
                    wake_gate.reset();
                }

                let res = trigger.process_frame(&frame_samples);

                if audio_monitor_count.load(Ordering::Acquire) > 0 {
                    level_counter = level_counter.wrapping_add(1);
                    if level_counter.is_multiple_of(4) {
                        IpcServer::broadcast_event(
                            &event_tx_clone,
                            0,
                            &DaemonEvent::AudioLevel {
                                rms: res.rms,
                                noise_floor: res.noise_floor,
                                virtual_source: use_virtual,
                                unavailable: false,
                            },
                        );
                    }
                }

                if res.started {
                    println!(
                        "[INFO] Sound trigger started (rms: {:.1}, noise: {:.1}, conf: {:.2})",
                        res.rms, res.noise_floor, res.confidence
                    );
                    utterance_samples.clear();
                    for pre_frame in preroll_buffer.drain(..) {
                        utterance_samples.extend(pre_frame);
                    }
                    utterance_samples.extend_from_slice(&frame_samples);
                    IpcServer::broadcast_event(
                        &event_tx_clone,
                        0,
                        &DaemonEvent::TriggerDetected {
                            trigger_type: "energy_peak".to_string(),
                            confidence: res.confidence,
                        },
                    );
                } else if res.state == trigger::TriggerState::Active {
                    utterance_samples.extend_from_slice(&frame_samples);
                } else if preamble_frames > 0 {
                    preroll_buffer.push_back(frame_samples.clone());
                    if preroll_buffer.len() > preamble_frames {
                        preroll_buffer.pop_front();
                    }
                }

                if res.ended {
                    println!(
                        "[INFO] Utterance finished ({} samples, continuation={}).",
                        utterance_samples.len(),
                        res.continued
                    );
                    if !res.continued {
                        preroll_buffer.clear();
                    }

                    if let Some(ref q) = test_query {
                        IpcServer::broadcast_event(
                            &event_tx_clone,
                            0,
                            &DaemonEvent::TextQuery { text: q.clone() },
                        );
                    } else if !utterance_samples.is_empty() {
                        let samples = std::mem::take(&mut utterance_samples);
                        let continued = res.continued;
                        if utterance_tx.try_send((samples, continued)).is_err() {
                            eprintln!("[WARN] Utterance encoder queue full; dropping chunk");
                        }
                    } else {
                        println!("[WARN] Trigger ended without captured audio");
                    }
                    utterance_samples.clear();
                    if utterance_samples.capacity() > 32768 {
                        utterance_samples.shrink_to(16384);
                    }
                }
            }
        }
    });

    let usb_event_tx = event_tx.clone();
    tokio::spawn(async move {
        let state_path = std::path::PathBuf::from("/run/victoria/usb-state.json");
        let mut last_raw = String::new();
        let mut was_mounted = false;
        let mut usb_interval = tokio::time::interval(Duration::from_secs(1));
        loop {
            usb_interval.tick().await;
            let path_clone = state_path.clone();
            let raw = tokio::task::spawn_blocking(move || std::fs::read_to_string(path_clone))
                .await
                .ok()
                .and_then(|res| res.ok())
                .unwrap_or_default();
            if raw.is_empty() {
                if was_mounted {
                    was_mounted = false;
                    last_raw.clear();
                    IpcServer::broadcast_event(
                        &usb_event_tx,
                        0,
                        &DaemonEvent::UsbStorageChanged {
                            mounted: false,
                            device: String::new(),
                            mount_point: String::new(),
                            doc_count: 0,
                            audio_count: 0,
                        },
                    );
                }
                continue;
            }
            if raw == last_raw {
                continue;
            }
            if let Ok(val) = serde_json::from_str::<serde_json::Value>(&raw) {
                last_raw = raw;
                let mounted = val
                    .get("mounted")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false);
                was_mounted = mounted;
                let device = val
                    .get("device")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let mount_point = val
                    .get("mount_point")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let doc_count = val.get("doc_count").and_then(|v| v.as_u64()).unwrap_or(0) as usize;
                let audio_count =
                    val.get("audio_count").and_then(|v| v.as_u64()).unwrap_or(0) as usize;
                IpcServer::broadcast_event(
                    &usb_event_tx,
                    0,
                    &DaemonEvent::UsbStorageChanged {
                        mounted,
                        device,
                        mount_point,
                        doc_count,
                        audio_count,
                    },
                );
            }
        }
    });

    server.run().await?;
    Ok(())
}
