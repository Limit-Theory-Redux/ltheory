use std::hint::black_box;
use std::time::{Duration, Instant};

use criterion::{Criterion, criterion_group, criterion_main};
use phx::physics::ShotField;

struct Lcg(u64);

impl Lcg {
    fn next_u64(&mut self) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        self.0
    }

    fn next_f64(&mut self) -> f64 {
        ((self.next_u64() >> 11) as f64) * (1.0 / ((1u64 << 53) as f64))
    }

    fn range(&mut self, lo: f64, hi: f64) -> f64 {
        lo + (hi - lo) * self.next_f64()
    }
}

struct BenchScene {
    field: ShotField,
    initial_positions: Vec<(u32, f64, f64, f64)>,
}

fn build_scene(num_shots: usize, num_contacts: usize) -> BenchScene {
    let mut rng = Lcg(0x5EED_CAFE_1234_5678 ^ ((num_shots as u64) << 32) ^ (num_contacts as u64));
    let mut field = ShotField::new();
    let arena = 2000.0;

    for i in 0..num_contacts {
        let id = (i as u64) + 1;
        let x = rng.range(-arena, arena);
        let y = rng.range(-arena, arena);
        let z = rng.range(-arena, arena);
        let vx = rng.range(-40.0, 40.0);
        let vy = rng.range(-40.0, 40.0);
        let vz = rng.range(-40.0, 40.0);
        // Include a couple of large contacts (e.g. capital ships / stations)
        let radius = if i % 100 == 0 {
            150.0
        } else {
            rng.range(4.0, 20.0)
        };
        field.add_contact(id, x, y, z, vx, vy, vz, radius, true);
    }

    let mut initial_positions = Vec::with_capacity(num_shots);
    for i in 0..num_shots {
        let x = rng.range(-arena, arena);
        let y = rng.range(-arena, arena);
        let z = rng.range(-arena, arena);
        let vx = rng.range(-600.0, 600.0);
        let vy = rng.range(-600.0, 600.0);
        let vz = rng.range(-600.0, 600.0);
        let guided = i % 2 == 0;
        let target = if guided && num_contacts > 0 {
            ((i % num_contacts) as u64) + 1
        } else {
            0
        };
        let proximity = if guided { 12.0 } else { 0.0 };
        let source = 1_000_000 + (i as u64);
        let slot = field.add(
            x, y, z, vx, vy, vz, 1.0e9, source, source, target, proximity,
        );
        if guided {
            field.set_guidance(slot, 1.5, 50.0, 900.0, 0.25, -1.0);
        }
        initial_positions.push((slot, x, y, z));
    }

    BenchScene {
        field,
        initial_positions,
    }
}

fn bench_case(c: &mut Criterion, name: &str, num_shots: usize, num_contacts: usize) {
    let dt = 1.0 / 60.0;
    c.bench_function(name, |b| {
        let mut scene = build_scene(num_shots, num_contacts);
        // Warm up internal buffers before measuring.
        black_box(scene.field.step(dt));
        b.iter_custom(|iters| {
            let mut total = Duration::ZERO;
            for iter in 0..iters {
                if iter % 32 == 0 {
                    for &(slot, x, y, z) in &scene.initial_positions {
                        scene.field.set_pos(slot, x, y, z);
                    }
                }
                let start = Instant::now();
                black_box(scene.field.step(black_box(dt)));
                total += start.elapsed();
            }
            total
        });
    });
}

pub fn shot_field_benchmark(c: &mut Criterion) {
    bench_case(c, "shot_field_step_300_shots_200_contacts", 300, 200);
    bench_case(c, "shot_field_step_1000_shots_500_contacts", 1000, 500);
}

criterion_group!(benches, shot_field_benchmark);
criterion_main!(benches);
