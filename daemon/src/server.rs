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
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{broadcast, mpsc, Mutex, Semaphore};
use tokio::task::JoinHandle;

pub const MAX_IPC_MESSAGE_BYTES: usize = 5 * 1024 * 1024;
const MAX_IPC_CLIENTS: usize = 32;
const IPC_WRITE_TIMEOUT: Duration = Duration::from_secs(5);
const IPC_AUTH_TIMEOUT: Duration = Duration::from_secs(10);
const PLAYBACK_QUEUE_CAPACITY: usize = 32;
const PLAYBACK_NEXT_CHUNK_TIMEOUT: Duration = Duration::from_secs(15);

pub type BroadcastLine = (u64, Arc<str>);

struct PlaybackChunk {
    stream_id: String,
    format: String,
    data_base64: String,
    more: bool,
}

struct PlaybackSession {
    handle: JoinHandle<()>,
    tx: Option<mpsc::Sender<PlaybackChunk>>,
}

impl PlaybackSession {
    async fn abort(self) {
        drop(self.tx);
        self.handle.abort();
        let _ = self.handle.await;
    }
}

struct ActiveAplay {
    child: tokio::process::Child,
    stdin: Option<tokio::process::ChildStdin>,
    stderr_task: JoinHandle<Vec<u8>>,
    sample_rate: u32,
    channels: u16,
    last_stream_id: String,
}

impl Drop for ActiveAplay {
    fn drop(&mut self) {
        self.stderr_task.abort();
    }
}

