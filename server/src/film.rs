//! Wallpapers that move. A process of its own, which can do nothing but read,
//! decodes the film and sends one picture after the other through a pipe. It
//! waits while nobody could see them, or while power is short.

use std::{
    collections::VecDeque,
    fs::File,
    io::{Read, Write},
    os::unix::process::CommandExt,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::{Arc, Condvar, Mutex},
    time::{Duration, Instant},
};

use smithay::{
    reexports::calloop::channel::Sender,
    utils::{Buffer, Size},
};

use crate::{graphics::Color, wallpaper::Placement};

const FLAG: &str = "--film";
/// Larger ones are made smaller: more than this is hardly seen on what moves,
/// and takes much power.
const MOST_PIXELS: f64 = 2560.0 * 1600.0;
const ENDINGS: [&str; 8] = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "ogv", "gif"];

pub fn is_film(file: &Path) -> bool {
    let ending = file.extension().and_then(|e| e.to_str()).map(str::to_lowercase);
    ending.is_some_and(|e| ENDINGS.contains(&e.as_str()))
}

/// How large the pictures of a film are for a screen.
pub fn size_for(screen: Size<i32, Buffer>) -> Size<i32, Buffer> {
    let factor = (MOST_PIXELS / (screen.w as f64 * screen.h as f64)).sqrt().min(1.0);
    let part = |v: i32| ((v as f64 * factor / 2.0).round() as i32 * 2).max(2);
    (part(screen.w), part(screen.h)).into()
}

/// Every how many pictures one is shown, so that no more than about thirty come
/// each second, evenly.
fn pace(numerator: u32, denominator: u32) -> Option<f64> {
    let rate = numerator as f64 / denominator as f64;
    (rate.is_finite() && rate > 0.0).then(|| (rate / (rate / 30.5).ceil()).clamp(1.0, 30.5))
}

#[derive(Default)]
struct State {
    is_playing: bool,
    is_over: bool,
    /// Memory for the next pictures.
    spare: VecDeque<Vec<u8>>,
}

/// One that plays. It ends when this is dropped.
pub struct Film {
    shared: Arc<(Mutex<State>, Condvar)>,
    is_playing: bool,
}

impl Film {
    /// `None` is sent if there was not a single picture.
    pub fn play(file: PathBuf, size: Size<i32, Buffer>, placement: Placement, color: Color, sender: Sender<Option<Vec<u8>>>) -> Self {
        let shared = Arc::new((Mutex::new(State { is_playing: true, ..Default::default() }), Condvar::new()));
        let bytes = size.w as usize * size.h as usize * 4;
        shared.0.lock().unwrap().spare.extend([vec![0; bytes], vec![0; bytes]]);
        let theirs = shared.clone();
        std::thread::spawn(move || {
            let Ok(mut child) = start(&file, size, placement, color) else { return drop(sender.send(None)) };
            if !pass_on(&mut child, &theirs, &sender) {
                tracing::warn!("{} cannot be played", file.display());
                let _ = sender.send(None);
            }
            let _ = child.kill();
            let _ = child.wait();
        });
        Self { shared, is_playing: true }
    }

    /// Gives the memory of a picture back. Without that no further ones come.
    pub fn recycle(&self, pixels: Vec<u8>) {
        self.shared.0.lock().unwrap().spare.push_back(pixels);
        self.shared.1.notify_one();
    }

    pub fn set_playing(&mut self, is_playing: bool) {
        if self.is_playing != is_playing {
            self.is_playing = is_playing;
            self.shared.0.lock().unwrap().is_playing = is_playing;
            self.shared.1.notify_one();
        }
    }

    pub fn is_playing(&self) -> bool {
        self.is_playing
    }
}

impl Drop for Film {
    fn drop(&mut self) {
        self.shared.0.lock().unwrap().is_over = true;
        self.shared.1.notify_one();
    }
}

fn start(file: &Path, size: Size<i32, Buffer>, placement: Placement, color: Color) -> std::io::Result<Child> {
    let part = |v: f32| (v * 255.0).round() as u32;
    let color = part(color.r) << 16 | part(color.g) << 8 | part(color.b);
    Command::new("/proc/self/exe")
        .arg(FLAG)
        .arg(file)
        .args([size.w.to_string(), size.h.to_string(), placement.name().into(), format!("{color:06x}")])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
}

/// Returns whether there was a picture.
fn pass_on(child: &mut Child, shared: &(Mutex<State>, Condvar), sender: &Sender<Option<Vec<u8>>>) -> bool {
    let Some(mut pipe) = child.stdout.take() else { return false };
    let mut rate = [0; 8];
    if pipe.read_exact(&mut rate).is_err() {
        return false;
    }
    let [numerator, denominator] = [0, 4].map(|i| u32::from_le_bytes(rate[i..i + 4].try_into().unwrap()));
    let step = Duration::from_secs_f64(1.0 / pace(numerator, denominator).unwrap_or(25.0));
    let mut due = Instant::now();
    let mut count = 0;
    loop {
        let mut pixels = {
            let mut state = shared.0.lock().unwrap();
            loop {
                if state.is_over {
                    return true;
                }
                // The first one shows in any case.
                if state.is_playing || count == 0 {
                    if let Some(spare) = state.spare.pop_front() {
                        break spare;
                    }
                }
                state = shared.1.wait(state).unwrap();
            }
        };
        if pipe.read_exact(&mut pixels).is_err() {
            return count > 0;
        }
        let now = Instant::now();
        // It went on after a rest, or cannot keep up.
        if now > due + Duration::from_millis(250) {
            due = now;
        }
        std::thread::sleep(due.saturating_duration_since(now));
        due += step;
        if sender.send(Some(pixels)).is_err() {
            return true;
        }
        count += 1;
    }
}

