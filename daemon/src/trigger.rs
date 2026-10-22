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
}

impl Default for SoundTriggerConfig {
    fn default() -> Self {
        Self {
            energy_threshold: 2000.0,
            silence_timeout_frames: 15,
            min_speech_frames: 2,
            max_utterance_frames: 350,
            hysteresis_ratio: 0.6,
            adaptive_noise: true,
            noise_adapt_rate: 0.05,
        }
    }
}

pub struct SoundTrigger {
    pub config: SoundTriggerConfig,
    state: TriggerState,
    silent_frames_count: usize,
    active_frames_count: usize,
    consecutive_speech_frames: usize,
    noise_floor: f32,
}

impl SoundTrigger {
    #[allow(dead_code)]
    pub fn new(energy_threshold: f32, silence_timeout_frames: usize) -> Self {
        let mut config = SoundTriggerConfig::default();
        config.energy_threshold = energy_threshold;
        config.silence_timeout_frames = silence_timeout_frames;
        config.min_speech_frames = 1;
        Self::with_config(config)
    }

    pub fn with_config(config: SoundTriggerConfig) -> Self {
        let initial_noise = (config.energy_threshold * 0.1).max(50.0);
        Self {
            config,
            state: TriggerState::Idle,
            silent_frames_count: 0,
            active_frames_count: 0,
            consecutive_speech_frames: 0,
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
    pub fn current_noise_floor(&self) -> f32 {
        self.noise_floor
    }

    #[allow(dead_code)]
    pub fn process_frame(&mut self, samples: &[i16]) -> (TriggerState, bool, bool) {
        let res = self.process_frame_extended(samples);
        (res.state, res.started, res.ended)
    }

    pub fn process_frame_extended(&mut self, samples: &[i16]) -> TriggerResult {
        let rms = Self::compute_rms(samples);
        let mut trigger_started = false;
        let mut trigger_ended = false;

        let effective_start_threshold = if self.config.adaptive_noise {
            self.config.energy_threshold.max(self.noise_floor * 2.5)
        } else {
            self.config.energy_threshold
        };

        let effective_stop_threshold = effective_start_threshold * self.config.hysteresis_ratio;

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
                        trigger_started = true;
                    }
                } else {
                    self.consecutive_speech_frames = 0;
                }
            }
            TriggerState::Active => {
                self.active_frames_count += 1;

                if rms >= effective_stop_threshold {
                    self.silent_frames_count = 0;
                } else {
                    self.silent_frames_count += 1;
                }

                let silence_reached = self.silent_frames_count >= self.config.silence_timeout_frames;
                let max_duration_reached = self.active_frames_count >= self.config.max_utterance_frames;

                if silence_reached || max_duration_reached {
                    self.state = TriggerState::Idle;
                    self.silent_frames_count = 0;
                    self.active_frames_count = 0;
                    self.consecutive_speech_frames = 0;
                    trigger_ended = true;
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
            rms,
            noise_floor: self.noise_floor,
            confidence,
        }
    }

    #[allow(dead_code)]
    pub fn current_state(&self) -> TriggerState {
        self.state
    }

    pub fn reset(&mut self) {
        self.state = TriggerState::Idle;
        self.silent_frames_count = 0;
        self.active_frames_count = 0;
        self.consecutive_speech_frames = 0;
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
        assert_eq!(trigger.current_state(), TriggerState::Idle);

        // Frame with high energy
        let loud_frame = vec![1000i16; 256];
        let (state, started, ended) = trigger.process_frame(&loud_frame);
        assert_eq!(state, TriggerState::Active);
        assert!(started);
        assert!(!ended);

        // Silence frame 1
        let quiet_frame = vec![10i16; 256];
        let (state, started, ended) = trigger.process_frame(&quiet_frame);
        assert_eq!(state, TriggerState::Active);
        assert!(!started);
        assert!(!ended);

        // Silence frame 2 -> reaches silence_timeout_frames
        let (state, started, ended) = trigger.process_frame(&quiet_frame);
        assert_eq!(state, TriggerState::Idle);
        assert!(!started);
        assert!(ended);
    }

