//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use crate::protocol::{BrainCommand, DaemonEvent};
use std::net::SocketAddr;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::broadcast;

pub struct IpcServer {
    addr: SocketAddr,
    tx_events: broadcast::Sender<DaemonEvent>,
}

impl IpcServer {
    pub fn new(addr: SocketAddr) -> Self {
        let (tx_events, _) = broadcast::channel(128);
        Self { addr, tx_events }
    }

    pub fn event_sender(&self) -> broadcast::Sender<DaemonEvent> {
        self.tx_events.clone()
    }

    pub async fn run(self) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let listener = TcpListener::bind(self.addr).await?;
        println!("[IPC Server] Listening on {}", self.addr);

        loop {
            let (stream, peer) = listener.accept().await?;
            println!("[IPC Server] Connection accepted from {}", peer);
            let mut rx_events = self.tx_events.subscribe();
            let tx_events = self.tx_events.clone();

            tokio::spawn(async move {
                if let Err(e) = Self::handle_client(stream, &mut rx_events, tx_events).await {
                    eprintln!("[IPC Server] Error handling client {}: {}", peer, e);
                }
                println!("[IPC Server] Connection closed for {}", peer);
            });
        }
    }

    async fn handle_client(
        stream: TcpStream,
        rx_events: &mut broadcast::Receiver<DaemonEvent>,
        tx_events: broadcast::Sender<DaemonEvent>,
    ) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let (read_half, mut write_half) = stream.into_split();
        let mut reader = BufReader::new(read_half);
        let mut line_buf = String::new();

        // Handshake: Announce daemon ready
        let ready_msg = DaemonEvent::Ready {
            sample_rate: 16000,
            channels: 1,
        }
        .to_line()?;
        write_half.write_all(ready_msg.as_bytes()).await?;

        loop {
            tokio::select! {
                // Incoming commands from brain client
                read_res = reader.read_line(&mut line_buf) => {
                    let bytes_read = read_res?;
                    if bytes_read == 0 {
                        break;
                    }
                    if let Ok(cmd) = BrainCommand::from_line(&line_buf) {
                        match cmd {
                            BrainCommand::ClientHello { client } => {
                                println!("[IPC Server] Registered client: {}", client);
                            }
                            BrainCommand::AssistantResponse { query, response, source, latency_ms } => {
                                println!(
                                    "[IPC Server] Received response for '{}' [{}] ({}ms): {}",
                                    query, source, latency_ms, response
                                );
                                let _ = tx_events.send(DaemonEvent::AssistantResponse {
                                    query,
                                    response,
                                    source,
                                    latency_ms,
                                });
                            }
                            BrainCommand::Ping => {
                                let pong = DaemonEvent::Pong.to_line()?;
                                write_half.write_all(pong.as_bytes()).await?;
                            }
                            BrainCommand::PlayAudio { stream_id, format, data_base64 } => {
                                println!("[IPC Server] Received audio stream {} ({})", stream_id, format);
                                let tx_done = tx_events.clone();
                                tokio::spawn(async move {
                                    use base64::Engine;
                                    if let Ok(bytes) = base64::engine::general_purpose::STANDARD.decode(&data_base64) {
                                        if let Ok(mut child) = tokio::process::Command::new("aplay")
                                            .arg("-q")
                                            .stdin(std::process::Stdio::piped())
                                            .spawn()
                                        {
                                            if let Some(mut stdin) = child.stdin.take() {
                                                let _ = stdin.write_all(&bytes).await;
                                            }
                                            let _ = child.wait().await;
                                        }
                                    }
                                    let _ = tx_done.send(DaemonEvent::PlaybackDone);
                                });
                            }
                        }
                    }
                    line_buf.clear();
                }

                // Outgoing events broadcast from daemon
                event_res = rx_events.recv() => {
                    if let Ok(event) = event_res {
                        let line = event.to_line()?;
                        write_half.write_all(line.as_bytes()).await?;
                    }
                }
            }
        }

        Ok(())
    }
}
