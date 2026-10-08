//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

mod audio;
mod protocol;
mod server;
mod trigger;

use audio::{AudioDriver, VirtualAudioDriver};
use clap::Parser;
use protocol::DaemonEvent;
use server::IpcServer;
use std::net::SocketAddr;
use std::time::Duration;
use trigger::SoundTrigger;

#[derive(Parser, Debug)]
#[command(author, version, about = "Daqiao Audio & Trigger Daemon")]
struct Cli {
    #[arg(long, default_value = "127.0.0.1")]
    host: String,

    #[arg(long, default_value_t = 48123)]
    port: u16,

    #[arg(long, default_value_t = 2000.0)]
    threshold: f32,

    #[arg(long, default_value_t = 15)]
    silence_frames: usize,

    #[arg(long, default_value_t = 200)]
    pulse_interval: usize,

    #[arg(long)]
    test_query: Option<String>,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let cli = Cli::parse();
    let addr: SocketAddr = format!("{}:{}", cli.host, cli.port).parse()?;

    let server = IpcServer::new(addr);
    let event_tx = server.event_sender();

    // Start background audio processing and trigger pipeline
    let threshold = cli.threshold;
    let silence_frames = cli.silence_frames;
    let pulse_interval = cli.pulse_interval;
    let test_query = cli.test_query;
    let event_tx_clone = event_tx.clone();

    tokio::spawn(async move {
        let mut driver = VirtualAudioDriver::new(16000, 512, pulse_interval);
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