impl ActiveAplay {
    fn spawn(
        output_device: &str,
        sample_rate: u32,
        channels: u16,
        stream_id: &str,
    ) -> Result<Self, std::io::Error> {
        let mut cmd = tokio::process::Command::new("aplay");
        cmd.arg("-q")
            .arg("-t")
            .arg("raw")
            .arg("-f")
            .arg("S16_LE")
            .arg("-r")
            .arg(sample_rate.to_string())
            .arg("-c")
            .arg(channels.to_string())
            .stdout(std::process::Stdio::null())
            .kill_on_drop(true);
        if !output_device.is_empty() {
            cmd.arg("-D").arg(output_device);
        }
        let mut child = cmd
            .stdin(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .spawn()?;
        let stdin = child.stdin.take();
        let stderr_opt = child.stderr.take();
        let stderr_task = tokio::spawn(async move {
            let mut captured = Vec::new();
            if let Some(stderr) = stderr_opt {
                let mut limited = stderr.take(8192);
                let _ = limited.read_to_end(&mut captured).await;
                let mut rest = limited.into_inner();
                let _ = tokio::io::copy(&mut rest, &mut tokio::io::sink()).await;
            }
            captured
        });
        Ok(Self {
            child,
            stdin,
            stderr_task,
            sample_rate,
            channels,
            last_stream_id: stream_id.to_string(),
        })
    }

    async fn write_pcm(&mut self, pcm: &[u8], stream_id: &str) -> Result<(), std::io::Error> {
        self.last_stream_id.clear();
        self.last_stream_id.push_str(stream_id);
        if let Some(stdin) = self.stdin.as_mut() {
            stdin.write_all(pcm).await
        } else {
            Err(std::io::Error::new(
                std::io::ErrorKind::BrokenPipe,
                "aplay stdin already closed",
            ))
        }
    }

    async fn finish(mut self) {
        self.stdin.take();
        let status = self.child.wait().await;
        let captured_stderr = (&mut self.stderr_task).await.unwrap_or_default();
        match status {
            Ok(s) if !s.success() => {
                let err_msg = String::from_utf8_lossy(&captured_stderr);
                eprintln!(
                    "[WARN] aplay exited with {s} for {}: {}",
                    self.last_stream_id,
                    err_msg.trim()
                );
            }
            Err(e) => {
                eprintln!(
                    "[WARN] Failed waiting on aplay for {}: {e}",
                    self.last_stream_id
                );
            }
            Ok(_) => {}
        }
    }
}

async fn play_oneshot_aplay(output_device: &str, bytes: Vec<u8>, stream_id: &str) {
    let mut cmd = tokio::process::Command::new("aplay");
    cmd.arg("-q")
        .stdout(std::process::Stdio::null())
        .kill_on_drop(true);
    if !output_device.is_empty() {
        cmd.arg("-D").arg(output_device);
    }
    match cmd
        .stdin(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .spawn()
    {
        Ok(mut child) => {
            let stdin_opt = child.stdin.take();
            let stderr_opt = child.stderr.take();
            let stream_id_write = stream_id.to_string();
            let write_fut = async move {
                if let Some(mut stdin) = stdin_opt {
                    if let Err(e) = stdin.write_all(&bytes).await {
                        eprintln!(
                            "[WARN] Failed to write audio stream {stream_id_write} to aplay: {e}"
                        );
                    }
                }
                drop(bytes);
            };
            let stderr_fut = async move {
                let mut captured = Vec::new();
                if let Some(stderr) = stderr_opt {
                    let mut limited = stderr.take(8192);
                    let _ = limited.read_to_end(&mut captured).await;
                    let mut rest = limited.into_inner();
                    let _ = tokio::io::copy(&mut rest, &mut tokio::io::sink()).await;
                }
                captured
            };
            let (_, captured_stderr) = tokio::join!(write_fut, stderr_fut);
            match child.wait().await {
                Ok(status) if !status.success() => {
                    let err_msg = String::from_utf8_lossy(&captured_stderr);
                    eprintln!(
                        "[WARN] aplay exited with {status} for {stream_id}: {}",
                        err_msg.trim()
                    );
                }
                Err(e) => {
                    eprintln!("[WARN] Failed waiting on aplay for {stream_id}: {e}");
                }
                Ok(_) => {}
            }
        }
        Err(e) => {
            eprintln!("[WARN] Failed to spawn aplay for {stream_id}: {e}");
        }
    }
}

struct MonitorGuard {
    monitoring: bool,
    wake_streaming: bool,
    audio_monitor_count: Arc<AtomicUsize>,
    wake_monitor_count: Arc<AtomicUsize>,
    wake_detected: Arc<AtomicBool>,
}

impl Drop for MonitorGuard {
    fn drop(&mut self) {
        if self.monitoring {
            self.audio_monitor_count.fetch_sub(1, Ordering::SeqCst);
        }
        if self.wake_streaming && self.wake_monitor_count.fetch_sub(1, Ordering::SeqCst) == 1 {
            self.wake_detected.store(false, Ordering::SeqCst);
        }
    }
}

struct ServerState {
    tx_events: broadcast::Sender<BroadcastLine>,
    tx_audio_frames: broadcast::Sender<BroadcastLine>,
    next_client_id: AtomicU64,
    is_playing: Arc<AtomicBool>,
    auth_token: Option<String>,
    audio_monitor_count: Arc<AtomicUsize>,
    wake_monitor_count: Arc<AtomicUsize>,
    wake_detected: Arc<AtomicBool>,
    clear_holdoff: Arc<AtomicBool>,
    cancel_capture: Arc<AtomicBool>,
    playback_task: Arc<Mutex<Option<PlaybackSession>>>,
    playback_gen: Arc<AtomicU64>,
    playback_device: Arc<std::sync::RwLock<String>>,
    device_hints: Vec<String>,
    sample_rate: u32,
    channels: u16,
}

pub struct IpcServer {
    addr: SocketAddr,
    auth_token: Option<String>,
    tx_events: broadcast::Sender<BroadcastLine>,
    tx_audio_frames: broadcast::Sender<BroadcastLine>,
    is_playing: Arc<AtomicBool>,
    audio_monitor_count: Arc<AtomicUsize>,
    wake_monitor_count: Arc<AtomicUsize>,
    wake_detected: Arc<AtomicBool>,
    clear_holdoff: Arc<AtomicBool>,
    cancel_capture: Arc<AtomicBool>,
    playback_task: Arc<Mutex<Option<PlaybackSession>>>,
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
            clear_holdoff: Arc::new(AtomicBool::new(false)),
            cancel_capture: Arc::new(AtomicBool::new(false)),
            playback_task: Arc::new(Mutex::new(None)),
            playback_gen: Arc::new(AtomicU64::new(0)),
            playback_device: Arc::new(std::sync::RwLock::new(playback_device)),
            device_hints,
            sample_rate,
            channels,
        }
    }

