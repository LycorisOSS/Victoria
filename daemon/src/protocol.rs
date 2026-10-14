//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum DaemonEvent {
    #[serde(rename = "daemon_ready")]
    Ready {
        sample_rate: u32,
        channels: u16,
    },
    #[serde(rename = "trigger_detected")]
    TriggerDetected {
        trigger_type: String,
        confidence: f32,
    },
    #[serde(rename = "utterance_transcribed")]
    UtteranceTranscribed {
        text: String,
    },
    #[serde(rename = "text_query")]
    TextQuery {
        text: String,
    },
    #[serde(rename = "utterance_audio")]
    UtteranceAudio {
        format: String,
        data_base64: String,
    },
    #[serde(rename = "assistant_response")]
    AssistantResponse {
        query: String,
        response: String,
        source: String,
        latency_ms: f64,
    },
    #[serde(rename = "playback_done")]
    PlaybackDone,
    #[serde(rename = "pong")]
    Pong,
}


#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum BrainCommand {
    #[serde(rename = "client_hello")]
    ClientHello {
        client: String,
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
        let line = "{\"type\":\"client_hello\",\"client\":\"test-brain\"}\n";
        let cmd = BrainCommand::from_line(line).unwrap();
        match cmd {
            BrainCommand::ClientHello { client } => assert_eq!(client, "test-brain"),
            _ => panic!("Unexpected command variant"),
        }
    }
}
