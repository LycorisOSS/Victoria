//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct TimerInfo {
    #[serde(default)]
    pub id: i64,
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub trigger_at: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct DeviceInfo {
    #[serde(default)]
    pub id: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub device_type: String,
    #[serde(default)]
    pub state: String,
    #[serde(default)]
    pub room: String,
    #[serde(default)]
    pub attributes: serde_json::Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct MediaTrackInfo {
    #[serde(default)]
    pub id: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub artist: String,
    #[serde(default)]
    pub album: String,
    #[serde(default)]
    pub album_art_url: String,
    #[serde(default)]
    pub duration_ms: u64,
    #[serde(default)]
    pub uri: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct ConfigUpdatePayload {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub user_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wake_phrase: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub llm_provider: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub system_prompt: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub gemini_api_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub gemini_model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub google_client_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub google_client_secret: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub openai_api_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub openai_base_url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub openai_model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub groq_api_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub groq_model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ollama_endpoint: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ollama_model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ollama_api_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub smarthome_provider: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ha_url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ha_token: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub spotify_soloist_api_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub spotify_client_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub spotify_client_secret: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub spotify_refresh_token: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub audio_playback_device: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub display_dpi: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub display_scale: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub font_scale: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub dim_after_seconds: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub blank_after_seconds: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub webhost_enabled: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub webhost_port: Option<u16>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub webhost_sftp_enabled: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub webhost_developer_ssh_enabled: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub webhost_ssh_public_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nas_enabled: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nas_share_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nas_read_only: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nas_guest_ok: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nas_username: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nas_password: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kodi_enabled: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stt_engine: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tts_engine: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub google_cloud_api_key: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum DaemonEvent {
    #[serde(rename = "daemon_ready")]
    Ready { sample_rate: u32, channels: u16 },
    #[serde(rename = "trigger_detected")]
    TriggerDetected {
        trigger_type: String,
        confidence: f32,
    },
    #[serde(rename = "utterance_transcribed")]
    UtteranceTranscribed { text: String },
    #[serde(rename = "partial_transcript")]
    PartialTranscript { text: String },
    #[serde(rename = "navigate")]
    Navigate { target: String },
    #[serde(rename = "text_query")]
    TextQuery { text: String },
    #[serde(rename = "utterance_audio")]
    UtteranceAudio {
        format: String,
        data_base64: String,
        /// True while more audio for the same utterance is still being captured.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        continuation: bool,
    },
    #[serde(rename = "assistant_response")]
    AssistantResponse {
        query: String,
        response: String,
        source: String,
        latency_ms: f64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        card: Option<serde_json::Value>,
    },
    #[serde(rename = "playback_done")]
    PlaybackDone,
    #[serde(rename = "stop_audio")]
    StopAudio,
    #[serde(rename = "auth_error")]
    AuthError { message: String },
    #[serde(rename = "pong")]
    Pong,
    #[serde(rename = "audio_level")]
    AudioLevel {
        rms: f32,
        noise_floor: f32,
        #[serde(default)]
        virtual_source: bool,
        #[serde(default)]
        unavailable: bool,
    },
    #[serde(rename = "test_tone_result")]
    TestToneResult { success: bool },
    #[serde(rename = "speak_test")]
    SpeakTest {
        #[serde(default)]
        name: String,
        #[serde(default)]
        language: String,
    },
    #[serde(rename = "audio_frame")]
    AudioFrame {
        data_base64: String,
        #[serde(default)]
        timestamp: f64,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        playing: bool,
    },
    #[serde(rename = "utterance_rejected")]
    UtteranceRejected,
    #[serde(rename = "start_listening")]
    StartListening,
    #[serde(rename = "cancel_listening")]
    CancelListening,
    #[serde(rename = "media_status")]
    MediaStatus {
        #[serde(default)]
        is_configured: bool,
        #[serde(default)]
        is_playing: bool,
        #[serde(default)]
        current_track: Option<MediaTrackInfo>,
        #[serde(default)]
        progress_ms: u64,
        #[serde(default)]
        volume_percent: u8,
        #[serde(default)]
        device_name: String,
        #[serde(default)]
        device_id: String,
        #[serde(default)]
        access_token: String,
    },
    #[serde(rename = "media_command")]
    MediaCommand { action: String },
    #[serde(rename = "device_command")]
    DeviceCommand {
        device_id: String,
        state: String,
        #[serde(default)]
        brightness: Option<u8>,
    },
    #[serde(rename = "device_state_changed")]
    DeviceStateChanged {
        id: String,
        state: String,
        #[serde(default)]
        attributes: serde_json::Value,
    },
    #[serde(rename = "device_list")]
    DeviceList {
        #[serde(default)]
        devices: Vec<DeviceInfo>,
    },
    #[serde(rename = "get_devices")]
    GetDevices,
    #[serde(rename = "get_media_status")]
    GetMediaStatus,
    #[serde(rename = "get_timers")]
    GetTimers,
    #[serde(rename = "timer_update")]
    TimerUpdate {
        #[serde(default)]
        timers: Vec<TimerInfo>,
    },
    #[serde(rename = "timer_command")]
    TimerCommand {
        action: String,
        #[serde(default)]
        id: Option<i64>,
        #[serde(default)]
        seconds: Option<u64>,
    },
    #[serde(rename = "config_update")]
    ConfigUpdate(Box<ConfigUpdatePayload>),
    #[serde(rename = "start_oauth")]
    StartOAuth { provider: String },
    #[serde(rename = "oauth_callback")]
    OAuthCallback {
        provider: String,
        callback_url: String,
    },
    #[serde(rename = "config_response")]
    ConfigResponse { success: bool, message: String },
    #[serde(rename = "oauth_prompt")]
    OAuthPrompt {
        provider: String,
        user_code: String,
        verification_url: String,
        #[serde(default)]
        companion_url: String,
        #[serde(default)]
        redirect_uri: String,
        #[serde(default)]
        expires_in: u64,
    },
    #[serde(rename = "oauth_success")]
    OAuthSuccess { provider: String },
    #[serde(rename = "start_setup_portal")]
    StartSetupPortal {
        #[serde(default)]
        page: String,
    },
    #[serde(rename = "stop_setup_portal")]
    StopSetupPortal,
    #[serde(rename = "setup_portal_status")]
    SetupPortalStatus { active: bool, url: String },
    #[serde(rename = "wake_enroll_start")]
    WakeEnrollStart { phrase: String },
    #[serde(rename = "wake_enroll_stop")]
    WakeEnrollStop,
    #[serde(rename = "wake_enroll_status")]
    WakeEnrollStatus {
        step: u8,
        total: u8,
        #[serde(default)]
        prompt: String,
        #[serde(default)]
        heard: String,
        #[serde(default)]
        learned_alias: String,
        #[serde(default)]
        done: bool,
    },
    #[serde(rename = "usb_storage_changed")]
    UsbStorageChanged {
        mounted: bool,
        #[serde(default)]
        device: String,
        #[serde(default)]
        mount_point: String,
        #[serde(default)]
        doc_count: usize,
        #[serde(default)]
        audio_count: usize,
    },
    #[serde(rename = "get_usb_status")]
    GetUsbStatus,
    #[serde(rename = "documents_import")]
    DocumentsImport,
    #[serde(rename = "documents_list")]
    DocumentsList,
    #[serde(rename = "documents")]
    Documents {
        #[serde(default)]
        documents: Vec<serde_json::Value>,
    },
    #[serde(rename = "document_get")]
    DocumentGet { id: i64 },
    #[serde(rename = "document_content")]
    DocumentContent {
        id: i64,
        title: String,
        #[serde(default)]
        source_path: String,
        #[serde(default)]
        pages: Vec<serde_json::Value>,
    },
    #[serde(rename = "download_binary")]
    DownloadBinary { id: String },
    #[serde(rename = "download_binary_status")]
    DownloadBinaryStatus {
        id: String,
        state: String,
        #[serde(default)]
        progress: u8,
        #[serde(default)]
        speed_bps: u64,
        #[serde(default)]
        message: String,
    },
    #[serde(rename = "kodi_command")]
    KodiCommand { action: String },
    #[serde(rename = "ota_command")]
    OtaCommand {
        action: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        tag: Option<String>,
    },
    #[serde(rename = "ota_status")]
    OtaStatus {
        state: String,
        #[serde(default)]
        current_version: String,
        #[serde(default)]
        latest_version: String,
        #[serde(default)]
        release_notes: String,
        #[serde(default)]
        asset_size_bytes: u64,
        #[serde(default)]
        message: String,
    },
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum BrainCommand {
    #[serde(rename = "client_hello")]
    ClientHello {
        client: String,
        #[serde(default)]
        auth_token: Option<String>,
    },
    #[serde(rename = "assistant_response")]
    AssistantResponse {
        query: String,
        response: String,
        source: String,
        latency_ms: f64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        card: Option<serde_json::Value>,
    },
    #[serde(rename = "play_audio")]
    PlayAudio {
        #[serde(default)]
        stream_id: String,
        format: String,
        data_base64: String,
        #[serde(default)]
        queue: bool,
        #[serde(default)]
        more: bool,
    },
    #[serde(rename = "ping")]
    Ping,
    #[serde(rename = "media_status")]
    MediaStatus {
        #[serde(default)]
        is_configured: bool,
        #[serde(default)]
        is_playing: bool,
        #[serde(default)]
        current_track: Option<MediaTrackInfo>,
        #[serde(default)]
        progress_ms: u64,
        #[serde(default)]
        volume_percent: u8,
        #[serde(default)]
        device_name: String,
        #[serde(default)]
        device_id: String,
        #[serde(default)]
        access_token: String,
    },
    #[serde(rename = "media_command")]
    MediaCommand { action: String },
    #[serde(rename = "device_command")]
    DeviceCommand {
        device_id: String,
        state: String,
        #[serde(default)]
        brightness: Option<u8>,
    },
    #[serde(rename = "device_state_changed")]
    DeviceStateChanged {
        id: String,
        state: String,
        #[serde(default)]
        attributes: serde_json::Value,
    },
    #[serde(rename = "device_list")]
    DeviceList {
        #[serde(default)]
        devices: Vec<DeviceInfo>,
    },
    #[serde(rename = "get_devices")]
    GetDevices,
    #[serde(rename = "get_media_status")]
    GetMediaStatus,
    #[serde(rename = "get_timers")]
    GetTimers,
    #[serde(rename = "timer_update")]
    TimerUpdate {
        #[serde(default)]
        timers: Vec<TimerInfo>,
    },
    #[serde(rename = "timer_command")]
    TimerCommand {
        action: String,
        #[serde(default)]
        id: Option<i64>,
        #[serde(default)]
        seconds: Option<u64>,
    },
    #[serde(rename = "audio_monitor")]
    SetAudioMonitor {
        #[serde(default)]
        enabled: bool,
    },
    #[serde(rename = "wake_monitor")]
    SetWakeMonitor {
        #[serde(default)]
        enabled: bool,
    },
    #[serde(rename = "wake_detected")]
    WakeDetected {
        #[serde(default)]
        confidence: f32,
    },
    #[serde(rename = "trigger_detected")]
    TriggerDetected {
        trigger_type: String,
        #[serde(default)]
        confidence: f32,
    },
    #[serde(rename = "start_listening")]
    StartListening,
    #[serde(rename = "cancel_listening")]
    CancelListening,
    #[serde(rename = "utterance_transcribed")]
    UtteranceTranscribed { text: String },
    #[serde(rename = "partial_transcript")]
    PartialTranscript { text: String },
    #[serde(rename = "navigate")]
    Navigate { target: String },
    #[serde(rename = "utterance_rejected")]
    UtteranceRejected,
    #[serde(rename = "play_test_tone")]
    PlayTestTone,
    #[serde(rename = "speak_test")]
    SpeakTest {
        #[serde(default)]
        name: String,
        #[serde(default)]
        language: String,
    },
    #[serde(rename = "text_query")]
    TextQuery { text: String },
    #[serde(rename = "stop_audio")]
    StopAudio,
    #[serde(rename = "config_update")]
    ConfigUpdate(Box<ConfigUpdatePayload>),
    #[serde(rename = "start_oauth")]
    StartOAuth { provider: String },
    #[serde(rename = "oauth_callback")]
    OAuthCallback {
        provider: String,
        callback_url: String,
    },
    #[serde(rename = "config_response")]
    ConfigResponse { success: bool, message: String },
    #[serde(rename = "oauth_prompt")]
    OAuthPrompt {
        provider: String,
        user_code: String,
        verification_url: String,
        #[serde(default)]
        companion_url: String,
        #[serde(default)]
        redirect_uri: String,
        #[serde(default)]
        expires_in: u64,
    },
    #[serde(rename = "oauth_success")]
    OAuthSuccess { provider: String },
    #[serde(rename = "start_setup_portal")]
    StartSetupPortal {
        #[serde(default)]
        page: String,
    },
    #[serde(rename = "stop_setup_portal")]
    StopSetupPortal,
    #[serde(rename = "setup_portal_status")]
    SetupPortalStatus { active: bool, url: String },
    #[serde(rename = "wake_enroll_start")]
    WakeEnrollStart { phrase: String },
    #[serde(rename = "wake_enroll_stop")]
    WakeEnrollStop,
    #[serde(rename = "wake_enroll_status")]
    WakeEnrollStatus {
        step: u8,
        total: u8,
        #[serde(default)]
        prompt: String,
        #[serde(default)]
        heard: String,
        #[serde(default)]
        learned_alias: String,
        #[serde(default)]
        done: bool,
    },
    #[serde(rename = "usb_storage_changed")]
    UsbStorageChanged {
        mounted: bool,
        #[serde(default)]
        device: String,
        #[serde(default)]
        mount_point: String,
        #[serde(default)]
        doc_count: usize,
        #[serde(default)]
        audio_count: usize,
    },
    #[serde(rename = "get_usb_status")]
    GetUsbStatus,
    #[serde(rename = "documents_import")]
    DocumentsImport,
    #[serde(rename = "documents_list")]
    DocumentsList,
    #[serde(rename = "documents")]
    Documents {
        #[serde(default)]
        documents: Vec<serde_json::Value>,
    },
    #[serde(rename = "document_get")]
    DocumentGet { id: i64 },
    #[serde(rename = "document_content")]
    DocumentContent {
        id: i64,
        title: String,
        #[serde(default)]
        source_path: String,
        #[serde(default)]
        pages: Vec<serde_json::Value>,
    },
    #[serde(rename = "download_binary")]
    DownloadBinary { id: String },
    #[serde(rename = "download_binary_status")]
    DownloadBinaryStatus {
        id: String,
        state: String,
        #[serde(default)]
        progress: u8,
        #[serde(default)]
        speed_bps: u64,
        #[serde(default)]
        message: String,
    },
    #[serde(rename = "kodi_command")]
    KodiCommand { action: String },
    #[serde(rename = "ota_command")]
    OtaCommand {
        action: String,
        #[serde(default)]
        tag: Option<String>,
    },
    #[serde(rename = "ota_status")]
    OtaStatus {
        state: String,
        #[serde(default)]
        current_version: String,
        #[serde(default)]
        latest_version: String,
        #[serde(default)]
        release_notes: String,
        #[serde(default)]
        asset_size_bytes: u64,
        #[serde(default)]
        message: String,
    },
}

impl DaemonEvent {
    pub fn to_line(&self) -> Result<String, serde_json::Error> {
        let mut s = serde_json::to_string(self)?;
        s.push('\n');
        Ok(s)
    }
}

impl BrainCommand {
    pub fn from_line(line: &str) -> Result<Self, serde_json::Error> {
        serde_json::from_str(line.trim())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_daemon_event_serialize() {
        let event = DaemonEvent::Ready {
            sample_rate: 16000,
            channels: 1,
        };
        let line = event.to_line().unwrap();
        assert!(line.contains("\"type\":\"daemon_ready\""));
        assert!(line.ends_with('\n'));
    }

    #[test]
    fn test_brain_command_deserialize() {
        let line =
            "{\"type\":\"client_hello\",\"client\":\"test-brain\",\"auth_token\":\"secret123\"}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::ClientHello { client, auth_token } => {
                assert_eq!(client, "test-brain");
                assert_eq!(auth_token.as_deref(), Some("secret123"));
            }
            _ => panic!("Unexpected command variant"),
        }
    }

    #[test]
    fn test_auth_error_event_serialize() {
        let event = DaemonEvent::AuthError {
            message: "Unauthorized".to_string(),
        };
        let line = event.to_line().unwrap();
        assert!(line.contains("\"type\":\"auth_error\""));
        assert!(line.contains("\"message\":\"Unauthorized\""));
    }

    #[test]
    fn test_device_command_forwarding() {
        let line = "{\"type\":\"device_command\",\"device_id\":\"light.kitchen\",\"state\":\"on\",\"brightness\":40}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::DeviceCommand {
                device_id,
                state,
                brightness,
            } => {
                assert_eq!(device_id, "light.kitchen");
                assert_eq!(state, "on");
                assert_eq!(brightness, Some(40));

                let event = DaemonEvent::DeviceCommand {
                    device_id,
                    state,
                    brightness,
                };
                let serialized = event.to_line().unwrap();
                assert!(serialized.contains("\"type\":\"device_command\""));
                assert!(serialized.contains("\"brightness\":40"));
            }
            _ => panic!("Unexpected command variant"),
        }
    }

    #[test]
    fn test_device_state_changed_attributes() {
        let line = "{\"type\":\"device_state_changed\",\"id\":\"light.kitchen\",\"state\":\"on\",\"attributes\":{\"brightness\":102}}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::DeviceStateChanged {
                id,
                state,
                attributes,
            } => {
                assert_eq!(id, "light.kitchen");
                assert_eq!(state, "on");
                assert_eq!(attributes["brightness"], 102);

                let event = DaemonEvent::DeviceStateChanged {
                    id,
                    state,
                    attributes,
                };
                assert!(event.to_line().unwrap().contains("\"brightness\":102"));
            }
            _ => panic!("Unexpected command variant"),
        }
    }

    #[test]
    fn test_oauth_callback_protocol() {
        let line = "{\"type\":\"oauth_callback\",\"provider\":\"spotify\",\"callback_url\":\"http://localhost:8888/callback?code=abc&state=xyz\"}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::OAuthCallback {
                provider,
                callback_url,
            } => {
                assert_eq!(provider, "spotify");
                assert!(callback_url.contains("code=abc"));

                let event = DaemonEvent::OAuthCallback {
                    provider,
                    callback_url,
                };
                assert!(event.to_line().unwrap().contains("\"oauth_callback\""));
            }
            _ => panic!("Unexpected command variant"),
        }
    }

    #[test]
    fn test_timer_protocol() {
        let line = "{\"type\":\"timer_update\",\"timers\":[{\"id\":7,\"label\":\"5 minutes\",\"trigger_at\":1234.5}]}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::TimerUpdate { timers } => {
                assert_eq!(timers.len(), 1);
                assert_eq!(timers[0].id, 7);
                assert_eq!(timers[0].label, "5 minutes");
                assert!((timers[0].trigger_at - 1234.5).abs() < f64::EPSILON);

                let event = DaemonEvent::TimerUpdate { timers };
                let serialized = event.to_line().unwrap();
                assert!(serialized.contains("\"type\":\"timer_update\""));
                assert!(serialized.contains("\"id\":7"));
            }
            _ => panic!("Unexpected command variant"),
        }

        assert!(matches!(
            BrainCommand::from_line("{\"type\":\"get_timers\"}\n").unwrap(),
            BrainCommand::GetTimers
        ));
    }

    #[test]
    fn test_timer_command_protocol() {
        let cmd = BrainCommand::from_line(
            "{\"type\":\"timer_command\",\"action\":\"set\",\"seconds\":600}\n",
        )
        .unwrap();
        match cmd {
            BrainCommand::TimerCommand {
                action,
                id,
                seconds,
            } => {
                assert_eq!(action, "set");
                assert_eq!(id, None);
                assert_eq!(seconds, Some(600));

                let event = DaemonEvent::TimerCommand {
                    action,
                    id,
                    seconds,
                };
                assert!(event.to_line().unwrap().contains("\"seconds\":600"));
            }
            _ => panic!("Unexpected command variant"),
        }

        let cancel = BrainCommand::from_line(
            "{\"type\":\"timer_command\",\"action\":\"cancel\",\"id\":7}\n",
        )
        .unwrap();
        assert!(matches!(
            cancel,
            BrainCommand::TimerCommand {
                action,
                id: Some(7),
                ..
            } if action == "cancel"
        ));
    }

    #[test]
    fn test_audio_level_events() {
        let level = DaemonEvent::AudioLevel {
            rms: 123.4,
            noise_floor: 10.0,
            virtual_source: false,
            unavailable: false,
        };
        let line = level.to_line().unwrap();
        assert!(line.contains("\"type\":\"audio_level\""));
        assert!(line.contains("\"virtual_source\":false"));

        let result = DaemonEvent::TestToneResult { success: false };
        assert!(result
            .to_line()
            .unwrap()
            .contains("\"type\":\"test_tone_result\""));
    }

    #[test]
    fn test_speak_test_roundtrip() {
        let cmd = BrainCommand::from_line(
            "{\"type\":\"speak_test\",\"name\":\"Alex\",\"language\":\"en-US\"}\n",
        )
        .unwrap();
        assert!(matches!(
            cmd,
            BrainCommand::SpeakTest { ref name, ref language }
                if name == "Alex" && language == "en-US"
        ));

        let event = DaemonEvent::SpeakTest {
            name: "Alex".to_string(),
            language: "en-US".to_string(),
        };
        let line = event.to_line().unwrap();
        assert!(line.contains("\"type\":\"speak_test\""));
        assert!(line.contains("\"name\":\"Alex\""));
    }

    #[test]
    fn test_audio_and_media_commands() {
        let cmd =
            BrainCommand::from_line("{\"type\":\"audio_monitor\",\"enabled\":true}\n").unwrap();
        assert!(matches!(
            cmd,
            BrainCommand::SetAudioMonitor { enabled: true }
        ));

        assert!(matches!(
            BrainCommand::from_line("{\"type\":\"play_test_tone\"}\n").unwrap(),
            BrainCommand::PlayTestTone
        ));
        assert!(matches!(
            BrainCommand::from_line("{\"type\":\"stop_audio\"}\n").unwrap(),
            BrainCommand::StopAudio
        ));
        assert!(matches!(
            BrainCommand::from_line("{\"type\":\"wake_monitor\",\"enabled\":true}\n").unwrap(),
            BrainCommand::SetWakeMonitor { enabled: true }
        ));
        assert!(matches!(
            BrainCommand::from_line("{\"type\":\"wake_detected\",\"confidence\":0.82}\n").unwrap(),
            BrainCommand::WakeDetected { confidence } if (confidence - 0.82).abs() < 1e-6
        ));
        assert!(matches!(
            BrainCommand::from_line("{\"type\":\"utterance_rejected\"}\n").unwrap(),
            BrainCommand::UtteranceRejected
        ));
        assert!(DaemonEvent::UtteranceRejected
            .to_line()
            .unwrap()
            .contains("\"utterance_rejected\""));
        assert!(DaemonEvent::AudioFrame {
            data_base64: "AAAA".to_string(),
            timestamp: 1.5,
            playing: false,
        }
        .to_line()
        .unwrap()
        .contains("\"audio_frame\""));
        assert!(DaemonEvent::AudioFrame {
            data_base64: "AAAA".to_string(),
            timestamp: 1.5,
            playing: true,
        }
        .to_line()
        .unwrap()
        .contains("\"playing\":true"));
        assert!(matches!(
            BrainCommand::from_line("{\"type\":\"get_media_status\"}\n").unwrap(),
            BrainCommand::GetMediaStatus
        ));
        let media =
            BrainCommand::from_line("{\"type\":\"media_command\",\"action\":\"pause\"}\n").unwrap();
        match media {
            BrainCommand::MediaCommand { action } => {
                assert_eq!(action, "pause");
                let event = DaemonEvent::MediaCommand { action };
                assert!(event.to_line().unwrap().contains("\"media_command\""));
            }
            _ => panic!("Unexpected command variant"),
        }
    }

    #[test]
    fn test_device_list_protocol() {
        let line = "{\"type\":\"device_list\",\"devices\":[{\"id\":\"light.kitchen\",\"name\":\"Kitchen Light\",\"device_type\":\"light\",\"state\":\"on\",\"room\":\"Kitchen\",\"attributes\":{\"brightness\":80}}]}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::DeviceList { devices } => {
                assert_eq!(devices.len(), 1);
                assert_eq!(devices[0].id, "light.kitchen");
                assert_eq!(devices[0].attributes["brightness"], 80);

                let event = DaemonEvent::DeviceList { devices };
                let serialized = event.to_line().unwrap();
                assert!(serialized.contains("\"type\":\"device_list\""));
                assert!(serialized.contains("\"light.kitchen\""));
            }
            _ => panic!("Unexpected command variant"),
        }

        let get_devices = BrainCommand::from_line("{\"type\":\"get_devices\"}\n").unwrap();
        assert!(matches!(get_devices, BrainCommand::GetDevices));
    }

    #[test]
    fn test_media_status_preserves_nested_track() {
        let line = "{\"type\":\"media_status\",\"is_configured\":true,\"is_playing\":true,\"current_track\":{\"title\":\"Song\",\"artist\":\"Artist\",\"album\":\"Album\",\"album_art_url\":\"https://example/art.jpg\",\"duration_ms\":123000},\"progress_ms\":1000,\"volume_percent\":70,\"device_name\":\"Speaker\",\"device_id\":\"device-1\",\"access_token\":\"token\"}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::MediaStatus {
                is_playing,
                current_track,
                ..
            } => {
                assert!(is_playing);
                let track = current_track.expect("expected current track");
                assert_eq!(track.title, "Song");
                assert_eq!(track.duration_ms, 123000);

                let event = DaemonEvent::MediaStatus {
                    is_configured: true,
                    is_playing,
                    current_track: Some(track),
                    progress_ms: 1000,
                    volume_percent: 70,
                    device_name: "Speaker".to_string(),
                    device_id: "device-1".to_string(),
                    access_token: "token".to_string(),
                };
                let serialized = event.to_line().unwrap();
                assert!(serialized.contains("\"current_track\":{"));
                assert!(serialized.contains("\"title\":\"Song\""));
                assert!(serialized.contains("\"device_id\":\"device-1\""));
            }
            _ => panic!("Unexpected command variant"),
        }
    }

    #[test]
    fn test_config_update_serde() {
        let line = "{\"type\":\"config_update\",\"llm_provider\":\"groq\",\"gemini_api_key\":\"testkey\",\"gemini_model\":\"gemini-flash-latest\",\"groq_api_key\":\"gsk_test\",\"groq_model\":\"llama-test\",\"ollama_api_key\":\"\"}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::ConfigUpdate(payload) => {
                assert_eq!(payload.llm_provider.as_deref(), Some("groq"));
                assert_eq!(payload.gemini_api_key.as_deref(), Some("testkey"));
                assert_eq!(payload.gemini_model.as_deref(), Some("gemini-flash-latest"));
                assert_eq!(payload.groq_api_key.as_deref(), Some("gsk_test"));
                assert_eq!(payload.groq_model.as_deref(), Some("llama-test"));
                assert_eq!(payload.ollama_api_key.as_deref(), Some(""));
                assert_eq!(payload.openai_api_key, None);
            }
            _ => panic!("Unexpected command variant"),
        }
    }

    #[test]
    fn test_config_update_preserves_display_and_omits_none() {
        let line = "{\"type\":\"config_update\",\"display_dpi\":420,\"display_scale\":1.15,\"font_scale\":1.3,\"system_prompt\":\"be brief\",\"user_name\":\"An\"}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        let payload = match cmd {
            BrainCommand::ConfigUpdate(p) => p,
            _ => panic!("Unexpected command variant"),
        };
        let event_json = serde_json::to_string(&DaemonEvent::ConfigUpdate(payload)).unwrap();
        let val: serde_json::Value = serde_json::from_str(&event_json).unwrap();
        assert_eq!(val["display_dpi"], 420);
        assert_eq!(val["display_scale"], 1.15);
        assert_eq!(val["font_scale"], 1.3);
        assert_eq!(val["system_prompt"], "be brief");
        assert_eq!(val["user_name"], "An");
        assert!(val.get("webhost_enabled").is_none());
        assert!(val.get("nas_enabled").is_none());
        assert!(val.get("spotify_soloist_api_key").is_none());
    }

    #[test]
    fn test_config_update_preserves_screen_timeout_and_trigger_detected() {
        let line =
            "{\"type\":\"config_update\",\"dim_after_seconds\":60,\"blank_after_seconds\":300}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        let payload = match cmd {
            BrainCommand::ConfigUpdate(p) => p,
            _ => panic!("Unexpected command variant"),
        };
        let event_json = serde_json::to_string(&DaemonEvent::ConfigUpdate(payload)).unwrap();
        let val: serde_json::Value = serde_json::from_str(&event_json).unwrap();
        assert_eq!(val["dim_after_seconds"], 60);
        assert_eq!(val["blank_after_seconds"], 300);

        let trig = BrainCommand::from_line(
            "{\"type\":\"trigger_detected\",\"trigger_type\":\"silero_vad\",\"confidence\":0.9}\n",
        )
        .unwrap();
        assert_eq!(
            trig,
            BrainCommand::TriggerDetected {
                trigger_type: "silero_vad".to_string(),
                confidence: 0.9,
            }
        );
    }

    #[test]
    fn test_start_listening_roundtrip() {
        let cmd = BrainCommand::from_line("{\"type\":\"start_listening\"}\n").unwrap();
        assert_eq!(cmd, BrainCommand::StartListening);
        let ev_json = serde_json::to_string(&DaemonEvent::StartListening).unwrap();
        assert!(ev_json.contains("\"type\":\"start_listening\""));
        let cancel_cmd = BrainCommand::from_line("{\"type\":\"cancel_listening\"}\n").unwrap();
        assert_eq!(cancel_cmd, BrainCommand::CancelListening);
        let cancel_json = serde_json::to_string(&DaemonEvent::CancelListening).unwrap();
        assert!(cancel_json.contains("\"type\":\"cancel_listening\""));
    }

    #[test]
    fn test_play_audio_queue_and_more_flags() {
        let single = BrainCommand::from_line(
            "{\"type\":\"play_audio\",\"stream_id\":\"s1\",\"format\":\"wav\",\"data_base64\":\"AAAA\"}\n",
        )
        .unwrap();
        assert_eq!(
            single,
            BrainCommand::PlayAudio {
                stream_id: "s1".to_string(),
                format: "wav".to_string(),
                data_base64: "AAAA".to_string(),
                queue: false,
                more: false,
            }
        );

        let chained = BrainCommand::from_line(
            "{\"type\":\"play_audio\",\"stream_id\":\"s2\",\"format\":\"wav\",\"data_base64\":\"BBBB\",\"queue\":true,\"more\":true}\n",
        )
        .unwrap();
        assert_eq!(
            chained,
            BrainCommand::PlayAudio {
                stream_id: "s2".to_string(),
                format: "wav".to_string(),
                data_base64: "BBBB".to_string(),
                queue: true,
                more: true,
            }
        );
    }

    #[test]
    fn test_usb_and_document_protocol_roundtrip() {
        let usb = DaemonEvent::UsbStorageChanged {
            mounted: true,
            device: "/dev/sda1".to_string(),
            mount_point: "/run/victoria/usb".to_string(),
            doc_count: 2,
            audio_count: 5,
        };
        let line = usb.to_line().unwrap();
        assert!(line.contains("\"type\":\"usb_storage_changed\""));
        assert!(line.contains("\"doc_count\":2"));

        let import_cmd = BrainCommand::from_line("{\"type\":\"documents_import\"}\n").unwrap();
        assert!(matches!(import_cmd, BrainCommand::DocumentsImport));

        let get_cmd = BrainCommand::from_line("{\"type\":\"document_get\",\"id\":7}\n").unwrap();
        assert!(matches!(get_cmd, BrainCommand::DocumentGet { id: 7 }));
    }
}
