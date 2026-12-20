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
    pub adaptive_noise: bool,
    pub max_adaptive_threshold_ratio: f32,
    pub max_continuations: usize,
}

#[derive(Debug, PartialEq)]
pub enum WakeGateEvent {
    WakeStarted,
    /// A full utterance. `more` is set when the max-duration cap was reached,
    /// meaning capture continues into a follow-up utterance.
    Utterance {
        samples: Vec<i16>,
        more: bool,
    },
}

#[derive(Debug)]
pub struct WakeGateOutput {
    pub rms: f32,
    pub noise_floor: f32,
    pub stream: bool,
    pub event: Option<WakeGateEvent>,
}

pub struct WakeGate {
    config: WakeGateConfig,
    capturing: bool,
    samples: Vec<i16>,
    silent_frames: usize,
    speech_frames: usize,
    captured_frames: usize,
    continuations: usize,
    min_active_rms: f32,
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
            speech_frames: 0,
            captured_frames: 0,
            continuations: 0,
            min_active_rms: f32::MAX,
            preroll: VecDeque::new(),
            noise_floor: initial_noise,
        }
    }

    pub fn is_active(&self) -> bool {
        self.capturing || !self.preroll.is_empty()
    }

    pub fn is_capturing(&self) -> bool {
        self.capturing
    }

    pub fn reset(&mut self) {
        self.capturing = false;
        self.samples.clear();
        if self.samples.capacity() > 32768 {
            self.samples.shrink_to(16384);
        }
        self.silent_frames = 0;
        self.speech_frames = 0;
        self.captured_frames = 0;
        self.continuations = 0;
        self.min_active_rms = f32::MAX;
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
                self.speech_frames = 0;
                self.captured_frames = 1;
                self.continuations = 0;
                self.min_active_rms = rms;
                return WakeGateOutput {
                    rms,
                    noise_floor: self.noise_floor,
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
            if self.config.adaptive_noise
                && rms < self.config.stop_threshold.max(self.noise_floor * 2.5)
            {
                self.noise_floor = 0.95 * self.noise_floor + 0.05 * rms;
            }
            return WakeGateOutput {
                rms,
                noise_floor: self.noise_floor,
                stream: true,
                event: None,
            };
        }

        self.captured_frames += 1;
        if rms < self.min_active_rms {
            self.min_active_rms = rms;
        }
        self.samples.extend_from_slice(samples);

        let effective_stop = if self.config.adaptive_noise {
            let max_adaptive =
                self.config.stop_threshold * self.config.max_adaptive_threshold_ratio.max(1.0);
            self.config
                .stop_threshold
                .max((self.noise_floor * 1.5).min(max_adaptive))
        } else {
            self.config.stop_threshold
        };
        if rms >= effective_stop {
            self.silent_frames = 0;
            self.speech_frames += 1;
        } else {
            self.silent_frames += 1;
        }

        // Wait longer for the user to begin speaking after the wake word,
        // then cut off immediately once speech has started and stopped.
        let required_silence = if self.speech_frames > 0 {
            self.config.silence_timeout_frames
        } else {
            self.config.silence_timeout_frames.saturating_mul(3)
        };
        let silence_reached = self.captured_frames >= self.config.min_capture_frames
            && self.silent_frames >= required_silence;
        let max_duration_reached = self.captured_frames >= self.config.max_utterance_frames;

        if silence_reached {
            self.capturing = false;
            self.silent_frames = 0;
            self.speech_frames = 0;
            self.captured_frames = 0;
            self.continuations = 0;
            self.min_active_rms = f32::MAX;
            let samples = std::mem::take(&mut self.samples);
            return WakeGateOutput {
                rms,
                noise_floor: self.noise_floor,
                stream: false,
                event: Some(WakeGateEvent::Utterance {
                    samples,
                    more: false,
                }),
            };
        }

        if max_duration_reached {
            let samples = std::mem::take(&mut self.samples);
            self.captured_frames = 0;
            self.silent_frames = 0;
            if self.continuations < self.config.max_continuations {
                self.continuations += 1;
                return WakeGateOutput {
                    rms,
                    noise_floor: self.noise_floor,
                    stream: false,
                    event: Some(WakeGateEvent::Utterance {
                        samples,
                        more: true,
                    }),
                };
            }
            if self.config.adaptive_noise && self.min_active_rms < f32::MAX {
                self.noise_floor = self.noise_floor.max(self.min_active_rms);
            }
            self.capturing = false;
            self.continuations = 0;
            self.min_active_rms = f32::MAX;
            return WakeGateOutput {
                rms,
                noise_floor: self.noise_floor,
                stream: false,
                event: Some(WakeGateEvent::Utterance {
                    samples,
                    more: false,
                }),
            };
        }

        WakeGateOutput {
            rms,
            noise_floor: self.noise_floor,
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
            adaptive_noise: true,
            max_adaptive_threshold_ratio: 1.25,
            max_continuations: 2,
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
            if let Some(WakeGateEvent::Utterance { samples, more }) = out.event {
                assert!(!more, "a silence-terminated utterance is final");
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
            if let Some(WakeGateEvent::Utterance { samples, more }) =
                gate.process_frame(&loud, false).event
            {
                assert!(more, "a max-duration hand-off is a continuation");
                utterance = Some(samples);
            }
        }
        assert!(utterance.is_some());
    }

    #[test]
    fn test_max_duration_keeps_capturing() {
        let mut gate = WakeGate::new(WakeGateConfig {
            max_utterance_frames: 3,
            ..config()
        });
        let loud = vec![1000i16; 128];
        gate.process_frame(&loud, true);
        let mut chunks = 0;
        let mut total = 0usize;
        for _ in 0..9 {
            if let Some(WakeGateEvent::Utterance { samples, more }) =
                gate.process_frame(&loud, false).event
            {
                chunks += 1;
                total += samples.len();
                if !more {
                    break;
                }
            }
        }
        // 3 frames per chunk: 2 continuations + 1 final forced end.
        assert_eq!(chunks, 3);
        assert_eq!(total, 9 * 128);
        assert!(!gate.is_active());
    }

    #[test]
    fn test_continuation_finishes_on_silence() {
        let mut gate = WakeGate::new(WakeGateConfig {
            max_utterance_frames: 3,
            ..config()
        });
        let loud = vec![1000i16; 128];
        gate.process_frame(&loud, true);
        gate.process_frame(&loud, false);
        gate.process_frame(&loud, false);
        gate.process_frame(&loud, false);
        let silence = vec![0i16; 128];
        let mut final_seen = false;
        for _ in 0..6 {
            if let Some(WakeGateEvent::Utterance { more, .. }) =
                gate.process_frame(&silence, false).event
            {
                if !more {
                    final_seen = true;
                    break;
                }
            }
        }
        assert!(final_seen, "continuation must terminate on silence");
        assert!(!gate.is_active());
    }
}
