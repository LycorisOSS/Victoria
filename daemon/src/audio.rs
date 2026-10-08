//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

pub trait AudioDriver: Send {
    fn next_frame(&mut self) -> Option<Vec<i16>>;
    #[allow(dead_code)]
    fn sample_rate(&self) -> u32;
    #[allow(dead_code)]
    fn channels(&self) -> u16;
}

pub struct VirtualAudioDriver {
    sample_rate: u32,
    #[allow(dead_code)]
    channels: u16,
    frame_size: usize,
    sample_index: usize,
    pulse_interval_frames: usize,
    current_frame: usize,
}

impl VirtualAudioDriver {
    pub fn new(sample_rate: u32, frame_size: usize, pulse_interval_frames: usize) -> Self {
        Self {
            sample_rate,
            channels: 1,
            frame_size,
            sample_index: 0,
            pulse_interval_frames,
            current_frame: 0,
        }
    }
}

impl Default for VirtualAudioDriver {
    fn default() -> Self {
        Self::new(16000, 512, 100)
    }
}

impl AudioDriver for VirtualAudioDriver {
    fn next_frame(&mut self) -> Option<Vec<i16>> {
        let mut buffer = Vec::with_capacity(self.frame_size);
        let inject_energy = self.pulse_interval_frames > 0
            && (self.current_frame % self.pulse_interval_frames == 0);

        for _ in 0..self.frame_size {
            let sample = if inject_energy {
                // High-amplitude tone burst to trigger energy detector
                let rad = (self.sample_index as f32 * 440.0 * 2.0 * std::f32::consts::PI)
                    / self.sample_rate as f32;
                (rad.sin() * 8000.0) as i16
            } else {
                // Background floor noise simulation
                ((self.sample_index % 31) as i16) - 15
            };
            buffer.push(sample);
            self.sample_index = self.sample_index.wrapping_add(1);
        }

        self.current_frame += 1;
        Some(buffer)
    }

    fn sample_rate(&self) -> u32 {
        self.sample_rate
    }

    fn channels(&self) -> u16 {
        self.channels
    }
}
