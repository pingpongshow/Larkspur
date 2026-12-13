//! Whether the computer runs on its battery, and how full that is.

use std::{fs, path::Path};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Power {
    Plugged,
    Battery(u32),
}

pub fn now() -> Power {
    // For tests, which cannot pull a plug.
    if let Ok(folder) = std::env::var("LARKSPUR_POWER") {
        return read(Path::new(&folder));
    }
    read(Path::new("/sys/class/power_supply"))
}

fn read(folder: &Path) -> Power {
    let text = |path: &Path, name: &str| fs::read_to_string(path.join(name)).unwrap_or_default().trim().to_string();
    let mut charge = None;
    for supply in fs::read_dir(folder).into_iter().flatten().flatten().map(|entry| entry.path()) {
        // The battery of a mouse is no matter here.
        if text(&supply, "type") == "Battery" && text(&supply, "scope") != "Device" && text(&supply, "status") == "Discharging" {
            let full: u32 = text(&supply, "capacity").parse().unwrap_or(100);
            charge = Some(charge.map_or(full, |known: u32| known.max(full)));
        }
    }
    charge.map_or(Power::Plugged, Power::Battery)
}

/// Only does what nobody else wants the processor and the disk for.
pub fn stay_in_the_background() {
    unsafe {
        let nothing: libc::sched_param = std::mem::zeroed();
        libc::sched_setscheduler(0, libc::SCHED_IDLE, &nothing);
        const IDLE: libc::c_int = 3 << 13;
        libc::syscall(libc::SYS_ioprio_set, 1, 0, IDLE);
    }
}
