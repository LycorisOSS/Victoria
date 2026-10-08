//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

mod audio;
mod config;
mod protocol;
mod server;
mod trigger;

use audio::{AudioDriver, VirtualAudioDriver};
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
    let sample_rate = audio_cfg.sample_rate;

    let addr: SocketAddr = format!("{}:{}", host, port).parse()?;

    let server = IpcServer::new(addr);
    let event_tx = server.event_sender();

    // Start background audio processing and trigger pipeline
    let test_query = cli.test_query;
    let event_tx_clone = event_tx.clone();

    tokio::spawn(async move {
        let mut driver = VirtualAudioDriver::new(sample_rate, 512, pulse_interval);
        let mut trigger = SoundTrigger::new(threshold, silence_frames);
        let mut interval = tokio::time::interval(Duration::from_millis(32));

        loop {
            interval.tick().await;

            if let Some(samples) = driver.next_frame() {
                let (_state, started, ended) = trigger.process_frame(&samples);

                if started {
                    println!("[Audio Daemon] Sound trigger started!");
                    let _ = event_tx_clone.send(DaemonEvent::TriggerDetected {
                        trigger_type: "energy_peak".to_string(),
                        confidence: 0.95,
                    });
                }

                if ended {
                    println!("[Audio Daemon] Utterance finished (silence detected).");
                    let query = test_query
                        .clone()
                        .unwrap_or_else(|| "what time is it".to_string());
                    let _ = event_tx_clone.send(DaemonEvent::TextQuery { text: query });
                }
            }
        }
    });

    server.run().await?;
    Ok(())
}
