//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum TriggerState {
    Idle,
    Active,
}

#[derive(Debug, Clone)]
pub struct TriggerResult {
    pub state: TriggerState,
    pub started: bool,
    pub ended: bool,
    /// True when the max-duration cap ended this utterance and capture
    /// continues into a follow-up chunk.
    pub continued: bool,
    pub rms: f32,
    pub noise_floor: f32,
    pub confidence: f32,
}

#[derive(Debug, Clone)]
pub struct SoundTriggerConfig {
    pub energy_threshold: f32,
    pub silence_timeout_frames: usize,
    pub min_speech_frames: usize,
    pub max_utterance_frames: usize,
    pub hysteresis_ratio: f32,
    pub adaptive_noise: bool,
    pub noise_adapt_rate: f32,
    /// Upper bound on the adaptive start threshold as a multiple of
    /// `energy_threshold`. Prevents a loud room from making the assistant deaf.
    pub max_adaptive_threshold_ratio: f32,
    /// Maximum consecutive max-duration continuation chunks before forcing
    /// the utterance to finish and adapting the noise floor.
    pub max_continuations: usize,
}

impl Default for SoundTriggerConfig {
    fn default() -> Self {
        Self {
            energy_threshold: 750.0,
            silence_timeout_frames: 15,
            min_speech_frames: 5,
            max_utterance_frames: 1000,
            hysteresis_ratio: 0.7,
            adaptive_noise: true,
            noise_adapt_rate: 0.05,
            max_adaptive_threshold_ratio: 4.0,
            max_continuations: 2,
        }
    }
}

pub struct SoundTrigger {
    pub config: SoundTriggerConfig,
    state: TriggerState,
    silent_frames_count: usize,
    active_frames_count: usize,
    consecutive_speech_frames: usize,
    continuations_count: usize,
    min_active_rms: f32,
    noise_floor: f32,
}

impl SoundTrigger {
    #[allow(dead_code)]
    pub fn new(energy_threshold: f32, silence_timeout_frames: usize) -> Self {
        Self::with_config(SoundTriggerConfig {
            energy_threshold,
            silence_timeout_frames,
            min_speech_frames: 1,
            ..Default::default()
        })
    }

    pub fn with_config(config: SoundTriggerConfig) -> Self {
        let initial_noise = (config.energy_threshold * 0.1).max(50.0);
        Self {
            config,
            state: TriggerState::Idle,
            silent_frames_count: 0,
            active_frames_count: 0,
            consecutive_speech_frames: 0,
            continuations_count: 0,
            min_active_rms: f32::MAX,
            noise_floor: initial_noise,
        }
    }

    pub fn compute_rms(samples: &[i16]) -> f32 {
        if samples.is_empty() {
            return 0.0;
        }
        let sum_sq: f64 = samples.iter().map(|&s| (s as f64) * (s as f64)).sum();
        (sum_sq / samples.len() as f64).sqrt() as f32
    }

    #[allow(dead_code)]
    pub fn noise_floor(&self) -> f32 {
        self.noise_floor
    }

