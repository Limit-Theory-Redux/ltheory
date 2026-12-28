//! Things that ring: banks of resonances with the modes of plates, beams, hulls and vessels.
//!
//! Materials are told apart by how fast a struck body dies away, and how much sooner its high modes do than
//! its low ones; size by where the modes begin and how dense they are.

use std::f64::consts::PI;

use super::dsp::{RATE, Rng};
use super::recipe::{Body, BodyKind};
use super::source::Channels;

/// The highest mode a body gets; above it there is only noise to the ear.
const TOP: f64 = 14_000.0;

struct Mode {
    hz: f64,
    gain: f64,
}

/// The modes of a body from the lowest up, in its lowest one's frequency.
fn modes(body: &Body, rng: &Rng) -> Vec<Mode> {
    let count = body.modes as usize;
    let mut dice = rng.part(20);
    let mut ratios: Vec<(f64, f64)> = match body.kind {
        BodyKind::Plate => {
            // A rectangle held at its edges, struck off its middle.
            let aspect = 0.62 + dice.unit() * 0.12;
            let (x, y) = (0.23 + dice.unit() * 0.2, 0.21 + dice.unit() * 0.2);
            let lowest = 1.0 + aspect * aspect;
            let around = (count as f64).sqrt() as usize * 3 + 2;
            (1..=around)
                .flat_map(|m| (1..=around).map(move |n| (m as f64, n as f64)))
                .map(|(m, n)| {
                    let ratio = (m * m + (n * aspect) * (n * aspect)) / lowest;
                    (ratio, (m * PI * x).sin() * (n * PI * y).sin())
                })
                .collect()
        }
        BodyKind::Beam => (1..=count)
            .map(|k| {
                let bend = (2 * k + 1) as f64 / 3.0112;
                (bend * bend, 0.5 + dice.unit() * 0.5)
            })
            .collect(),
        BodyKind::Hull => (0..count)
            .map(|k| {
                let ratio = 1.0 + 0.47 * (k as f64).powf(1.25) + dice.signed() * 0.16;
                (ratio.max(1.0), 0.35 + dice.unit() * 0.65)
            })
            .collect(),
        BodyKind::Tank => (1..=count)
            .map(|k| {
                let ratio = k as f64 * (1.0 + 0.012 * k as f64) + dice.signed() * 0.05;
                (ratio.max(1.0), 0.5 + dice.unit() * 0.5)
            })
            .collect(),
    };
    ratios.sort_by(|a, b| a.0.total_cmp(&b.0));
    ratios.truncate(count);
    ratios
        .into_iter()
        .map(|(ratio, strength)| Mode {
            hz: body.hz as f64 * ratio,
            gain: strength * 10f64.powf(-body.tilt as f64 * ratio.log2() / 20.0),
        })
        .filter(|mode| mode.hz < TOP)
        .collect()
}

/// Lets `channels` strike the body. Left and right hear it from other spots when `width` is above 0.
pub(crate) fn ring(channels: &mut Channels, body: &Body, width: f32, rng: &Rng) {
    if width > 0.0 && channels.len() == 1 {
        channels.push(channels[0].clone());
    }
    let modes = modes(body, rng);
    let count = channels.len();
    for (side, channel) in channels.iter_mut().enumerate() {
        let mut dice = rng.part(30 + side as u64);
        let mut feed = Vec::new();
        let mut back1 = Vec::new();
        let mut back2 = Vec::new();
        for mode in &modes {
            // Seconds to 60 dB down.
            let ring = body.ring as f64 * (body.hz as f64 / mode.hz).powf(body.damp as f64);
            let radius = 10f64.powf(-3.0 / (ring.max(0.004) * RATE));
            let place = if count > 1 {
                1.0 + dice.signed() * 0.7 * width as f64
            } else {
                1.0
            };
            let pair: &[f64] = if body.split > 0.0 {
                &[-0.5, 0.5]
            } else {
                &[0.0]
            };
            for off in pair {
                let hz = mode.hz * 2f64.powf(off * body.split as f64 / 1200.0);
                let turn = 2.0 * PI * hz / RATE;
                feed.push(turn.sin() * mode.gain * place / pair.len() as f64);
                back1.push(2.0 * radius * turn.cos());
                back2.push(-radius * radius);
            }
        }
        let mut y1 = vec![0.0f64; feed.len()];
        let mut y2 = vec![0.0f64; feed.len()];
        let mix = body.mix.clamp(0.0, 1.0);
        let mut loudest = 0.0f32;
        let mut wet = Vec::with_capacity(channel.len());
        for s in channel.iter() {
            let x = *s as f64;
            let mut sum = 0.0;
            for i in 0..feed.len() {
                let y = feed[i] * x + back1[i] * y1[i] + back2[i] * y2[i];
                y2[i] = y1[i];
                y1[i] = y;
                sum += y;
            }
            loudest = loudest.max((sum as f32).abs());
            wet.push(sum as f32);
        }
        // Body and layer mix at equal peaks.
        let dry = super::dsp::peak(channel);
        let level = if loudest > 0.0 {
            dry.max(1e-6) / loudest
        } else {
            0.0
        };
        for (s, wet) in channel.iter_mut().zip(wet) {
            *s = *s * (1.0 - mix) + wet * level * mix;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plate(ring: f32, damp: f32) -> Body {
        Body {
            kind: BodyKind::Plate,
            hz: 90.0,
            modes: 24,
            ring,
            damp,
            tilt: 0.0,
            split: 0.0,
            mix: 1.0,
        }
    }

    #[test]
    fn a_struck_body_is_60_db_down_after_its_ring() {
        let mut struck = vec![0.0f32; 96_000];
        struck[0] = 1.0;
        let mut channels = vec![struck];
        ring(&mut channels, &plate(1.0, 0.0), 0.0, &Rng::new(1));
        let level = |from: usize| super::super::dsp::peak(&channels[0][from..from + 4800]);
        let fall = 20.0 * (level(48_000) / level(0)).log10();
        assert!((-66.0..-52.0).contains(&fall), "{fall}");
    }

    #[test]
    fn every_kind_has_modes_from_its_lowest_up() {
        for kind in [
            BodyKind::Plate,
            BodyKind::Beam,
            BodyKind::Hull,
            BodyKind::Tank,
        ] {
            let body = Body {
                kind,
                ..plate(1.0, 0.5)
            };
            let modes = modes(&body, &Rng::new(3));
            assert!(modes.len() >= 8, "{kind:?}: {}", modes.len());
            assert!(modes.iter().all(|m| m.hz >= 85.0 && m.hz < TOP), "{kind:?}");
            assert!(modes.windows(2).all(|m| m[0].hz <= m[1].hz), "{kind:?}");
        }
    }
}