    pub fn broadcast_event(
        tx: &broadcast::Sender<BroadcastLine>,
        sender_id: u64,
        event: &DaemonEvent,
    ) {
        match event.to_line() {
            Ok(line) => {
                let _ = tx.send((sender_id, Arc::<str>::from(line)));
            }
            Err(e) => {
                eprintln!("[WARN] Failed to serialize IPC event: {e}");
            }
        }
    }

    pub fn event_sender(&self) -> broadcast::Sender<BroadcastLine> {
        self.tx_events.clone()
    }

    pub fn audio_frame_sender(&self) -> broadcast::Sender<BroadcastLine> {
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

    pub fn clear_holdoff(&self) -> Arc<AtomicBool> {
        self.clear_holdoff.clone()
    }

    pub fn cancel_capture(&self) -> Arc<AtomicBool> {
        self.cancel_capture.clone()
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
            tx_audio_frames: self.tx_audio_frames.clone(),
            next_client_id: AtomicU64::new(1),
            is_playing: self.is_playing.clone(),
            auth_token: self.auth_token.clone(),
            audio_monitor_count: self.audio_monitor_count.clone(),
            wake_monitor_count: self.wake_monitor_count.clone(),
            wake_detected: self.wake_detected.clone(),
            clear_holdoff: self.clear_holdoff.clone(),
            cancel_capture: self.cancel_capture.clone(),
            playback_task: self.playback_task.clone(),
            playback_gen: self.playback_gen.clone(),
            playback_device: self.playback_device.clone(),
            device_hints: self.device_hints.clone(),
            sample_rate: self.sample_rate,
            channels: self.channels,
        });
        let client_semaphore = Arc::new(Semaphore::new(MAX_IPC_CLIENTS));