    pub fn process_frame(&mut self, samples: &[i16]) -> TriggerResult {
        let rms = Self::compute_rms(samples);
        let mut trigger_started = false;
        let mut trigger_ended = false;
        let mut trigger_continued = false;

        let effective_start_threshold = if self.config.adaptive_noise {
            let ceiling = self.config.energy_threshold * self.config.max_adaptive_threshold_ratio;
            self.config
                .energy_threshold
                .max((self.noise_floor * 2.5).min(ceiling))
        } else {
            self.config.energy_threshold
        };

        let effective_stop_threshold = if self.config.adaptive_noise {
            let adaptive_stop = (self.noise_floor * 1.8).max(effective_start_threshold * 0.35);
            adaptive_stop.min(effective_start_threshold * self.config.hysteresis_ratio)
        } else {
            effective_start_threshold * self.config.hysteresis_ratio
        };

        match self.state {
            TriggerState::Idle => {
                if self.config.adaptive_noise && rms < effective_start_threshold {
                    self.noise_floor = (1.0 - self.config.noise_adapt_rate) * self.noise_floor
                        + self.config.noise_adapt_rate * rms;
                }

                if rms >= effective_start_threshold {
                    self.consecutive_speech_frames += 1;
                    if self.consecutive_speech_frames >= self.config.min_speech_frames {
                        self.state = TriggerState::Active;
                        self.silent_frames_count = 0;
                        self.active_frames_count = self.consecutive_speech_frames;
                        self.continuations_count = 0;
                        self.min_active_rms = rms;
                        trigger_started = true;
                    }
                } else {
                    self.consecutive_speech_frames = 0;
                }
            }
            TriggerState::Active => {
                self.active_frames_count += 1;
                if rms < self.min_active_rms {
                    self.min_active_rms = rms;
                }

                if rms >= effective_stop_threshold {
                    self.silent_frames_count = 0;
                } else {
                    self.silent_frames_count += 1;
                }

                let silence_reached =
                    self.silent_frames_count >= self.config.silence_timeout_frames;
                let max_duration_reached =
                    self.active_frames_count >= self.config.max_utterance_frames;

                if silence_reached {
                    self.state = TriggerState::Idle;
                    self.silent_frames_count = 0;
                    self.active_frames_count = 0;
                    self.consecutive_speech_frames = 0;
                    self.continuations_count = 0;
                    self.min_active_rms = f32::MAX;
                    trigger_ended = true;
                } else if max_duration_reached {
                    if self.continuations_count < self.config.max_continuations {
                        // Emit the chunk and keep listening for the rest of the
                        // command instead of discarding it at the cap.
                        self.continuations_count += 1;
                        self.active_frames_count = 0;
                        self.silent_frames_count = 0;
                        trigger_ended = true;
                        trigger_continued = true;
                    } else {
                        // Sustained noise (e.g. speakerphone AGC) never dropped
                        // below the stop threshold; force-end and lift the floor.
                        if self.config.adaptive_noise && self.min_active_rms < f32::MAX {
                            self.noise_floor = self.noise_floor.max(self.min_active_rms);
                        }
                        self.state = TriggerState::Idle;
                        self.silent_frames_count = 0;
                        self.active_frames_count = 0;
                        self.consecutive_speech_frames = 0;
                        self.continuations_count = 0;
                        self.min_active_rms = f32::MAX;
                        trigger_ended = true;
                        trigger_continued = false;
                    }
                }
            }
        }

        let snr = if self.noise_floor > 0.0 {
            rms / self.noise_floor
        } else {
            1.0
        };
        let confidence = (snr / 4.0).clamp(0.6, 0.99);

        TriggerResult {
            state: self.state,
            started: trigger_started,
            ended: trigger_ended,
            continued: trigger_continued,
            rms,
            noise_floor: self.noise_floor,
            confidence,
        }
    }

    #[allow(dead_code)]
    pub fn state(&self) -> TriggerState {
        self.state
    }

