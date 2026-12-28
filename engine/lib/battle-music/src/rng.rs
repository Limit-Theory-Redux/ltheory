//! Chance that comes out the same for the same seed.

#[derive(Clone)]
pub(crate) struct Rng(u64);

impl Rng {
    pub fn new(state: u64) -> Self {
        Self(state)
    }

    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    /// From 0 to 1.
    pub fn unit(&mut self) -> f64 {
        (self.next() >> 11) as f64 / (1u64 << 53) as f64
    }

    /// From 0 to 1, for sound.
    pub fn unit32(&mut self) -> f32 {
        self.unit() as f32
    }

    /// From -1 to 1, for sound.
    pub fn signed(&mut self) -> f32 {
        (self.unit() * 2.0 - 1.0) as f32
    }

    /// A state for a noise of its own, never 0.
    pub fn noise(&mut self) -> u32 {
        (self.next() >> 32) as u32 | 1
    }

    /// A whole number below `count`.
    pub fn below(&mut self, count: usize) -> usize {
        ((self.unit() * count as f64) as usize).min(count - 1)
    }

    pub fn chance(&mut self, share: f64) -> bool {
        self.unit() < share
    }

    pub fn of<T: Copy>(&mut self, list: &[T]) -> T {
        list[self.below(list.len())]
    }

    /// One of the list, each as likely as its weight.
    pub fn weighted<T: Copy>(&mut self, list: &[(T, f64)]) -> T {
        let sum: f64 = list.iter().map(|(_, weight)| weight).sum();
        let mut x = self.unit() * sum;
        for (item, weight) in list {
            if x < *weight {
                return *item;
            }
            x -= weight;
        }
        list[list.len() - 1].0
    }
}
