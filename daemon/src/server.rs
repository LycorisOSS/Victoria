//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use crate::audio;
use crate::protocol::{BrainCommand, DaemonEvent};
use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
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
    audio_monitor_count: Arc<AtomicUsize>,
    wake_monitor_count: Arc<AtomicUsize>,
    wake_detected: Arc<AtomicBool>,
    playback_task: Arc<Mutex<Option<JoinHandle<()>>>>,
    playback_gen: Arc<AtomicU64>,
    playback_device: Arc<std::sync::RwLock<String>>,
    device_hints: Vec<String>,
    sample_rate: u32,
    channels: u16,
}

pub struct IpcServer {
    addr: SocketAddr,
    auth_token: Option<String>,
    tx_events: broadcast::Sender<DaemonEvent>,
    tx_audio_frames: broadcast::Sender<DaemonEvent>,
    is_playing: Arc<AtomicBool>,
    audio_monitor_count: Arc<AtomicUsize>,
    wake_monitor_count: Arc<AtomicUsize>,
    wake_detected: Arc<AtomicBool>,
    playback_task: Arc<Mutex<Option<JoinHandle<()>>>>,
    playback_gen: Arc<AtomicU64>,
    playback_device: Arc<std::sync::RwLock<String>>,
    device_hints: Vec<String>,
    sample_rate: u32,
    channels: u16,
}

impl IpcServer {
    pub fn new(
        addr: SocketAddr,
        auth_token: Option<String>,
        playback_device: String,
        device_hints: Vec<String>,
        sample_rate: u32,
        channels: u16,
    ) -> Self {
        let (tx_events, _) = broadcast::channel(512);
        let (tx_audio_frames, _) = broadcast::channel(128);
        Self {
            addr,
            auth_token,
            tx_events,
            tx_audio_frames,
            is_playing: Arc::new(AtomicBool::new(false)),
            audio_monitor_count: Arc::new(AtomicUsize::new(0)),
            wake_monitor_count: Arc::new(AtomicUsize::new(0)),
            wake_detected: Arc::new(AtomicBool::new(false)),
            playback_task: Arc::new(Mutex::new(None)),
            playback_gen: Arc::new(AtomicU64::new(0)),
            playback_device: Arc::new(std::sync::RwLock::new(playback_device)),
            device_hints,
            sample_rate,
            channels,
        }
    }

    pub fn event_sender(&self) -> broadcast::Sender<DaemonEvent> {
        self.tx_events.clone()
    }

    pub fn audio_frame_sender(&self) -> broadcast::Sender<DaemonEvent> {
        self.tx_audio_frames.clone()
    }

    pub fn playback_state(&self) -> Arc<AtomicBool> {
        self.is_playing.clone()
    }

    pub fn audio_monitor_count(&self) -> Arc<AtomicUsize> {
        self.audio_monitor_count.clone()
    }

    pub fn wake_monitor_count(&self) -> Arc<AtomicUsize> {
        self.wake_monitor_count.clone()
    }

    pub fn wake_detected(&self) -> Arc<AtomicBool> {
        self.wake_detected.clone()
    }

