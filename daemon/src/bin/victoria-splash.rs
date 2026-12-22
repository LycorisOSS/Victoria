//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

use std::fs::{self, OpenOptions};
use std::io::{Seek, SeekFrom, Write};
use std::thread;
use std::time::{Duration, Instant};

const BOX_SIZE: usize = 128;
const MAX_SPLASH_DURATION: Duration = Duration::from_secs(60);

struct FbInfo {
    width: usize,
    height: usize,
    bpp: usize,
    stride: usize,
}

fn read_fb_info() -> Option<FbInfo> {
    let vsize = fs::read_to_string("/sys/class/graphics/fb0/virtual_size").ok()?;
    let mut parts = vsize.trim().split(',');
    let width: usize = parts.next()?.parse().ok()?;
    let height: usize = parts.next()?.parse().ok()?;
    let bpp: usize = fs::read_to_string("/sys/class/graphics/fb0/bits_per_pixel")
        .ok()?
        .trim()
        .parse()
        .ok()?;
    if width == 0 || height == 0 || (bpp != 16 && bpp != 32) {
        return None;
    }
    let stride = fs::read_to_string("/sys/class/graphics/fb0/stride")
        .ok()
        .and_then(|s| s.trim().parse::<usize>().ok())
        .filter(|&s| s >= width * (bpp / 8))
        .unwrap_or(width * (bpp / 8));
    Some(FbInfo {
        width,
        height,
        bpp,
        stride,
    })
}

struct RingPixel {
    x: usize,
    y: usize,
    edge: f32,
    base_theta: f32,
}

fn build_ring_lut() -> Vec<RingPixel> {
    let center = (BOX_SIZE as f32 - 1.0) * 0.5;
    let mut lut = Vec::with_capacity(4096);
    for y in 0..BOX_SIZE {
        let dy = y as f32 - center;
        for x in 0..BOX_SIZE {
            let dx = x as f32 - center;
            let r = dx.hypot(dy);
            if (42.0..=54.0).contains(&r) {
                let edge = ((r - 42.0).min(54.0 - r) * 0.6 + 0.4).min(1.0);
                let base_theta = dy.atan2(dx);
                lut.push(RingPixel {
                    x,
                    y,
                    edge,
                    base_theta,
                });
            }
        }
    }
    lut
}

#[cfg(test)]
fn render_ring_row(y: usize, angle: f32, bpp: usize, out: &mut [u8]) {
    let center = (BOX_SIZE as f32 - 1.0) * 0.5;
    let dy = y as f32 - center;
    let tau = std::f32::consts::TAU;
    for x in 0..BOX_SIZE {
        let dx = x as f32 - center;
        let r = dx.hypot(dy);
        let (r_col, g_col, b_col) = if (42.0..=54.0).contains(&r) {
            let edge = ((r - 42.0).min(54.0 - r) * 0.6 + 0.4).min(1.0);
            let mut theta = dy.atan2(dx) - angle;
            theta = theta.rem_euclid(tau);
            let fade = (theta / tau).max(0.08);
            let intensity = edge * fade;
            (
                (96.0 * intensity) as u8,
                (210.0 * intensity) as u8,
                (255.0 * intensity) as u8,
            )
        } else {
            (0, 0, 0)
        };

        if bpp == 32 {
            let i = x * 4;
            out[i] = b_col;
            out[i + 1] = g_col;
            out[i + 2] = r_col;
            out[i + 3] = 0xFF;
        } else {
            let rgb565 = (((r_col as u16) >> 3) << 11)
                | (((g_col as u16) >> 2) << 5)
                | ((b_col as u16) >> 3);
            let bytes = rgb565.to_le_bytes();
            let i = x * 2;
            out[i] = bytes[0];
            out[i + 1] = bytes[1];
        }
    }
}

fn main() {
    let info = match read_fb_info() {
        Some(info) => info,
        None => return,
    };
    let mut fb = match OpenOptions::new().write(true).open("/dev/fb0") {
        Ok(f) => f,
        Err(_) => return,
    };

    // Clear framebuffer to black once.
    let zero_row = vec![0u8; info.stride];
    for _ in 0..info.height {
        if fb.write_all(&zero_row).is_err() {
            return;
        }
    }

    if info.width < BOX_SIZE || info.height < BOX_SIZE {
        return;
    }

    let x0 = (info.width - BOX_SIZE) / 2;
    let y0 = (info.height - BOX_SIZE) / 2;
    let bytes_per_pixel = info.bpp / 8;
    let mut box_buf = vec![0u8; BOX_SIZE * BOX_SIZE * bytes_per_pixel];
    let lut = build_ring_lut();
    let tau = std::f32::consts::TAU;
    let mut angle = 0.0f32;
    let start = Instant::now();

    while start.elapsed() < MAX_SPLASH_DURATION {
        for px in &lut {
            let theta = (px.base_theta - angle).rem_euclid(tau);
            let fade = (theta / tau).max(0.08);
            let intensity = px.edge * fade;
            let r_col = (96.0 * intensity) as u8;
            let g_col = (210.0 * intensity) as u8;
            let b_col = (255.0 * intensity) as u8;
            let i = (px.y * BOX_SIZE + px.x) * bytes_per_pixel;
            if info.bpp == 32 {
                box_buf[i] = b_col;
                box_buf[i + 1] = g_col;
                box_buf[i + 2] = r_col;
                box_buf[i + 3] = 0xFF;
            } else {
                let rgb565 = (((r_col as u16) >> 3) << 11)
                    | (((g_col as u16) >> 2) << 5)
                    | ((b_col as u16) >> 3);
                let bytes = rgb565.to_le_bytes();
                box_buf[i] = bytes[0];
                box_buf[i + 1] = bytes[1];
            }
        }
        let row_bytes = BOX_SIZE * bytes_per_pixel;
        for y in 0..BOX_SIZE {
            let offset = ((y0 + y) * info.stride + x0 * bytes_per_pixel) as u64;
            let row_start = y * row_bytes;
            if fb.seek(SeekFrom::Start(offset)).is_err()
                || fb
                    .write_all(&box_buf[row_start..row_start + row_bytes])
                    .is_err()
            {
                return;
            }
        }
        angle = (angle + 0.14) % tau;
        thread::sleep(Duration::from_millis(33));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_render_ring_row_32bpp_has_cyan_ring_pixels() {
        let mut row = vec![0u8; BOX_SIZE * 4];
        render_ring_row(BOX_SIZE / 2, 0.0, 32, &mut row);
        let non_black = row
            .chunks_exact(4)
            .filter(|px| px[0] > 0 || px[1] > 0 || px[2] > 0)
            .count();
        assert!(non_black > 10);
    }

    #[test]
    fn test_render_ring_row_16bpp_runs_cleanly() {
        let mut row = vec![0u8; BOX_SIZE * 2];
        render_ring_row(BOX_SIZE / 2, 1.0, 16, &mut row);
        assert!(row.iter().any(|&b| b != 0));
    }
}
