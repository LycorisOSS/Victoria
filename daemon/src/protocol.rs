//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use serde::{Deserialize, Serialize};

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
    #[serde(rename = "text_query")]
    TextQuery { text: String },
    #[serde(rename = "utterance_audio")]
    UtteranceAudio { format: String, data_base64: String },
    #[serde(rename = "assistant_response")]
    AssistantResponse {
        query: String,
        response: String,
        source: String,
        latency_ms: f64,
    },
    #[serde(rename = "playback_done")]
    PlaybackDone,
    #[serde(rename = "auth_error")]
    AuthError { message: String },
    #[serde(rename = "pong")]
    Pong,
    #[serde(rename = "media_status")]
    MediaStatus {
        #[serde(default)]
        is_configured: bool,
        #[serde(default)]
        is_playing: bool,
        #[serde(default)]
        title: String,
        #[serde(default)]
        artist: String,
        #[serde(default)]
        album: String,
        #[serde(default)]
        album_art_url: String,
        #[serde(default)]
        progress_ms: u64,
        #[serde(default)]
        duration_ms: u64,
        #[serde(default)]
        volume_percent: u8,
        #[serde(default)]
        device_name: String,
        #[serde(default)]
        access_token: String,
    },
    #[serde(rename = "device_state_changed")]
    DeviceStateChanged { id: String, state: String },
    #[serde(rename = "config_update")]
    ConfigUpdate {
        #[serde(default)]
        user_name: Option<String>,
        #[serde(default)]
        language: Option<String>,
        #[serde(default)]
        llm_provider: Option<String>,
        #[serde(default)]
        gemini_api_key: Option<String>,
        #[serde(default)]
        openai_api_key: Option<String>,
        #[serde(default)]
        openai_base_url: Option<String>,
        #[serde(default)]
        openai_model: Option<String>,
        #[serde(default)]
        ollama_endpoint: Option<String>,
        #[serde(default)]
        ollama_model: Option<String>,
        #[serde(default)]
        smarthome_provider: Option<String>,
        #[serde(default)]
        ha_url: Option<String>,
        #[serde(default)]
        ha_token: Option<String>,
        #[serde(default)]
        spotify_client_id: Option<String>,
        #[serde(default)]
        spotify_client_secret: Option<String>,
        #[serde(default)]
        spotify_refresh_token: Option<String>,
    },
    #[serde(rename = "start_oauth")]
    StartOAuth { provider: String },
    #[serde(rename = "config_response")]
    ConfigResponse { success: bool, message: String },
    #[serde(rename = "oauth_prompt")]
    OAuthPrompt {
        provider: String,
        user_code: String,
        verification_url: String,
        #[serde(default)]
        expires_in: u64,
    },
    #[serde(rename = "oauth_success")]
    OAuthSuccess { provider: String },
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
    },
    #[serde(rename = "play_audio")]
    PlayAudio {
        #[serde(default)]
        stream_id: String,
        format: String,
        data_base64: String,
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
        title: String,
        #[serde(default)]
        artist: String,
        #[serde(default)]
        album: String,
        #[serde(default)]
        album_art_url: String,
        #[serde(default)]
        progress_ms: u64,
        #[serde(default)]
        duration_ms: u64,
        #[serde(default)]
        volume_percent: u8,
        #[serde(default)]
        device_name: String,
        #[serde(default)]
        access_token: String,
    },
    #[serde(rename = "media_command")]
    MediaCommand { action: String },
    #[serde(rename = "device_command")]
    DeviceCommand { device_id: String, state: String },
    #[serde(rename = "device_state_changed")]
    DeviceStateChanged { id: String, state: String },
    #[serde(rename = "config_update")]
    ConfigUpdate {
        #[serde(default)]
        user_name: Option<String>,
        #[serde(default)]
        language: Option<String>,
        #[serde(default)]
        llm_provider: Option<String>,
        #[serde(default)]
        gemini_api_key: Option<String>,
        #[serde(default)]
        openai_api_key: Option<String>,
        #[serde(default)]
        openai_base_url: Option<String>,
        #[serde(default)]
        openai_model: Option<String>,
        #[serde(default)]
        ollama_endpoint: Option<String>,
        #[serde(default)]
        ollama_model: Option<String>,
        #[serde(default)]
        smarthome_provider: Option<String>,
        #[serde(default)]
        ha_url: Option<String>,
        #[serde(default)]
        ha_token: Option<String>,
        #[serde(default)]
        spotify_client_id: Option<String>,
        #[serde(default)]
        spotify_client_secret: Option<String>,
        #[serde(default)]
        spotify_refresh_token: Option<String>,
    },
    #[serde(rename = "start_oauth")]
    StartOAuth { provider: String },
    #[serde(rename = "config_response")]
    ConfigResponse { success: bool, message: String },
    #[serde(rename = "oauth_prompt")]
    OAuthPrompt {
        provider: String,
        user_code: String,
        verification_url: String,
        #[serde(default)]
        expires_in: u64,
    },
    #[serde(rename = "oauth_success")]
    OAuthSuccess { provider: String },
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
    fn test_config_update_serde() {
        let line = "{\"type\":\"config_update\",\"llm_provider\":\"gemini\",\"gemini_api_key\":\"testkey\"}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::ConfigUpdate {
                llm_provider,
                gemini_api_key,
                ..
            } => {
                assert_eq!(llm_provider.as_deref(), Some("gemini"));
                assert_eq!(gemini_api_key.as_deref(), Some("testkey"));
            }
            _ => panic!("Unexpected command variant"),
        }
    }
}