        loop {
            let (stream, peer) = match listener.accept().await {
                Ok(pair) => pair,
                Err(e) => {
                    eprintln!("[WARN] IPC accept error: {e}");
                    tokio::time::sleep(Duration::from_millis(50)).await;
                    continue;
                }
            };
            let permit = match client_semaphore.clone().try_acquire_owned() {
                Ok(p) => p,
                Err(_) => {
                    eprintln!("[WARN] Rejecting IPC client {peer}: connection limit reached");
                    continue;
                }
            };
            let _ = stream.set_nodelay(true);
            println!("[INFO] Connection accepted from {peer}");
            let client_state = Arc::clone(&state);

            tokio::spawn(async move {
                let _permit = permit;
                if let Err(e) = Self::handle_client(stream, client_state).await {
                    eprintln!("[ERROR] Error handling client {peer}: {e}");
                }
                println!("[INFO] Connection closed for {peer}");
            });
        }
    }

    async fn write_line_timeout(
        write_half: &mut tokio::net::tcp::OwnedWriteHalf,
        bytes: &[u8],
    ) -> bool {
        matches!(
            tokio::time::timeout(IPC_WRITE_TIMEOUT, write_half.write_all(bytes)).await,
            Ok(Ok(()))
        )
    }

    async fn recv_optional(
        rx: &mut Option<broadcast::Receiver<BroadcastLine>>,
    ) -> Result<BroadcastLine, broadcast::error::RecvError> {
        match rx.as_mut() {
            Some(receiver) => receiver.recv().await,
            None => std::future::pending().await,
        }
    }

    async fn handle_client(
        stream: TcpStream,
        state: Arc<ServerState>,
    ) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
        let ServerState {
            tx_events,
            tx_audio_frames,
            next_client_id,
            is_playing,
            auth_token,
            audio_monitor_count,
            wake_monitor_count,
            wake_detected,
            clear_holdoff,
            cancel_capture,
            playback_task,
            playback_gen,
            playback_device,
            device_hints,
            sample_rate,
            channels,
        } = &*state;
        let client_id = next_client_id.fetch_add(1, Ordering::Relaxed);
        let (read_half, mut write_half) = stream.into_split();
        let mut reader = BufReader::new(read_half);
        let mut raw_buf = Vec::new();
        let mut line_buf = String::new();
        let mut authenticated = auth_token.is_none();
        let mut is_brain = false;
        let mut rx_events = if authenticated {
            Some(tx_events.subscribe())
        } else {
            None
        };
        let mut rx_audio_frames: Option<broadcast::Receiver<BroadcastLine>> = None;
        let mut monitors = MonitorGuard {
            monitoring: false,
            wake_streaming: false,
            audio_monitor_count: audio_monitor_count.clone(),
            wake_monitor_count: wake_monitor_count.clone(),
            wake_detected: wake_detected.clone(),
        };
        let auth_deadline = tokio::time::sleep(IPC_AUTH_TIMEOUT);
        tokio::pin!(auth_deadline);

        // Handshake: Announce daemon ready
        let ready_msg = DaemonEvent::Ready {
            sample_rate: *sample_rate,
            channels: *channels,
        }
        .to_line()?;
        if !Self::write_line_timeout(&mut write_half, ready_msg.as_bytes()).await {
            return Ok(());
        }

        loop {
            tokio::select! {
                _ = &mut auth_deadline, if !authenticated => {
                    println!("[WARN] Closing unauthenticated IPC connection after auth timeout");
                    break;
                }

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
                            if line_buf.capacity() > 64 * 1024 {
                                line_buf = String::new();
                            }
                            continue;
                        }
                    };
                    {
                        if !authenticated {
                            match cmd {
                                BrainCommand::ClientHello { client, auth_token: client_token } => {
                                    if client_token.as_deref() == auth_token.as_deref() {
                                        authenticated = true;
                                        is_brain = client == "victoria-brain";
                                        rx_events = Some(tx_events.subscribe());
                                        if is_brain {
                                            rx_audio_frames = Some(tx_audio_frames.subscribe());
                                        }
                                        println!("[INFO] Authenticated and registered client: {client}");
                                    } else {
                                        println!("[WARN] Unauthorized client connection attempt: {client}");
                                        let auth_err = DaemonEvent::AuthError {
                                            message: "Invalid or missing auth_token".to_string(),
                                        }
                                        .to_line()?;
                                        let _ = Self::write_line_timeout(&mut write_half, auth_err.as_bytes()).await;
                                        break;
                                    }
                                }
                                _ => {
                                    println!("[WARN] Unauthenticated client sent command before handshake");
                                    let auth_err = DaemonEvent::AuthError {
                                        message: "Authentication required before sending commands".to_string(),
                                    }
                                    .to_line()?;
                                    let _ = Self::write_line_timeout(&mut write_half, auth_err.as_bytes()).await;
                                    break;
                                }
                            }
                        } else {
                            match cmd {
                                BrainCommand::ClientHello { client, .. } => {
                                    is_brain = client == "victoria-brain";
                                    if is_brain && rx_audio_frames.is_none() {
                                        rx_audio_frames = Some(tx_audio_frames.subscribe());
                                    } else if !is_brain {
                                        rx_audio_frames = None;
                                    }
                                    println!("[INFO] Registered client: {client}");
                                }
                                BrainCommand::AssistantResponse { query, response, source, latency_ms, card } => {
                                    println!(
                                        "[INFO] Assistant response for '{query}' [{source}] ({latency_ms:.1}ms): {response}"
                                    );
                                    Self::broadcast_event(tx_events, client_id, &DaemonEvent::AssistantResponse {
                                        query,
                                        response,
                                        source,
                                        latency_ms,
                                        card,
                                    });
                                }
                                BrainCommand::Ping => {
                                    let pong = DaemonEvent::Pong.to_line()?;
                                    if !Self::write_line_timeout(&mut write_half, pong.as_bytes()).await {
                                        break;
                                    }
                                }
                                BrainCommand::PlayAudio {
                                    stream_id,
                                    format,
                                    data_base64,
                                    queue,
                                    more,
                                } => {
                                    let chunk = PlaybackChunk {
                                        stream_id: stream_id.clone(),
                                        format: format.clone(),
                                        data_base64,
                                        more,
                                    };
                                    let mut task_guard = playback_task.lock().await;
                                    let queued_chunk = if queue {
                                        if let Some(tx) = task_guard
                                            .as_ref()
                                            .and_then(|s| s.tx.as_ref())
                                            .cloned()
                                        {
                                            match tx.try_send(chunk) {
                                                Ok(()) => None,
                                                Err(mpsc::error::TrySendError::Full(c)) => {
                                                    drop(task_guard);
                                                    let _ = tx.send(c).await;
                                                    continue;
                                                }
                                                Err(mpsc::error::TrySendError::Closed(c)) => Some(c),
                                            }
                                        } else {
                                            Some(chunk)
                                        }
                                    } else {
                                        Some(chunk)
                                    };
                                    let Some(first_chunk) = queued_chunk else {
                                        continue;
                                    };
                                    if queue
                                        && first_chunk.data_base64.is_empty()
                                        && !first_chunk.more
                                    {
                                        continue;
                                    }
                                    println!(
                                        "[INFO] Playing high-priority audio stream {} ({})",
                                        first_chunk.stream_id, first_chunk.format
                                    );
                                    if let Some(prev) = task_guard.take() {
                                        prev.abort().await;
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
                                    let (chunk_tx, mut chunk_rx) =
                                        mpsc::channel::<PlaybackChunk>(PLAYBACK_QUEUE_CAPACITY);
                                    let _ = chunk_tx.try_send(first_chunk);

                                    let handle = tokio::spawn(async move {
                                        let mut active: Option<ActiveAplay> = None;
                                        let mut wait_for_next = false;

                                        loop {
                                            let next_chunk = if wait_for_next {
                                                match tokio::time::timeout(
                                                    PLAYBACK_NEXT_CHUNK_TIMEOUT,
                                                    chunk_rx.recv(),
                                                )
                                                .await
                                                {
                                                    Ok(Some(c)) => c,
                                                    Ok(None) | Err(_) => break,
                                                }
                                            } else {
                                                match chunk_rx.recv().await {
                                                    Some(c) => c,
                                                    None => break,
                                                }
                                            };

                                            let chunk_more = next_chunk.more;
                                            let chunk_id = next_chunk.stream_id;
                                            let chunk_fmt = next_chunk.format;
                                            let chunk_b64 = next_chunk.data_base64;

                                            if !chunk_b64.is_empty() {
                                                let decoded = if chunk_b64.len() > 64 * 1024 {
                                                    let cid = chunk_id.clone();
                                                    tokio::task::spawn_blocking(move || {
                                                        BASE64_STANDARD.decode(&chunk_b64)
                                                    })
                                                    .await
                                                    .unwrap_or_else(|e| {
                                                        eprintln!(
                                                            "[WARN] Base64 decode task failed for {cid}: {e}"
                                                        );
                                                        Ok(Vec::new())
                                                    })
                                                } else {
                                                    let res = BASE64_STANDARD.decode(&chunk_b64);
                                                    drop(chunk_b64);
                                                    res
                                                };

                                                match decoded {
                                                    Ok(bytes) if !bytes.is_empty() => {
                                                        let raw_pcm = if chunk_fmt
                                                            .eq_ignore_ascii_case("pcm")
                                                        {
                                                            Some((
                                                                pcm_rate,
                                                                pcm_channels,
                                                                bytes.as_slice(),
                                                            ))
                                                        } else if chunk_fmt
                                                            .eq_ignore_ascii_case("wav")
                                                        {
                                                            audio::parse_wav_pcm(&bytes)
                                                        } else {
                                                            None
                                                        };

                                                        if let Some((rate, ch, pcm)) = raw_pcm {
                                                            let rate_changed = active
                                                                .as_ref()
                                                                .is_some_and(|ap| {
                                                                    ap.sample_rate != rate
                                                                        || ap.channels != ch
                                                                });
                                                            if rate_changed {
                                                                if let Some(ap) = active.take() {
                                                                    ap.finish().await;
                                                                }
                                                            }
                                                            if active.is_none() {
                                                                match ActiveAplay::spawn(
                                                                    &output_device,
                                                                    rate,
                                                                    ch,
                                                                    &chunk_id,
                                                                ) {
                                                                    Ok(ap) => active = Some(ap),
                                                                    Err(e) => {
                                                                        eprintln!(
                                                                            "[WARN] Failed to spawn aplay for {chunk_id}: {e}"
                                                                        );
                                                                    }
                                                                }
                                                            }
                                                            if let Some(ap) = active.as_mut() {
                                                                if let Err(e) =
                                                                    ap.write_pcm(pcm, &chunk_id).await
                                                                {
                                                                    eprintln!(
                                                                        "[WARN] Failed to write audio stream {chunk_id} to aplay: {e}"
                                                                    );
                                                                    if let Some(dead) = active.take()
                                                                    {
                                                                        dead.finish().await;
                                                                    }
                                                                }
                                                            }
                                                        } else {
                                                            if let Some(ap) = active.take() {
                                                                ap.finish().await;
                                                            }
                                                            play_oneshot_aplay(
                                                                &output_device,
                                                                bytes,
                                                                &chunk_id,
                                                            )
                                                            .await;
                                                        }
                                                    }
                                                    Ok(_) => {}
                                                    Err(e) => {
                                                        eprintln!(
                                                            "[WARN] Failed to decode base64 audio for {chunk_id}: {e}"
                                                        );
                                                    }
                                                }
                                            }

                                            if !chunk_more {
                                                break;
                                            }
                                            wait_for_next = true;
                                        }

                                        if let Some(ap) = active.take() {
                                            ap.finish().await;
                                        }
                                        if playback_gen_done.load(Ordering::SeqCst) == my_gen {
                                            is_playing_done.store(false, Ordering::SeqCst);
                                            Self::broadcast_event(
                                                &tx_done,
                                                0,
                                                &DaemonEvent::PlaybackDone,
                                            );
                                        }
                                    });
                                    *task_guard = Some(PlaybackSession {
                                        handle,
                                        tx: Some(chunk_tx),
                                    });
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
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::MediaStatus {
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
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::MediaCommand { action });
                            }
                            BrainCommand::DeviceCommand { device_id, state, brightness } => {
                                println!("[INFO] SmartHome device command: {device_id} -> {state}");
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DeviceCommand {
                                    device_id,
                                    state,
                                    brightness,
                                });
                            }
                            BrainCommand::DeviceStateChanged { id, state, attributes } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DeviceStateChanged {
                                    id,
                                    state,
                                    attributes,
                                });
                            }
                            BrainCommand::DeviceList { devices } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DeviceList { devices });
                            }
                            BrainCommand::GetDevices => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::GetDevices);
                            }
                            BrainCommand::GetMediaStatus => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::GetMediaStatus);
                            }
                            BrainCommand::GetTimers => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::GetTimers);
                            }
                            BrainCommand::TimerUpdate { timers } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::TimerUpdate { timers });
                            }
                            BrainCommand::TimerCommand { action, id, seconds } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::TimerCommand {
                                    action,
                                    id,
                                    seconds,
                                });
                            }
                            BrainCommand::SetAudioMonitor { enabled } => {
                                if enabled && !monitors.monitoring {
                                    monitors.monitoring = true;
                                    audio_monitor_count.fetch_add(1, Ordering::SeqCst);
                                } else if !enabled && monitors.monitoring {
                                    monitors.monitoring = false;
                                    audio_monitor_count.fetch_sub(1, Ordering::SeqCst);
                                }
                            }
                            BrainCommand::SetWakeMonitor { enabled } => {
                                if enabled && !monitors.wake_streaming {
                                    monitors.wake_streaming = true;
                                    wake_monitor_count.fetch_add(1, Ordering::SeqCst);
                                } else if !enabled && monitors.wake_streaming {
                                    monitors.wake_streaming = false;
                                    if wake_monitor_count.fetch_sub(1, Ordering::SeqCst) == 1 {
                                        wake_detected.store(false, Ordering::SeqCst);
                                    }
                                }
                            }
                            BrainCommand::WakeDetected { confidence } => {
                                println!(
                                    "[INFO] Wake word detected (confidence: {confidence:.2})"
                                );
                                if is_playing.load(Ordering::Acquire) {
                                    let mut task_guard = playback_task.lock().await;
                                    if let Some(prev) = task_guard.take() {
                                        prev.abort().await;
                                    }
                                    playback_gen.fetch_add(1, Ordering::SeqCst);
                                    is_playing.store(false, Ordering::Release);
                                    clear_holdoff.store(true, Ordering::SeqCst);
                                    cancel_capture.store(false, Ordering::SeqCst);
                                }
                                wake_detected.store(true, Ordering::SeqCst);
                            }
                            BrainCommand::TriggerDetected {
                                trigger_type,
                                confidence,
                            } => {
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::TriggerDetected {
                                        trigger_type,
                                        confidence,
                                    },
                                );
                            }
                            BrainCommand::StartListening => {
                                println!("[INFO] Manual listening triggered");
                                let mut task_guard = playback_task.lock().await;
                                if let Some(prev) = task_guard.take() {
                                    prev.abort().await;
                                }
                                playback_gen.fetch_add(1, Ordering::SeqCst);
                                is_playing.store(false, Ordering::Release);
                                clear_holdoff.store(true, Ordering::SeqCst);
                                cancel_capture.store(false, Ordering::SeqCst);
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::StartListening,
                                );
                                Self::broadcast_event(
                                    tx_events,
                                    0,
                                    &DaemonEvent::TriggerDetected {
                                        trigger_type: "manual".to_string(),
                                        confidence: 1.0,
                                    },
                                );
                            }
                            BrainCommand::CancelListening => {
                                println!("[INFO] Listening cancelled");
                                wake_detected.store(false, Ordering::SeqCst);
                                cancel_capture.store(true, Ordering::SeqCst);
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::CancelListening,
                                );
                                Self::broadcast_event(
                                    tx_events,
                                    0,
                                    &DaemonEvent::UtteranceRejected,
                                );
                            }
                            BrainCommand::UtteranceTranscribed { text } => {
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::UtteranceTranscribed { text },
                                );
                            }
                            BrainCommand::PartialTranscript { text } => {
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::PartialTranscript { text },
                                );
                            }
                            BrainCommand::Navigate { target } => {
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::Navigate { target },
                                );
                            }
                            BrainCommand::UtteranceRejected => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::UtteranceRejected);
                            }
                            BrainCommand::StopAudio => {
                                let mut task_guard = playback_task.lock().await;
                                if let Some(prev) = task_guard.take() {
                                    prev.abort().await;
                                }
                                playback_gen.fetch_add(1, Ordering::SeqCst);
                                is_playing.store(false, Ordering::SeqCst);
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::StopAudio);
                                Self::broadcast_event(tx_events, 0, &DaemonEvent::PlaybackDone);
                            }
                            BrainCommand::PlayTestTone => {
                                let mut task_guard = playback_task.lock().await;
                                if let Some(prev) = task_guard.take() {
                                    prev.abort().await;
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
                                        .stdout(std::process::Stdio::null())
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
                                        Self::broadcast_event(&tx_events, 0, &DaemonEvent::TestToneResult { success });
                                        Self::broadcast_event(&tx_events, 0, &DaemonEvent::PlaybackDone);
                                    }
                                });
                                *task_guard = Some(PlaybackSession { handle, tx: None });
                            }
                            BrainCommand::SpeakTest { name, language } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::SpeakTest { name, language });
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
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::ConfigUpdate(payload));
                            }
                            BrainCommand::StartOAuth { provider } => {
                                println!("[INFO] Start OAuth request for {provider}");
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::StartOAuth { provider });
                            }
                            BrainCommand::ConfigResponse { success, message } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::ConfigResponse { success, message });
                            }
                            BrainCommand::OAuthPrompt {
                                provider,
                                user_code,
                                verification_url,
                                companion_url,
                                redirect_uri,
                                expires_in,
                            } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::OAuthPrompt {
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
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::OAuthCallback {
                                    provider,
                                    callback_url,
                                });
                            }
                            BrainCommand::OAuthSuccess { provider } => {
                                println!("[INFO] OAuth succeeded for {provider}");
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::OAuthSuccess { provider });
                            }
                            BrainCommand::StartSetupPortal { page } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::StartSetupPortal { page });
                            }
                            BrainCommand::StopSetupPortal => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::StopSetupPortal);
                            }
                            BrainCommand::SetupPortalStatus { active, url } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::SetupPortalStatus { active, url });
                            }
                            BrainCommand::WakeEnrollStart { phrase } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::WakeEnrollStart { phrase });
                            }
                            BrainCommand::WakeEnrollStop => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::WakeEnrollStop);
                            }
                            BrainCommand::WakeEnrollStatus {
                                step,
                                total,
                                prompt,
                                heard,
                                learned_alias,
                                done,
                            } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::WakeEnrollStatus {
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
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::UsbStorageChanged {
                                    mounted,
                                    device,
                                    mount_point,
                                    doc_count,
                                    audio_count,
                                });
                            }
                            BrainCommand::GetUsbStatus => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::GetUsbStatus);
                            }
                            BrainCommand::DocumentsImport => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DocumentsImport);
                            }
                            BrainCommand::DocumentsList => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DocumentsList);
                            }
                            BrainCommand::Documents { documents } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::Documents { documents });
                            }
                            BrainCommand::DocumentGet { id } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DocumentGet { id });
                            }
                            BrainCommand::DocumentContent {
                                id,
                                title,
                                source_path,
                                pages,
                            } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DocumentContent {
                                    id,
                                    title,
                                    source_path,
                                    pages,
                                });
                            }
                            BrainCommand::DownloadBinary { id } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DownloadBinary { id });
                            }
                            BrainCommand::DownloadBinaryStatus {
                                id,
                                state,
                                progress,
                                speed_bps,
                                message,
                            } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::DownloadBinaryStatus {
                                    id,
                                    state,
                                    progress,
                                    speed_bps,
                                    message,
                                });
                            }
                            BrainCommand::KodiCommand { action } => {
                                Self::broadcast_event(tx_events, client_id, &DaemonEvent::KodiCommand { action });
                            }
                            BrainCommand::OtaCommand { action, tag } => {
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::OtaCommand { action, tag },
                                );
                            }
                            BrainCommand::OtaStatus {
                                state,
                                current_version,
                                latest_version,
                                release_notes,
                                asset_size_bytes,
                                message,
                            } => {
                                Self::broadcast_event(
                                    tx_events,
                                    client_id,
                                    &DaemonEvent::OtaStatus {
                                        state,
                                        current_version,
                                        latest_version,
                                        release_notes,
                                        asset_size_bytes,
                                        message,
                                    },
                                );
                            }
                            BrainCommand::TextQuery { text } => {
                                Self::broadcast_event(tx_events, 0, &DaemonEvent::TextQuery { text });
                            }
                        }
                    }
                }
                line_buf.clear();
                if line_buf.capacity() > 64 * 1024 {
                    line_buf = String::new();
                }
                }

                // Outgoing events broadcast from daemon (only after authentication)
                event_res = Self::recv_optional(&mut rx_events), if authenticated => {
                    match event_res {
                        Ok((sender_id, line)) => {
                            if sender_id == 0 || sender_id != client_id {
                                if !Self::write_line_timeout(&mut write_half, line.as_bytes()).await {
                                    break;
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
                frame_res = Self::recv_optional(&mut rx_audio_frames), if authenticated && is_brain => {
                    match frame_res {
                        Ok((_sender_id, line)) => {
                            if !Self::write_line_timeout(&mut write_half, line.as_bytes()).await {
                                break;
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
        let n =
            IpcServer::read_line_bounded_with_buf(&mut buf_reader, &mut raw_buf, &mut line, 1024)
                .await
                .unwrap();
        assert_eq!(n, line.len());
        assert_eq!(line, "{\"type\":\"play_audio\"}\n");
        assert!(raw_buf.is_empty());
    }
}
