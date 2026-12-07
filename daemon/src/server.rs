//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use crate::audio;
use crate::protocol::{BrainCommand, DaemonEvent};
use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{broadcast, Mutex};
use tokio::task::JoinHandle;

pub const MAX_IPC_MESSAGE_BYTES: usize = 5 * 1024 * 1024;

struct ServerState {
    tx_events: broadcast::Sender<DaemonEvent>,
    is_playing: Arc<AtomicBool>,
    auth_token: Option<String>,
    audio_monitor: Arc<AtomicBool>,
    wake_monitor: Arc<AtomicBool>,
    wake_detected: Arc<AtomicBool>,
    playback_task: Arc<Mutex<Option<JoinHandle<()>>>>,
    playback_device: String,
}

pub struct IpcServer {
    addr: SocketAddr,
    auth_token: Option<String>,
    tx_events: broadcast::Sender<DaemonEvent>,
    is_playing: Arc<AtomicBool>,
    audio_monitor: Arc<AtomicBool>,
    wake_monitor: Arc<AtomicBool>,
    wake_detected: Arc<AtomicBool>,
    playback_task: Arc<Mutex<Option<JoinHandle<()>>>>,
    playback_device: String,
}

impl IpcServer {
    pub fn new(addr: SocketAddr, auth_token: Option<String>, playback_device: String) -> Self {
        let (tx_events, _) = broadcast::channel(128);
        Self {
            addr,
            auth_token,
            tx_events,
            is_playing: Arc::new(AtomicBool::new(false)),
            audio_monitor: Arc::new(AtomicBool::new(false)),
            wake_monitor: Arc::new(AtomicBool::new(false)),
            wake_detected: Arc::new(AtomicBool::new(false)),
            playback_task: Arc::new(Mutex::new(None)),
            playback_device,
        }
    }

    pub fn event_sender(&self) -> broadcast::Sender<DaemonEvent> {
        self.tx_events.clone()
    }

    pub fn playback_state(&self) -> Arc<AtomicBool> {
        self.is_playing.clone()
    }

    pub fn audio_monitor(&self) -> Arc<AtomicBool> {
        self.audio_monitor.clone()
    }

    pub fn wake_monitor(&self) -> Arc<AtomicBool> {
        self.wake_monitor.clone()
    }

    pub fn wake_detected(&self) -> Arc<AtomicBool> {
        self.wake_detected.clone()
    }