    pub fn reset(&mut self) {
        self.state = TriggerState::Idle;
        self.silent_frames_count = 0;
        self.active_frames_count = 0;
        self.consecutive_speech_frames = 0;
        self.continuations_count = 0;
        self.min_active_rms = f32::MAX;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_rms_zero() {
        let samples = vec![0i16; 512];
        assert_eq!(SoundTrigger::compute_rms(&samples), 0.0);
    }

    #[test]
    fn test_rms_nonzero() {
        let samples = vec![1000i16; 512];
        let rms = SoundTrigger::compute_rms(&samples);
        assert!((rms - 1000.0).abs() < 1e-3);
    }

    #[test]
    fn test_trigger_state_transition() {
        let mut trigger = SoundTrigger::new(500.0, 2);
        assert_eq!(trigger.state(), TriggerState::Idle);

        // Frame with high energy
        let loud_frame = vec![1000i16; 256];
        let res = trigger.process_frame(&loud_frame);
        assert_eq!(res.state, TriggerState::Active);
        assert!(res.started);
        assert!(!res.ended);

        // Silence frame 1
        let quiet_frame = vec![10i16; 256];
        let res = trigger.process_frame(&quiet_frame);
        assert_eq!(res.state, TriggerState::Active);
        assert!(!res.started);
        assert!(!res.ended);

        // Silence frame 2 -> reaches silence_timeout_frames
        let res = trigger.process_frame(&quiet_frame);
        assert_eq!(res.state, TriggerState::Idle);
        assert!(!res.started);
        assert!(res.ended);
    }

    #[test]
    fn test_impulse_rejection() {
        let config = SoundTriggerConfig {
            energy_threshold: 500.0,
            min_speech_frames: 3,
            adaptive_noise: false,
            ..Default::default()
        };

        let mut trigger = SoundTrigger::with_config(config);
        let loud_frame = vec![1000i16; 256];
        let quiet_frame = vec![10i16; 256];

        // Frame 1 of loud noise: should not trigger yet
        let res1 = trigger.process_frame(&loud_frame);
        assert_eq!(res1.state, TriggerState::Idle);
        assert!(!res1.started);

        // Quiet frame resets speech count
        let res2 = trigger.process_frame(&quiet_frame);
        assert_eq!(res2.state, TriggerState::Idle);

        // Now 3 consecutive loud frames
        assert!(!trigger.process_frame(&loud_frame).started);
        assert!(!trigger.process_frame(&loud_frame).started);
        let res_final = trigger.process_frame(&loud_frame);
        assert_eq!(res_final.state, TriggerState::Active);
        assert!(res_final.started);
    }

    #[test]
    fn test_hysteresis() {
        let config = SoundTriggerConfig {
            energy_threshold: 1000.0,
            hysteresis_ratio: 0.5, // stop threshold is 500.0
            silence_timeout_frames: 2,
            min_speech_frames: 1,
            adaptive_noise: false,
            ..Default::default()
        };

        let mut trigger = SoundTrigger::with_config(config);
        let loud_frame = vec![1200i16; 256];
        let medium_frame = vec![700i16; 256]; // below 1000, but above 500 (hysteresis zone)
        let quiet_frame = vec![100i16; 256]; // below 500

        // Trigger starts
        assert!(trigger.process_frame(&loud_frame).started);

        // Medium frame is sustained speech because of hysteresis
        let res_med = trigger.process_frame(&medium_frame);
        assert_eq!(res_med.state, TriggerState::Active);
        assert!(!res_med.ended);

        // Quiet frames drop below hysteresis stop threshold
        trigger.process_frame(&quiet_frame);
        let res_quiet2 = trigger.process_frame(&quiet_frame);
        assert_eq!(res_quiet2.state, TriggerState::Idle);
        assert!(res_quiet2.ended);
    }

    #[test]
    fn test_max_utterance_timeout() {
        let config = SoundTriggerConfig {
            energy_threshold: 500.0,
            min_speech_frames: 1,
            max_utterance_frames: 3,
            adaptive_noise: false,
            ..Default::default()
        };

        let mut trigger = SoundTrigger::with_config(config);
        let loud_frame = vec![800i16; 256];

        // Frame 1: active (started)
        let r1 = trigger.process_frame(&loud_frame);
        assert!(r1.started);

        // Frame 2: active
        let r2 = trigger.process_frame(&loud_frame);
        assert_eq!(r2.state, TriggerState::Active);

        // Frame 3: reaches max_utterance_frames -> chunk handed off, capture continues
        let r3 = trigger.process_frame(&loud_frame);
        assert_eq!(r3.state, TriggerState::Active);
        assert!(r3.ended);
        assert!(r3.continued);
    }

    #[test]
    fn test_max_duration_does_not_end_capture() {
        let config = SoundTriggerConfig {
            energy_threshold: 500.0,
            min_speech_frames: 1,
            max_utterance_frames: 3,
            max_continuations: 2,
            adaptive_noise: false,
            ..Default::default()
        };

        let mut trigger = SoundTrigger::with_config(config);
        let loud_frame = vec![800i16; 256];

        let mut continued_chunks = 0;
        let mut final_chunks = 0;
        for _ in 0..9 {
            let r = trigger.process_frame(&loud_frame);
            if r.ended {
                if r.continued {
                    continued_chunks += 1;
                } else {
                    final_chunks += 1;
                }
            }
        }
        // Two continuation hand-offs followed by a forced final chunk so an
        // AGC mic can never trap the daemon in Active forever.
        assert_eq!(continued_chunks, 2);
        assert_eq!(final_chunks, 1);
        assert_eq!(trigger.state(), TriggerState::Idle);
    }

    #[test]
    fn test_agc_noise_floor_forces_end_and_adapts() {
        let config = SoundTriggerConfig {
            energy_threshold: 500.0,
            min_speech_frames: 1,
            max_utterance_frames: 3,
            max_continuations: 1,
            adaptive_noise: true,
            max_adaptive_threshold_ratio: 4.0,
            ..Default::default()
        };
        let mut trigger = SoundTrigger::with_config(config);
        let agc_floor = vec![650i16; 256];

        for _ in 0..6 {
            trigger.process_frame(&agc_floor);
        }
        assert_eq!(trigger.state(), TriggerState::Idle);
        assert!(trigger.noise_floor() >= 640.0);
        // After adapting to the AGC floor, the same floor must not re-trigger.
        assert!(!trigger.process_frame(&agc_floor).started);
    }

    #[test]
    fn test_noise_floor_cannot_deafen_assistant() {
        let config = SoundTriggerConfig {
            energy_threshold: 450.0,
            adaptive_noise: true,
            noise_adapt_rate: 0.05,
            max_adaptive_threshold_ratio: 1.25,
            ..Default::default()
        };
        let mut trigger = SoundTrigger::with_config(config);
        // 5 s of room noise at RMS 300 adapts the floor upward.
        for _ in 0..156 {
            trigger.process_frame(&vec![300i16; 512]);
        }
        // Soft speech at RMS 600 must still start a command.
        let mut started = false;
        for _ in 0..5 {
            if trigger.process_frame(&vec![600i16; 512]).started {
                started = true;
            }
        }
        assert!(started, "adaptive threshold must stay within its ceiling");
    }

    #[test]
    fn test_adaptive_noise_floor() {
        let config = SoundTriggerConfig {
            energy_threshold: 1000.0,
            adaptive_noise: true,
            noise_adapt_rate: 0.5,
            ..Default::default()
        };

        let mut trigger = SoundTrigger::with_config(config);
        let initial_noise = trigger.noise_floor();

        // Feed soft ambient noise frame (RMS = 200)
        let ambient_frame = vec![200i16; 256];
        trigger.process_frame(&ambient_frame);

        // Noise floor should adapt upwards towards 200
        assert!(trigger.noise_floor() > initial_noise);
    }

    #[test]
    fn test_reset() {
        let mut trigger = SoundTrigger::new(500.0, 5);
        let loud_frame = vec![1000i16; 256];
        trigger.process_frame(&loud_frame);
        assert_eq!(trigger.state(), TriggerState::Active);

        trigger.reset();
        assert_eq!(trigger.state(), TriggerState::Idle);
    }

    #[test]
    fn test_adaptive_stop_floor_holds_soft_speech() {
        let config = SoundTriggerConfig {
            energy_threshold: 750.0,
            hysteresis_ratio: 0.7,
            silence_timeout_frames: 2,
            min_speech_frames: 2,
            adaptive_noise: true,
            ..Default::default()
        };
        let mut trigger = SoundTrigger::with_config(config);
        let room_noise = vec![100i16; 512];
        for _ in 0..20 {
            trigger.process_frame(&room_noise);
        }

        let speech_onset = vec![1000i16; 512];
        assert!(!trigger.process_frame(&speech_onset).started);
        assert!(trigger.process_frame(&speech_onset).started);

        // Soft trailing speech (RMS 320, below 750 * 0.7 = 525 but well above
        // the 100 RMS room floor) must keep the utterance active.
        let soft_speech = vec![320i16; 512];
        for _ in 0..5 {
            let res = trigger.process_frame(&soft_speech);
            assert_eq!(res.state, TriggerState::Active);
            assert!(!res.ended);
        }

        // True room silence (RMS 100) still ends the utterance cleanly.
        assert!(!trigger.process_frame(&room_noise).ended);
        let ended = trigger.process_frame(&room_noise);
        assert!(ended.ended);
        assert_eq!(ended.state, TriggerState::Idle);
    }
}
