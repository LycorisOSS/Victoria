//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use crate::protocol::{BrainCommand, DaemonEvent};
use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::broadcast;

pub struct IpcServer {
    addr: SocketAddr,
    auth_token: Option<String>,
    tx_events: broadcast::Sender<DaemonEvent>,
    is_playing: Arc<AtomicBool>,
}

impl IpcServer {
    pub fn new(addr: SocketAddr, auth_token: Option<String>) -> Self {
        let (tx_events, _) = broadcast::channel(128);
        Self {
            addr,
            auth_token,
            tx_events,
            is_playing: Arc::new(AtomicBool::new(false)),
        }
    }

    pub fn event_sender(&self) -> broadcast::Sender<DaemonEvent> {
        self.tx_events.clone()
    }

    pub fn playback_state(&self) -> Arc<AtomicBool> {
        self.is_playing.clone()
    }

    pub async fn run(self) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let listener = TcpListener::bind(self.addr).await?;
        println!("[INFO] IPC Server listening on {}", self.addr);
        if self.auth_token.is_none() {
            println!("[WARN] IPC Server running without auth token requirement");
        }

        loop {
            let (stream, peer) = listener.accept().await?;
            println!("[INFO] Connection accepted from {}", peer);
            let mut rx_events = self.tx_events.subscribe();
            let tx_events = self.tx_events.clone();
            let is_playing = self.is_playing.clone();
            let auth_token = self.auth_token.clone();

            tokio::spawn(async move {
                if let Err(e) =
                    Self::handle_client(stream, &mut rx_events, tx_events, is_playing, auth_token)
                        .await
                {
                    eprintln!("[ERROR] Error handling client {}: {}", peer, e);
                }
                println!("[INFO] Connection closed for {}", peer);
            });
        }
    }

    async fn handle_client(
        stream: TcpStream,
        rx_events: &mut broadcast::Receiver<DaemonEvent>,
        tx_events: broadcast::Sender<DaemonEvent>,
        is_playing: Arc<AtomicBool>,
        auth_token: Option<String>,
    ) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let (read_half, mut write_half) = stream.into_split();
        let mut reader = BufReader::new(read_half);
        let mut line_buf = String::new();
        let mut authenticated = auth_token.is_none();

        // Handshake: Announce daemon ready
        let ready_msg = DaemonEvent::Ready {
            sample_rate: 16000,
            channels: 1,
        }
        .to_line()?;
        write_half.write_all(ready_msg.as_bytes()).await?;

        loop {
            tokio::select! {
                // Incoming commands from brain or gui client
                read_res = reader.read_line(&mut line_buf) => {
                    let bytes_read = read_res?;
                    if bytes_read == 0 {
                        break;
                    }
                    if let Ok(cmd) = BrainCommand::from_line(&line_buf) {
                        if !authenticated {
                            match cmd {
                                BrainCommand::ClientHello { client, auth_token: client_token } => {
                                    if client_token.as_deref() == auth_token.as_deref() {
                                        authenticated = true;
                                        println!("[INFO] Authenticated and registered client: {}", client);
                                    } else {
                                        println!("[WARN] Unauthorized client connection attempt: {}", client);
                                        let auth_err = DaemonEvent::AuthError {
                                            message: "Invalid or missing auth_token".to_string(),
                                        }
                                        .to_line()?;
                                        let _ = write_half.write_all(auth_err.as_bytes()).await;
                                        break;
                                    }
                                }
                                _ => {
                                    println!("[WARN] Unauthenticated client sent command before handshake");
                                    let auth_err = DaemonEvent::AuthError {
                                        message: "Authentication required before sending commands".to_string(),
                                    }
                                    .to_line()?;
                                    let _ = write_half.write_all(auth_err.as_bytes()).await;
                                    break;
                                }
                            }
                        } else {
                            match cmd {
                                BrainCommand::ClientHello { client, .. } => {
                                    println!("[INFO] Registered client: {}", client);
                                }
                                BrainCommand::AssistantResponse { query, response, source, latency_ms } => {
                                    println!(
                                        "[INFO] Assistant response for '{}' [{}] ({:.1}ms): {}",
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
                                    if is_playing.compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst).is_err() {
                                        println!("[WARN] Audio stream {} dropped: playback already active", stream_id);
                                    } else {
                                        println!("[INFO] Received audio stream {} ({})", stream_id, format);
                                        let tx_done = tx_events.clone();
                                        let is_playing_done = is_playing.clone();

                                        tokio::spawn(async move {
                                            if let Ok(bytes) = BASE64_STANDARD.decode(&data_base64) {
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
                                            is_playing_done.store(false, Ordering::SeqCst);
                                            let _ = tx_done.send(DaemonEvent::PlaybackDone);
                                        });
                                    }
                                }
                            BrainCommand::MediaStatus {
                                is_configured,
                                is_playing: media_playing,
                                title,
                                artist,
                                album,
                                album_art_url,
                                progress_ms,
                                duration_ms,
                                volume_percent,
                                device_name,
                                access_token,
                            } => {
                                let _ = tx_events.send(DaemonEvent::MediaStatus {
                                    is_configured,
                                    is_playing: media_playing,
                                    title,
                                    artist,
                                    album,
                                    album_art_url,
                                    progress_ms,
                                    duration_ms,
                                    volume_percent,
                                    device_name,
                                    access_token,
                                });
                            }
                            BrainCommand::MediaCommand { action } => {
                                println!("[INFO] Media command received: {}", action);
                                let query_text = match action.as_str() {
                                    "play" => "resume music".to_string(),
                                    "pause" => "pause music".to_string(),
                                    "toggle" => "resume music".to_string(),
                                    "next" => "skip to next song".to_string(),
                                    "previous" => "play previous track".to_string(),
                                    _ => action,
                                };
                                let _ = tx_events.send(DaemonEvent::TextQuery { text: query_text });
                            }
                            BrainCommand::DeviceCommand { device_id, state } => {
                                println!("[INFO] SmartHome device command: {} -> {}", device_id, state);
                                let action_query = if state == "on" {
                                    format!("turn on {}", device_id)
                                } else if state == "off" {
                                    format!("turn off {}", device_id)
                                } else {
                                    format!("set {} to {}", device_id, state)
                                };
                                let _ = tx_events.send(DaemonEvent::TextQuery { text: action_query });
                            }
                            BrainCommand::DeviceStateChanged { id, state } => {
                                let _ = tx_events.send(DaemonEvent::DeviceStateChanged { id, state });
                            }
                            BrainCommand::ConfigUpdate {
                                user_name,
                                language,
                                llm_provider,
                                gemini_api_key,
                                openai_api_key,
                                openai_base_url,
                                openai_model,
                                ollama_endpoint,
                                ollama_model,
                                smarthome_provider,
                                ha_url,
                                ha_token,
                                spotify_client_id,
                                spotify_client_secret,
                                spotify_refresh_token,
                            } => {
                                println!("[INFO] Config update forwarded to brain");
                                let _ = tx_events.send(DaemonEvent::ConfigUpdate {
                                    user_name,
                                    language,
                                    llm_provider,
                                    gemini_api_key,
                                    openai_api_key,
                                    openai_base_url,
                                    openai_model,
                                    ollama_endpoint,
                                    ollama_model,
                                    smarthome_provider,
                                    ha_url,
                                    ha_token,
                                    spotify_client_id,
                                    spotify_client_secret,
                                    spotify_refresh_token,
                                });
                            }
                            BrainCommand::StartOAuth { provider } => {
                                println!("[INFO] Start OAuth request for {}", provider);
                                let _ = tx_events.send(DaemonEvent::StartOAuth { provider });
                            }
                            BrainCommand::ConfigResponse { success, message } => {
                                let _ = tx_events.send(DaemonEvent::ConfigResponse { success, message });
                            }
                            BrainCommand::OAuthPrompt {
                                provider,
                                user_code,
                                verification_url,
                                expires_in,
                            } => {
                                let _ = tx_events.send(DaemonEvent::OAuthPrompt {
                                    provider,
                                    user_code,
                                    verification_url,
                                    expires_in,
                                });
                            }
                            BrainCommand::OAuthSuccess { provider } => {
                                println!("[INFO] OAuth succeeded for {}", provider);
                                let _ = tx_events.send(DaemonEvent::OAuthSuccess { provider });
                            }
                        }
                    }
                }
                line_buf.clear();
                }

                // Outgoing events broadcast from daemon (only after authentication)
                event_res = rx_events.recv(), if authenticated => {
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
