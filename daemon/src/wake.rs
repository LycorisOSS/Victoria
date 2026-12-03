//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use crate::trigger::SoundTrigger;
use std::collections::VecDeque;

#[derive(Debug, Clone)]
pub struct WakeGateConfig {
    pub silence_timeout_frames: usize,
    pub min_capture_frames: usize,
    pub max_utterance_frames: usize,
    pub stop_threshold: f32,
    pub preroll_frames: usize,
}

#[derive(Debug, PartialEq)]
pub enum WakeGateEvent {
    WakeStarted,
    Utterance(Vec<i16>),
}

#[derive(Debug)]
pub struct WakeGateOutput {
    pub rms: f32,
    pub stream: bool,
    pub event: Option<WakeGateEvent>,
}

pub struct WakeGate {
    config: WakeGateConfig,
    capturing: bool,
    samples: Vec<i16>,
    silent_frames: usize,
    captured_frames: usize,
    preroll: VecDeque<Vec<i16>>,
    noise_floor: f32,
}

impl WakeGate {
    pub fn new(config: WakeGateConfig) -> Self {
        let initial_noise = (config.stop_threshold * 0.2).max(50.0);
        Self {
            config,
            capturing: false,
            samples: Vec::new(),
            silent_frames: 0,
            captured_frames: 0,
            preroll: VecDeque::new(),
            noise_floor: initial_noise,
        }
    }

    pub fn is_active(&self) -> bool {
        self.capturing || !self.preroll.is_empty()
    }

    pub fn reset(&mut self) {
        self.capturing = false;
        self.samples.clear();
        self.silent_frames = 0;
        self.captured_frames = 0;
        self.preroll.clear();
    }

    pub fn process_frame(&mut self, samples: &[i16], detected: bool) -> WakeGateOutput {
        let rms = SoundTrigger::compute_rms(samples);

        if !self.capturing {
            if detected {
                self.capturing = true;
                self.samples.clear();
                for frame in self.preroll.drain(..) {
                    self.samples.extend(frame);
                }
                self.samples.extend_from_slice(samples);
                self.silent_frames = 0;
                self.captured_frames = 1;
                return WakeGateOutput {
                    rms,
                    stream: false,
                    event: Some(WakeGateEvent::WakeStarted),
                };
            }

            if self.config.preroll_frames > 0 {
                self.preroll.push_back(samples.to_vec());
                if self.preroll.len() > self.config.preroll_frames {
                    self.preroll.pop_front();
                }
            }
            if rms < self.config.stop_threshold.max(self.noise_floor * 2.5) {
                self.noise_floor = 0.95 * self.noise_floor + 0.05 * rms;
            }
            return WakeGateOutput {
                rms,
                stream: true,
                event: None,
            };
        }

        self.captured_frames += 1;
        self.samples.extend_from_slice(samples);

        let effective_stop = self.config.stop_threshold.max(self.noise_floor * 1.5);
        if rms >= effective_stop {
            self.silent_frames = 0;
        } else {
            self.silent_frames += 1;
        }

        let silence_reached = self.captured_frames >= self.config.min_capture_frames
            && self.silent_frames >= self.config.silence_timeout_frames;
        let max_duration_reached = self.captured_frames >= self.config.max_utterance_frames;

        if silence_reached || max_duration_reached {
            self.capturing = false;
            self.silent_frames = 0;
            self.captured_frames = 0;
            let samples = std::mem::take(&mut self.samples);
            return WakeGateOutput {
                rms,
                stream: false,
                event: Some(WakeGateEvent::Utterance(samples)),
            };
        }

        WakeGateOutput {
            rms,
            stream: false,
            event: None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config() -> WakeGateConfig {
        WakeGateConfig {
            silence_timeout_frames: 3,
            min_capture_frames: 2,
            max_utterance_frames: 20,
            stop_threshold: 100.0,
            preroll_frames: 2,
        }
    }

    #[test]
    fn test_idle_frames_stream_and_fill_preroll() {
        let mut gate = WakeGate::new(config());
        let frame = vec![0i16; 128];
        for _ in 0..5 {
            let out = gate.process_frame(&frame, false);
            assert!(out.stream);
            assert!(out.event.is_none());
        }
        assert!(gate.is_active());
    }

    #[test]
    fn test_detection_starts_capture_with_preroll() {
        let mut gate = WakeGate::new(config());
        let loud = vec![1000i16; 128];
        for _ in 0..2 {
            gate.process_frame(&loud, false);
        }

        let out = gate.process_frame(&loud, true);
        assert!(!out.stream);
        assert_eq!(out.event, Some(WakeGateEvent::WakeStarted));

        let out = gate.process_frame(&loud, false);
        assert!(!out.stream);
        assert!(out.event.is_none());

        let silence = vec![0i16; 128];
        let mut utterance = None;
        for _ in 0..5 {
            let out = gate.process_frame(&silence, false);
            if let Some(WakeGateEvent::Utterance(samples)) = out.event {
                utterance = Some(samples);
                break;
            }
        }
        let samples = utterance.expect("capture should end after silence");
        assert!(samples.len() >= 4 * 128);
        assert!(!gate.is_active());
    }

    #[test]
    fn test_capture_stops_at_max_duration() {
        let mut gate = WakeGate::new(WakeGateConfig {
            max_utterance_frames: 3,
            ..config()
        });
        let loud = vec![1000i16; 128];
        gate.process_frame(&loud, true);
        let mut utterance = None;
        for _ in 0..2 {
            if let Some(WakeGateEvent::Utterance(samples)) = gate.process_frame(&loud, false).event
            {
                utterance = Some(samples);
            }
        }
        assert!(utterance.is_some());
    }
}
