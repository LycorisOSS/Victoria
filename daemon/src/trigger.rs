//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum TriggerState {
    Idle,
    Active,
}

pub struct SoundTrigger {
    pub energy_threshold: f32,
    pub silence_timeout_frames: usize,
    state: TriggerState,
    silent_frames_count: usize,
}

impl SoundTrigger {
    pub fn new(energy_threshold: f32, silence_timeout_frames: usize) -> Self {
        Self {
            energy_threshold,
            silence_timeout_frames,
            state: TriggerState::Idle,
            silent_frames_count: 0,
        }
    }

    pub fn compute_rms(samples: &[i16]) -> f32 {
        if samples.is_empty() {
            return 0.0;
        }
        let sum_sq: f64 = samples.iter().map(|&s| (s as f64) * (s as f64)).sum();
        (sum_sq / samples.len() as f64).sqrt() as f32
    }

    pub fn process_frame(&mut self, samples: &[i16]) -> (TriggerState, bool, bool) {
        let rms = Self::compute_rms(samples);
        let mut trigger_started = false;
        let mut trigger_ended = false;

        if rms >= self.energy_threshold {
            self.silent_frames_count = 0;
            if self.state == TriggerState::Idle {
                self.state = TriggerState::Active;
                trigger_started = true;
            }
        } else if self.state == TriggerState::Active {
            self.silent_frames_count += 1;
            if self.silent_frames_count >= self.silence_timeout_frames {
                self.state = TriggerState::Idle;
                self.silent_frames_count = 0;
                trigger_ended = true;
            }
        }

        (self.state, trigger_started, trigger_ended)
    }

    pub fn current_state(&self) -> TriggerState {
        self.state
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
}