    pub async fn read_line_bounded_with_buf<R: AsyncBufReadExt + Unpin>(
        reader: &mut R,
        raw: &mut Vec<u8>,
        buf: &mut String,
        max_bytes: usize,
    ) -> Result<usize, std::io::Error> {
        buf.clear();
        loop {
            let available = reader.fill_buf().await?;
            if available.is_empty() {
                if !raw.is_empty() {
                    let taken = std::mem::take(raw);
                    let s = String::from_utf8(taken)
                        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
                    *buf = s;
                }
                return Ok(buf.len());
            }
            if let Some(pos) = available.iter().position(|&b| b == b'\n') {
                let take_len = pos + 1;
                if raw.len() + take_len > max_bytes {
                    raw.clear();
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::InvalidData,
                        "IPC message line exceeded maximum length limit",
                    ));
                }
                raw.extend_from_slice(&available[..take_len]);
                reader.consume(take_len);
                let taken = std::mem::take(raw);
                let s = String::from_utf8(taken)
                    .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
                *buf = s;
                return Ok(buf.len());
            } else {
                let take_len = available.len();
                if raw.len() + take_len > max_bytes {
                    raw.clear();
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::InvalidData,
                        "IPC message line exceeded maximum length limit",
                    ));
                }
                raw.extend_from_slice(available);
                reader.consume(take_len);
            }
        }
    }

    #[cfg(test)]
    pub async fn read_line_bounded<R: AsyncBufReadExt + Unpin>(
        reader: &mut R,
        buf: &mut String,
        max_bytes: usize,
    ) -> Result<usize, std::io::Error> {
        let mut raw = Vec::new();
        Self::read_line_bounded_with_buf(reader, &mut raw, buf, max_bytes).await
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
            audio_monitor_count: self.audio_monitor_count.clone(),
            wake_monitor_count: self.wake_monitor_count.clone(),
            wake_detected: self.wake_detected.clone(),
            playback_task: self.playback_task.clone(),
            playback_gen: self.playback_gen.clone(),
            playback_device: self.playback_device.clone(),
            device_hints: self.device_hints.clone(),
            sample_rate: self.sample_rate,
            channels: self.channels,
        });

        loop {
            let (stream, peer) = match listener.accept().await {
                Ok(pair) => pair,
                Err(e) => {
                    eprintln!("[WARN] IPC accept error: {e}");
                    tokio::time::sleep(std::time::Duration::from_millis(50)).await;
                    continue;
                }
            };
            println!("[INFO] Connection accepted from {peer}");
            let mut rx_events = self.tx_events.subscribe();
            let mut rx_audio_frames = self.tx_audio_frames.subscribe();
            let client_state = Arc::clone(&state);

            tokio::spawn(async move {
                if let Err(e) =
                    Self::handle_client(stream, &mut rx_events, &mut rx_audio_frames, client_state)
                        .await
                {
                    eprintln!("[ERROR] Error handling client {peer}: {e}");
                }
                println!("[INFO] Connection closed for {peer}");
            });
        }
    }

    async fn handle_client(
        stream: TcpStream,
        rx_events: &mut broadcast::Receiver<DaemonEvent>,
        rx_audio_frames: &mut broadcast::Receiver<DaemonEvent>,
        state: Arc<ServerState>,
    ) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let ServerState {
            tx_events,
            is_playing,
            auth_token,
            audio_monitor_count,
            wake_monitor_count,
            wake_detected,
            playback_task,
            playback_gen,
            playback_device,
            device_hints,
            sample_rate,
            channels,
        } = &*state;
        let (read_half, mut write_half) = stream.into_split();
        let mut reader = BufReader::new(read_half);
        let mut raw_buf = Vec::new();
        let mut line_buf = String::new();
        let mut authenticated = auth_token.is_none();
        let mut monitoring = false;
        let mut wake_streaming = false;
        let mut is_brain = false;

        // Handshake: Announce daemon ready
        let ready_msg = DaemonEvent::Ready {
            sample_rate: *sample_rate,
            channels: *channels,
        }
        .to_line()?;
        write_half.write_all(ready_msg.as_bytes()).await?;

        loop {
            tokio::select! {
                // Incoming commands from brain or gui client (bounded to 5MB to prevent memory exhaustion)
                read_res = Self::read_line_bounded_with_buf(&mut reader, &mut raw_buf, &mut line_buf, MAX_IPC_MESSAGE_BYTES) => {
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
                    let cmd = match BrainCommand::from_line(&line_buf) {
                        Ok(cmd) => cmd,
                        Err(e) => {
                            eprintln!("[WARN] Ignoring malformed IPC command: {e}");
                            line_buf.clear();
                            continue;
                        }
                    };
                    {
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
                                    println!("[INFO] Playing high-priority audio stream {stream_id} ({format})");
                                    let mut task_guard = playback_task.lock().await;
                                    if let Some(handle) = task_guard.take() {
                                        handle.abort();
                                        let _ = handle.await;
                                    }
                                    let my_gen = playback_gen.fetch_add(1, Ordering::SeqCst) + 1;
                                    is_playing.store(true, Ordering::SeqCst);
                                    let tx_done = tx_events.clone();
                                    let is_playing_done = is_playing.clone();
                                    let playback_gen_done = playback_gen.clone();
                                    let output_device = playback_device
                                        .read()
                                        .map(|g| g.clone())
                                        .unwrap_or_default();
                                    let pcm_rate = *sample_rate;
                                    let pcm_channels = *channels;

                                    let handle = tokio::spawn(async move {
                                        match BASE64_STANDARD.decode(&data_base64) {
                                            Ok(bytes) => {
                                                let mut cmd = tokio::process::Command::new("aplay");
                                                cmd.arg("-q").kill_on_drop(true);
                                                if format.eq_ignore_ascii_case("pcm") {
                                                    cmd.arg("-t")
                                                        .arg("raw")
                                                        .arg("-f")
                                                        .arg("S16_LE")
                                                        .arg("-r")
                                                        .arg(pcm_rate.to_string())
                                                        .arg("-c")
                                                        .arg(pcm_channels.to_string());
                                                }
                                                if !output_device.is_empty() {
                                                    cmd.arg("-D").arg(&output_device);
                                                }
                                                match cmd
                                                    .stdin(std::process::Stdio::piped())
                                                    .stderr(std::process::Stdio::piped())
                                                    .spawn()
                                                {
                                                    Ok(mut child) => {
                                                        if let Some(mut stdin) = child.stdin.take()
                                                        {
                                                            if let Err(e) =
                                                                stdin.write_all(&bytes).await
                                                            {
                                                                eprintln!(
                                                                    "[WARN] Failed to write audio stream {stream_id} to aplay: {e}"
                                                                );
                                                            }
                                                        }
                                                        match child.wait_with_output().await {
                                                            Ok(out) if !out.status.success() => {
                                                                let err_msg =
                                                                    String::from_utf8_lossy(
                                                                        &out.stderr,
                                                                    );
                                                                eprintln!(
                                                                    "[WARN] aplay exited with {} for {stream_id}: {}",
                                                                    out.status,
                                                                    err_msg.trim()
                                                                );
                                                            }
                                                            Err(e) => {
                                                                eprintln!(
                                                                    "[WARN] Failed waiting on aplay for {stream_id}: {e}"
                                                                );
                                                            }
                                                            Ok(_) => {}
                                                        }
                                                    }
                                                    Err(e) => {
                                                        eprintln!(
                                                            "[WARN] Failed to spawn aplay for {stream_id}: {e}"
                                                        );
                                                    }
                                                }
                                            }
                                            Err(e) => {
                                                eprintln!(
                                                    "[WARN] Failed to decode base64 audio for {stream_id}: {e}"
                                                );
                                            }
                                        }
                                        if playback_gen_done.load(Ordering::SeqCst) == my_gen {
                                            is_playing_done.store(false, Ordering::SeqCst);
                                            let _ = tx_done.send(DaemonEvent::PlaybackDone);
                                        }
                                    });
                                    *task_guard = Some(handle);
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
                                if enabled && !monitoring {
                                    monitoring = true;
                                    audio_monitor_count.fetch_add(1, Ordering::SeqCst);
                                } else if !enabled && monitoring {
                                    monitoring = false;
                                    audio_monitor_count.fetch_sub(1, Ordering::SeqCst);
                                }
                            }
                            BrainCommand::SetWakeMonitor { enabled } => {
                                if enabled && !wake_streaming {
                                    wake_streaming = true;
                                    wake_monitor_count.fetch_add(1, Ordering::SeqCst);
                                } else if !enabled && wake_streaming {
                                    wake_streaming = false;
                                    if wake_monitor_count.fetch_sub(1, Ordering::SeqCst) == 1 {
                                        wake_detected.store(false, Ordering::SeqCst);
                                    }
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
                                let mut task_guard = playback_task.lock().await;
                                if let Some(handle) = task_guard.take() {
                                    handle.abort();
                                    let _ = handle.await;
                                }
                                playback_gen.fetch_add(1, Ordering::SeqCst);
                                is_playing.store(false, Ordering::SeqCst);
                                let _ = tx_events.send(DaemonEvent::PlaybackDone);
                            }
                            BrainCommand::PlayTestTone => {
                                let mut task_guard = playback_task.lock().await;
                                if let Some(handle) = task_guard.take() {
                                    handle.abort();
                                    let _ = handle.await;
                                }
                                let my_gen = playback_gen.fetch_add(1, Ordering::SeqCst) + 1;
                                let device = playback_device
                                    .read()
                                    .map(|g| g.clone())
                                    .unwrap_or_default();
                                let is_playing_flag = is_playing.clone();
                                let playback_gen_done = playback_gen.clone();
                                let tx_events = tx_events.clone();
                                is_playing_flag.store(true, Ordering::SeqCst);
                                let handle = tokio::spawn(async move {
                                    let wav = audio::test_tone_wav();
                                    let mut cmd = tokio::process::Command::new("aplay");
                                    cmd.arg("-q")
                                        .stderr(std::process::Stdio::null())
                                        .kill_on_drop(true);
                                    if !device.is_empty() {
                                        cmd.arg("-D").arg(&device);
                                    }
                                    let success = match cmd.stdin(std::process::Stdio::piped()).spawn() {
                                        Ok(mut child) => {
                                            let mut wrote = true;
                                            if let Some(mut stdin) = child.stdin.take() {
                                                wrote = stdin.write_all(&wav).await.is_ok();
                                            }
                                            let ok = child
                                                .wait()
                                                .await
                                                .map(|status| status.success())
                                                .unwrap_or(false);
                                            wrote && ok
                                        }
                                        Err(e) => {
                                            println!("[WARN] Failed to play test tone on {device}: {e}");
                                            false
                                        }
                                    };
                                    if playback_gen_done.load(Ordering::SeqCst) == my_gen {
                                        is_playing_flag.store(false, Ordering::SeqCst);
                                        let _ = tx_events
                                            .send(DaemonEvent::TestToneResult { success });
                                        let _ = tx_events.send(DaemonEvent::PlaybackDone);
                                    }
                                });
                                *task_guard = Some(handle);
                            }
                            BrainCommand::SpeakTest { name, language } => {
                                let _ = tx_events.send(DaemonEvent::SpeakTest { name, language });
                            }
                            BrainCommand::ConfigUpdate(payload) => {
                                if let Some(ref dev) = payload.audio_playback_device {
                                    let trimmed = dev.trim();
                                    if !trimmed.is_empty() {
                                        let resolved = audio::detect_best_playback_device(
                                            trimmed,
                                            device_hints,
                                        );
                                        if let Ok(mut guard) = playback_device.write() {
                                            *guard = resolved;
                                        }
                                    }
                                }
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
                            BrainCommand::TextQuery { text } => {
                                let _ = tx_events.send(DaemonEvent::TextQuery { text });
                            }
                        }
                    }
                }
                line_buf.clear();
                }

                // Outgoing events broadcast from daemon (only after authentication)
                event_res = rx_events.recv(), if authenticated => {
                    match event_res {
                        Ok(event) => {
                            match event.to_line() {
                                Ok(line) => {
                                    if write_half.write_all(line.as_bytes()).await.is_err() {
                                        break;
                                    }
                                }
                                Err(e) => {
                                    eprintln!("[WARN] Failed to serialize IPC event: {e}");
                                }
                            }
                        }
                        Err(broadcast::error::RecvError::Lagged(n)) => {
                            eprintln!("[WARN] IPC client lagged {n} broadcast events");
                        }
                        Err(broadcast::error::RecvError::Closed) => {
                            break;
                        }
                    }
                }

                // Outgoing audio frames (only to authenticated brain clients)
                frame_res = rx_audio_frames.recv(), if authenticated && is_brain => {
                    match frame_res {
                        Ok(event) => {
                            match event.to_line() {
                                Ok(line) => {
                                    if write_half.write_all(line.as_bytes()).await.is_err() {
                                        break;
                                    }
                                }
                                Err(e) => {
                                    eprintln!("[WARN] Failed to serialize IPC audio frame: {e}");
                                }
                            }
                        }
                        Err(broadcast::error::RecvError::Lagged(n)) => {
                            eprintln!("[WARN] Brain IPC client lagged {n} audio frames");
                        }
                        Err(broadcast::error::RecvError::Closed) => {
                            break;
                        }
                    }
                }
            }
        }

        if monitoring {
            audio_monitor_count.fetch_sub(1, Ordering::SeqCst);
        }
        if wake_streaming && wake_monitor_count.fetch_sub(1, Ordering::SeqCst) == 1 {
            wake_detected.store(false, Ordering::SeqCst);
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

    #[tokio::test]
    async fn test_read_line_bounded_with_buf_survives_cancellation() {
        let (mut writer, reader) = tokio::io::duplex(64);
        let mut buf_reader = BufReader::new(reader);
        let mut raw_buf = Vec::new();
        let mut line = String::new();

        writer.write_all(b"{\"type\":\"play_").await.unwrap();
        let cancelled = tokio::time::timeout(
            std::time::Duration::from_millis(20),
            IpcServer::read_line_bounded_with_buf(&mut buf_reader, &mut raw_buf, &mut line, 1024),
        )
        .await;
        assert!(cancelled.is_err());
        assert!(!raw_buf.is_empty());

        writer.write_all(b"audio\"}\n").await.unwrap();
        let n = IpcServer::read_line_bounded_with_buf(&mut buf_reader, &mut raw_buf, &mut line, 1024)
            .await
            .unwrap();
        assert_eq!(n, line.len());
        assert_eq!(line, "{\"type\":\"play_audio\"}\n");
        assert!(raw_buf.is_empty());
    }
}