    pub async fn read_line_bounded<R: AsyncBufReadExt + Unpin>(
        reader: &mut R,
        buf: &mut String,
        max_bytes: usize,
    ) -> Result<usize, std::io::Error> {
        buf.clear();
        let mut total_read = 0;
        loop {
            let available = reader.fill_buf().await?;
            if available.is_empty() {
                return Ok(total_read);
            }
            if let Some(pos) = available.iter().position(|&b| b == b'\n') {
                let take_len = pos + 1;
                if total_read + take_len > max_bytes {
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::InvalidData,
                        "IPC message line exceeded maximum length limit",
                    ));
                }
                let s = std::str::from_utf8(&available[..take_len])
                    .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
                buf.push_str(s);
                reader.consume(take_len);
                total_read += take_len;
                return Ok(total_read);
            } else {
                let take_len = available.len();
                if total_read + take_len > max_bytes {
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::InvalidData,
                        "IPC message line exceeded maximum length limit",
                    ));
                }
                let s = std::str::from_utf8(available)
                    .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
                buf.push_str(s);
                reader.consume(take_len);
                total_read += take_len;
            }
        }
    }

    pub async fn run(self) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let listener = TcpListener::bind(self.addr).await?;
        println!("[INFO] IPC Server listening on {}", self.addr);
        if self.auth_token.is_none() {
            println!("[WARN] IPC Server running without auth token requirement");
        }

        let state = Arc::new(ServerState {
            tx_events: self.tx_events.clone(),
            is_playing: self.is_playing.clone(),
            auth_token: self.auth_token.clone(),
            audio_monitor: self.audio_monitor.clone(),
            wake_monitor: self.wake_monitor.clone(),
            wake_detected: self.wake_detected.clone(),
            playback_task: self.playback_task.clone(),
            playback_device: self.playback_device.clone(),
        });

        loop {
            let (stream, peer) = listener.accept().await?;
            println!("[INFO] Connection accepted from {peer}");
            let mut rx_events = self.tx_events.subscribe();
            let client_state = Arc::clone(&state);

            tokio::spawn(async move {
                if let Err(e) = Self::handle_client(stream, &mut rx_events, client_state).await {
                    eprintln!("[ERROR] Error handling client {peer}: {e}");
                }
                println!("[INFO] Connection closed for {peer}");
            });
        }
    }

    async fn handle_client(
        stream: TcpStream,
        rx_events: &mut broadcast::Receiver<DaemonEvent>,
        state: Arc<ServerState>,
    ) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let ServerState {
            tx_events,
            is_playing,
            auth_token,
            audio_monitor,
            wake_monitor,
            wake_detected,
            playback_task,
            playback_device,
        } = &*state;
        let (read_half, mut write_half) = stream.into_split();
        let mut reader = BufReader::new(read_half);
        let mut line_buf = String::new();
        let mut authenticated = auth_token.is_none();
        let mut monitoring = false;
        let mut wake_streaming = false;
        let mut is_brain = false;

        // Handshake: Announce daemon ready
        let ready_msg = DaemonEvent::Ready {
            sample_rate: 16000,
            channels: 1,
        }
        .to_line()?;
        write_half.write_all(ready_msg.as_bytes()).await?;

        loop {
            tokio::select! {
                // Incoming commands from brain or gui client (bounded to 5MB to prevent memory exhaustion)
                read_res = Self::read_line_bounded(&mut reader, &mut line_buf, MAX_IPC_MESSAGE_BYTES) => {
                    let bytes_read = match read_res {
                        Ok(n) => n,
                        Err(e) => {
                            eprintln!("[WARN] Closing client connection due to IPC read error: {e}");
                            break;
                        }
                    };
                    if bytes_read == 0 {
                        break;
                    }
                    if let Ok(cmd) = BrainCommand::from_line(&line_buf) {
                        if !authenticated {
                            match cmd {
                                BrainCommand::ClientHello { client, auth_token: client_token } => {
                                    if client_token.as_deref() == auth_token.as_deref() {
                                        authenticated = true;
                                        is_brain = client == "daqiao-brain";
                                        println!("[INFO] Authenticated and registered client: {client}");
                                    } else {
                                        println!("[WARN] Unauthorized client connection attempt: {client}");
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
                                    is_brain = client == "daqiao-brain";
                                    println!("[INFO] Registered client: {client}");
                                }
                                BrainCommand::AssistantResponse { query, response, source, latency_ms } => {
                                    println!(
                                        "[INFO] Assistant response for '{query}' [{source}] ({latency_ms:.1}ms): {response}"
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
                                        println!("[WARN] Audio stream {stream_id} dropped: playback already active");
                                    } else {
                                        println!("[INFO] Received audio stream {stream_id} ({format})");
                                        let tx_done = tx_events.clone();
                                        let is_playing_done = is_playing.clone();
                                        let output_device = playback_device.clone();

                                        let handle = tokio::spawn(async move {
                                            if let Ok(bytes) = BASE64_STANDARD.decode(&data_base64) {
                                                let mut cmd = tokio::process::Command::new("aplay");
                                                cmd.arg("-q").kill_on_drop(true);
                                                if !output_device.is_empty() {
                                                    cmd.arg("-D").arg(&output_device);
                                                }
                                                if let Ok(mut child) = cmd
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
                                        *playback_task.lock().await = Some(handle);
                                    }
                                }
                            BrainCommand::MediaStatus {
                                is_configured,
                                is_playing: media_playing,
                                current_track,
                                progress_ms,
                                volume_percent,
                                device_name,
                                device_id,
                                access_token,
                            } => {
                                let _ = tx_events.send(DaemonEvent::MediaStatus {
                                    is_configured,
                                    is_playing: media_playing,
                                    current_track,
                                    progress_ms,
                                    volume_percent,
                                    device_name,
                                    device_id,
                                    access_token,
                                });
                            }
                            BrainCommand::MediaCommand { action } => {
                                println!("[INFO] Media command received: {action}");
                                let _ = tx_events.send(DaemonEvent::MediaCommand { action });
                            }
                            BrainCommand::DeviceCommand { device_id, state, brightness } => {
                                println!("[INFO] SmartHome device command: {device_id} -> {state}");
                                let _ = tx_events.send(DaemonEvent::DeviceCommand {
                                    device_id,
                                    state,
                                    brightness,
                                });
                            }
                            BrainCommand::DeviceStateChanged { id, state, attributes } => {
                                let _ = tx_events.send(DaemonEvent::DeviceStateChanged {
                                    id,
                                    state,
                                    attributes,
                                });
                            }
                            BrainCommand::DeviceList { devices } => {
                                let _ = tx_events.send(DaemonEvent::DeviceList { devices });
                            }
                            BrainCommand::GetDevices => {
                                let _ = tx_events.send(DaemonEvent::GetDevices);
                            }
                            BrainCommand::GetMediaStatus => {
                                let _ = tx_events.send(DaemonEvent::GetMediaStatus);
                            }
                            BrainCommand::GetTimers => {
                                let _ = tx_events.send(DaemonEvent::GetTimers);
                            }
                            BrainCommand::TimerUpdate { timers } => {
                                let _ = tx_events.send(DaemonEvent::TimerUpdate { timers });
                            }
                            BrainCommand::TimerCommand { action, id, seconds } => {
                                let _ = tx_events.send(DaemonEvent::TimerCommand {
                                    action,
                                    id,
                                    seconds,
                                });
                            }
                            BrainCommand::SetAudioMonitor { enabled } => {
                                monitoring = enabled;
                                audio_monitor.store(enabled, Ordering::Relaxed);
                            }
                            BrainCommand::SetWakeMonitor { enabled } => {
                                wake_streaming = enabled;
                                wake_monitor.store(enabled, Ordering::Relaxed);
                                if !enabled {
                                    wake_detected.store(false, Ordering::Relaxed);
                                }
                            }
                            BrainCommand::WakeDetected { confidence } => {
                                println!(
                                    "[INFO] Wake word detected (confidence: {confidence:.2})"
                                );
                                wake_detected.store(true, Ordering::SeqCst);
                            }
                            BrainCommand::UtteranceRejected => {
                                let _ = tx_events.send(DaemonEvent::UtteranceRejected);
                            }
                            BrainCommand::StopAudio => {
                                if let Some(handle) = playback_task.lock().await.take() {
                                    handle.abort();
                                }
                                is_playing.store(false, Ordering::SeqCst);
                                let _ = tx_events.send(DaemonEvent::PlaybackDone);
                            }
                            BrainCommand::PlayTestTone => {
                                if let Some(handle) = playback_task.lock().await.take() {
                                    handle.abort();
                                }
                                let device = playback_device.clone();
                                let is_playing_flag = is_playing.clone();
                                let tx_events = tx_events.clone();
                                is_playing_flag.store(true, Ordering::SeqCst);
                                let handle = tokio::task::spawn_blocking(move || {
                                    let success = audio::play_test_tone(&device);
                                    is_playing_flag.store(false, Ordering::SeqCst);
                                    let _ = tx_events
                                        .send(DaemonEvent::TestToneResult { success });
                                });
                                *playback_task.lock().await = Some(handle);
                            }
                            BrainCommand::SpeakTest { name, language } => {
                                let _ = tx_events.send(DaemonEvent::SpeakTest { name, language });
                            }
                            BrainCommand::ConfigUpdate(payload) => {
                                println!("[INFO] Config update forwarded to brain");
                                let _ = tx_events.send(DaemonEvent::ConfigUpdate(payload));
                            }
                            BrainCommand::StartOAuth { provider } => {
                                println!("[INFO] Start OAuth request for {provider}");
                                let _ = tx_events.send(DaemonEvent::StartOAuth { provider });
                            }
                            BrainCommand::ConfigResponse { success, message } => {
                                let _ = tx_events.send(DaemonEvent::ConfigResponse { success, message });
                            }
                            BrainCommand::OAuthPrompt {
                                provider,
                                user_code,
                                verification_url,
                                companion_url,
                                redirect_uri,
                                expires_in,
                            } => {
                                let _ = tx_events.send(DaemonEvent::OAuthPrompt {
                                    provider,
                                    user_code,
                                    verification_url,
                                    companion_url,
                                    redirect_uri,
                                    expires_in,
                                });
                            }
                            BrainCommand::OAuthCallback {
                                provider,
                                callback_url,
                            } => {
                                let _ = tx_events.send(DaemonEvent::OAuthCallback {
                                    provider,
                                    callback_url,
                                });
                            }
                            BrainCommand::OAuthSuccess { provider } => {
                                println!("[INFO] OAuth succeeded for {provider}");
                                let _ = tx_events.send(DaemonEvent::OAuthSuccess { provider });
                            }
                            BrainCommand::StartSetupPortal { page } => {
                                let _ = tx_events.send(DaemonEvent::StartSetupPortal { page });
                            }
                            BrainCommand::StopSetupPortal => {
                                let _ = tx_events.send(DaemonEvent::StopSetupPortal);
                            }
                            BrainCommand::SetupPortalStatus { active, url } => {
                                let _ = tx_events.send(DaemonEvent::SetupPortalStatus { active, url });
                            }
                            BrainCommand::WakeEnrollStart { phrase } => {
                                let _ = tx_events.send(DaemonEvent::WakeEnrollStart { phrase });
                            }
                            BrainCommand::WakeEnrollStop => {
                                let _ = tx_events.send(DaemonEvent::WakeEnrollStop);
                            }
                            BrainCommand::WakeEnrollStatus {
                                step,
                                total,
                                prompt,
                                heard,
                                learned_alias,
                                done,
                            } => {
                                let _ = tx_events.send(DaemonEvent::WakeEnrollStatus {
                                    step,
                                    total,
                                    prompt,
                                    heard,
                                    learned_alias,
                                    done,
                                });
                            }
                            BrainCommand::UsbStorageChanged {
                                mounted,
                                device,
                                mount_point,
                                doc_count,
                                audio_count,
                            } => {
                                let _ = tx_events.send(DaemonEvent::UsbStorageChanged {
                                    mounted,
                                    device,
                                    mount_point,
                                    doc_count,
                                    audio_count,
                                });
                            }
                            BrainCommand::GetUsbStatus => {
                                let _ = tx_events.send(DaemonEvent::GetUsbStatus);
                            }
                            BrainCommand::DocumentsImport => {
                                let _ = tx_events.send(DaemonEvent::DocumentsImport);
                            }
                            BrainCommand::DocumentsList => {
                                let _ = tx_events.send(DaemonEvent::DocumentsList);
                            }
                            BrainCommand::Documents { documents } => {
                                let _ = tx_events.send(DaemonEvent::Documents { documents });
                            }
                            BrainCommand::DocumentGet { id } => {
                                let _ = tx_events.send(DaemonEvent::DocumentGet { id });
                            }
                            BrainCommand::DocumentContent {
                                id,
                                title,
                                source_path,
                                pages,
                            } => {
                                let _ = tx_events.send(DaemonEvent::DocumentContent {
                                    id,
                                    title,
                                    source_path,
                                    pages,
                                });
                            }
                            BrainCommand::DownloadBinary { id } => {
                                let _ = tx_events.send(DaemonEvent::DownloadBinary { id });
                            }
                            BrainCommand::DownloadBinaryStatus {
                                id,
                                state,
                                progress,
                                speed_bps,
                                message,
                            } => {
                                let _ = tx_events.send(DaemonEvent::DownloadBinaryStatus {
                                    id,
                                    state,
                                    progress,
                                    speed_bps,
                                    message,
                                });
                            }
                            BrainCommand::KodiCommand { action } => {
                                let _ = tx_events.send(DaemonEvent::KodiCommand { action });
                            }
                        }
                    }
                }
                line_buf.clear();
                }

                // Outgoing events broadcast from daemon (only after authentication)
                event_res = rx_events.recv(), if authenticated => {
                    if let Ok(event) = event_res {
                        if is_brain || !matches!(event, DaemonEvent::AudioFrame { .. }) {
                            let line = event.to_line()?;
                            write_half.write_all(line.as_bytes()).await?;
                        }
                    }
                }
            }
        }

        if monitoring {
            audio_monitor.store(false, Ordering::Relaxed);
        }
        if wake_streaming {
            wake_monitor.store(false, Ordering::Relaxed);
            wake_detected.store(false, Ordering::Relaxed);
        }

        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[tokio::test]
    async fn test_read_line_bounded_success() {
        let data = b"hello world\nsecond line\n";
        let mut cursor = BufReader::new(Cursor::new(data));
        let mut line = String::new();
        let n = IpcServer::read_line_bounded(&mut cursor, &mut line, 1024)
            .await
            .unwrap();
        assert_eq!(n, 12);
        assert_eq!(line, "hello world\n");
    }

    #[tokio::test]
    async fn test_read_line_bounded_exceeds_limit() {
        let data = b"this is a very long line without newline";
        let mut cursor = BufReader::new(Cursor::new(data));
        let mut line = String::new();
        let res = IpcServer::read_line_bounded(&mut cursor, &mut line, 10).await;
        assert!(res.is_err());
        assert_eq!(res.unwrap_err().kind(), std::io::ErrorKind::InvalidData);
    }
}
