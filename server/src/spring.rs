//! Damped springs, solved exactly so that the frame rate never changes the motion.

use smithay::utils::{Logical, Point, Rectangle};

#[derive(Clone, Copy, Debug)]
pub struct Spring {
    pub value: f64,
    pub target: f64,
    velocity: f64,
}

impl Spring {
    pub fn at(value: f64) -> Self {
        Self { value, target: value, velocity: 0.0 }
    }

    /// Critically damped: as fast as possible without overshoot.
    /// `response` is roughly the duration in seconds.
    pub fn step(&mut self, dt: f64, response: f64) {
        let omega = std::f64::consts::TAU / response;
        let offset = self.value - self.target;
        let c = self.velocity + omega * offset;
        let decay = (-omega * dt).exp();
        self.value = self.target + (offset + c * dt) * decay;
        self.velocity = (self.velocity - omega * c * dt) * decay;
    }

    /// Goes on at a speed, such as that of the fingers that let go of it.
    pub fn push(&mut self, speed: f64) {
        self.velocity = speed;
    }

    pub fn settled(&self, tolerance: f64) -> bool {
        (self.value - self.target).abs() < tolerance && self.velocity.abs() < tolerance * 20.0
    }
}

pub type Frame = Rectangle<f64, Logical>;

/// A rectangle that moves and resizes towards a target. Changing the target
/// half way keeps the current speed, so interruptions stay smooth.
#[derive(Clone, Copy, Debug)]
pub struct SpringRect([Spring; 4]);

impl SpringRect {
    pub fn at(r: Frame) -> Self {
        Self([r.loc.x, r.loc.y, r.size.w, r.size.h].map(Spring::at))
    }

    pub fn aim(&mut self, r: Frame) {
        for (spring, target) in self.0.iter_mut().zip([r.loc.x, r.loc.y, r.size.w, r.size.h]) {
            spring.target = target;
        }
    }

    pub fn step(&mut self, dt: f64, response: f64) {
        self.0.iter_mut().for_each(|s| s.step(dt, response));
        if self.settled() {
            self.0.iter_mut().for_each(|s| *s = Spring::at(s.target));
        }
    }

    pub fn settled(&self) -> bool {
        self.0.iter().all(|s| s.settled(0.25))
    }

    /// Where it is going.
    pub fn goal(&self) -> Frame {
        let [x, y, w, h] = self.0.map(|s| s.target);
        Rectangle::new(Point::from((x, y)), (w, h).into())
    }

    /// Nearly there, whatever its speed.
    pub fn is_near(&self, distance: f64) -> bool {
        self.0.iter().all(|s| (s.value - s.target).abs() < distance)
    }

    pub fn rect(&self) -> Frame {
        let [x, y, w, h] = self.0.map(|s| s.value);
        Rectangle::new(Point::from((x, y)), (w.max(1.0), h.max(1.0)).into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_rate_does_not_change_the_motion() {
        let run = |steps: usize| {
            let mut s = Spring { value: 0.0, target: 100.0, velocity: 0.0 };
            (0..steps).for_each(|_| s.step(0.2 / steps as f64, 0.4));
            s.value
        };
        assert!((run(1) - run(240)).abs() < 1e-9);
    }

    #[test]
    fn arrives_without_overshoot() {
        let mut s = Spring { value: 0.0, target: 100.0, velocity: 0.0 };
        for _ in 0..240 {
            s.step(1.0 / 120.0, 0.4);
            assert!(s.value <= 100.0);
        }
        assert!(s.settled(0.25));
    }
}