/// The other side. Becomes the decoder if this process was started for it.
pub fn decode_if_asked() {
    let words: Vec<_> = std::env::args_os().skip(1).collect();
    let [flag, file, w, h, placement, color] = &words[..] else { return };
    if flag != FLAG {
        return;
    }
    if let Err(err) = only_read() {
        eprintln!("cannot be kept apart: {err}");
        std::process::exit(1);
    }
    let file = std::env::current_dir().unwrap_or_default().join(file);
    let text = |word: &std::ffi::OsString| word.to_string_lossy().into_owned();
    let (w, h, color) = (text(w), text(h), text(color));
    let about = Command::new("ffprobe")
        .args(["-v", "error", "-protocol_whitelist", "file", "-select_streams", "v:0", "-show_entries", "stream=avg_frame_rate", "-of", "csv=p=0"])
        .arg(&file)
        .output();
    let rate = about.ok().and_then(|out| {
        let text = String::from_utf8_lossy(&out.stdout).trim().to_owned();
        let (numerator, denominator) = text.split_once('/')?;
        Some((numerator.parse::<u32>().ok()?, denominator.trim_end_matches(',').parse::<u32>().ok()?))
    });
    let rate = rate.filter(|(a, b)| *a > 0 && *b > 0).unwrap_or((25, 1));
    let mut out = std::io::stdout();
    if out.write_all(&[rate.0.to_le_bytes(), rate.1.to_le_bytes()].concat()).and_then(|_| out.flush()).is_err() {
        std::process::exit(1);
    }
    let shown = pace(rate.0, rate.1).unwrap_or(25.0);
    let fit = match text(placement).as_str() {
        "fit" => format!("scale={w}:{h}:force_original_aspect_ratio=decrease:flags=bicubic,pad={w}:{h}:(ow-iw)/2:(oh-ih)/2:0x{color}"),
        // In its own size if there is room for it.
        "center" => format!(
            "scale='min(iw,{w})':'min(ih,{h})':force_original_aspect_ratio=decrease:flags=bicubic,pad={w}:{h}:(ow-iw)/2:(oh-ih)/2:0x{color}"
        ),
        _ => format!("scale={w}:{h}:force_original_aspect_ratio=increase:flags=bicubic,crop={w}:{h}"),
    };
    let error = Command::new("ffmpeg")
        .args(["-nostdin", "-v", "error", "-hwaccel", "auto", "-protocol_whitelist", "file", "-stream_loop", "-1", "-i"])
        .arg(&file)
        .args(["-map", "0:v:0", "-an", "-sn", "-dn", "-vf", &format!("fps={shown:.5},{fit}"), "-pix_fmt", "bgr0", "-f", "rawvideo", "pipe:1"])
        .exec();
    eprintln!("ffmpeg: {error}");
    std::process::exit(1);
}

/// From here on this process can write no file and open no connection. The
/// graphics card may help with decoding.
fn only_read() -> Result<(), landlock::RulesetError> {
    use landlock::*;
    let abi = ABI::V5;
    Ruleset::default()
        .set_compatibility(CompatLevel::BestEffort)
        .handle_access(AccessFs::from_all(abi))?
        .handle_access(AccessNet::from_all(abi))?
        .create()?
        .add_rules(path_beneath_rules(["/"], AccessFs::from_read(abi)))?
        .add_rules(path_beneath_rules(["/dev/dri", "/dev/null"], AccessFs::from_all(abi)))?
        .restrict_self()?;
    Ok(())
}

/// Whether the computer runs on its battery.
pub fn is_on_battery() -> bool {
    let folder = std::env::var("LARKSPUR_POWER").unwrap_or("/sys/class/power_supply".into());
    let word = |path: PathBuf| {
        let mut text = String::new();
        File::open(path).and_then(|file| file.take(64).read_to_string(&mut text)).ok()?;
        Some(text.trim().to_owned())
    };
    std::fs::read_dir(folder).into_iter().flatten().flatten().any(|entry| {
        let path = entry.path();
        // Not that of a mouse.
        word(path.join("type")).as_deref() == Some("Battery")
            && word(path.join("scope")).as_deref() != Some("Device")
            && word(path.join("status")).as_deref() == Some("Discharging")
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn films_by_their_ending() {
        assert!(is_film(Path::new("/a/Sea.MP4")) && is_film(Path::new("b.webm")));
        assert!(!is_film(Path::new("/a/Sea.jpg")) && !is_film(Path::new("/a/mp4")));
    }

    #[test]
    fn no_more_than_needed() {
        assert_eq!(size_for((1920, 1200).into()), (1920, 1200).into());
        let large = size_for((3840, 2160).into());
        assert!(large.w * large.h <= 4_100_000 && (large.w as f64 / large.h as f64 - 16.0 / 9.0).abs() < 0.01);
    }

    #[test]
    fn an_even_pace() {
        assert_eq!(pace(24, 1), Some(24.0));
        assert_eq!(pace(60, 1), Some(30.0));
        assert_eq!(pace(50, 1), Some(25.0));
        assert!((pace(60000, 1001).unwrap() - 29.97).abs() < 0.01);
        assert_eq!(pace(0, 0), None);
        assert_eq!(pace(1, 5), Some(1.0));
    }
}