    #[test]
    fn test_impulse_rejection() {
        let mut config = SoundTriggerConfig::default();
        config.energy_threshold = 500.0;
        config.min_speech_frames = 3;
        config.adaptive_noise = false;

        let mut trigger = SoundTrigger::with_config(config);
        let loud_frame = vec![1000i16; 256];
        let quiet_frame = vec![10i16; 256];

        // Frame 1 of loud noise: should not trigger yet
        let res1 = trigger.process_frame_extended(&loud_frame);
        assert_eq!(res1.state, TriggerState::Idle);
        assert!(!res1.started);

        // Quiet frame resets speech count
        let res2 = trigger.process_frame_extended(&quiet_frame);
        assert_eq!(res2.state, TriggerState::Idle);

        // Now 3 consecutive loud frames
        assert!(!trigger.process_frame_extended(&loud_frame).started);
        assert!(!trigger.process_frame_extended(&loud_frame).started);
        let res_final = trigger.process_frame_extended(&loud_frame);
        assert_eq!(res_final.state, TriggerState::Active);
        assert!(res_final.started);
    }

    #[test]
    fn test_hysteresis() {
        let mut config = SoundTriggerConfig::default();
        config.energy_threshold = 1000.0;
        config.hysteresis_ratio = 0.5; // stop threshold is 500.0
        config.silence_timeout_frames = 2;
        config.min_speech_frames = 1;
        config.adaptive_noise = false;

        let mut trigger = SoundTrigger::with_config(config);
        let loud_frame = vec![1200i16; 256];
        let medium_frame = vec![700i16; 256]; // below 1000, but above 500 (hysteresis zone)
        let quiet_frame = vec![100i16; 256]; // below 500

        // Trigger starts
        assert!(trigger.process_frame_extended(&loud_frame).started);

        // Medium frame is sustained speech because of hysteresis
        let res_med = trigger.process_frame_extended(&medium_frame);
        assert_eq!(res_med.state, TriggerState::Active);
        assert!(!res_med.ended);

        // Quiet frames drop below hysteresis stop threshold
        trigger.process_frame_extended(&quiet_frame);
        let res_quiet2 = trigger.process_frame_extended(&quiet_frame);
        assert_eq!(res_quiet2.state, TriggerState::Idle);
        assert!(res_quiet2.ended);
    }

    #[test]
    fn test_max_utterance_timeout() {
        let mut config = SoundTriggerConfig::default();
        config.energy_threshold = 500.0;
        config.min_speech_frames = 1;
        config.max_utterance_frames = 3;
        config.adaptive_noise = false;

        let mut trigger = SoundTrigger::with_config(config);
        let loud_frame = vec![800i16; 256];

        // Frame 1: active (started)
        let r1 = trigger.process_frame_extended(&loud_frame);
        assert!(r1.started);

        // Frame 2: active
        let r2 = trigger.process_frame_extended(&loud_frame);
        assert_eq!(r2.state, TriggerState::Active);

        // Frame 3: reaches max_utterance_frames -> terminates even if still loud!
        let r3 = trigger.process_frame_extended(&loud_frame);
        assert_eq!(r3.state, TriggerState::Idle);
        assert!(r3.ended);
    }

    #[test]
    fn test_adaptive_noise_floor() {
        let mut config = SoundTriggerConfig::default();
        config.energy_threshold = 1000.0;
        config.adaptive_noise = true;
        config.noise_adapt_rate = 0.5;

        let mut trigger = SoundTrigger::with_config(config);
        let initial_noise = trigger.current_noise_floor();

        // Feed soft ambient noise frame (RMS = 200)
        let ambient_frame = vec![200i16; 256];
        trigger.process_frame_extended(&ambient_frame);

        // Noise floor should adapt upwards towards 200
        assert!(trigger.current_noise_floor() > initial_noise);
    }

    #[test]
    fn test_reset() {
        let mut trigger = SoundTrigger::new(500.0, 5);
        let loud_frame = vec![1000i16; 256];
        trigger.process_frame(&loud_frame);
        assert_eq!(trigger.current_state(), TriggerState::Active);

        trigger.reset();
        assert_eq!(trigger.current_state(), TriggerState::Idle);
    }
}
