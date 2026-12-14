//! The picture behind all windows. It is read and cut to the size of each screen
//! in the background, and a new one fades in over the old one.

use std::{
    io::Write,
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

use smithay::{
    backend::{
        allocator::Fourcc,
        renderer::{element::Id, gles::GlesTexture, utils::CommitCounter, ImportMem},
    },
    reexports::{
        calloop::channel::{self, Event},
        rustix::process::{setrlimit, Resource, Rlimit},
    },
    utils::{Buffer, Physical, Rectangle, Size},
};

use crate::{
    elements::Clip,
    film::{self, is_film, Film},
    frame::Picture,
    graphics::{self, Color},
    settings::{calm, dark},
    shortcuts::read_settings,
    state::Larkspur,
};

/// How long it takes to fade in, in seconds.
const FADE: f64 = 0.7;
const USUAL: &str = "Larkspur";

/// How a picture of another shape is put on the screen.
#[derive(Clone, Copy, Default, PartialEq, Debug, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Placement {
    /// It covers all of the screen, and what is too much is cut off.
    #[default]
    Fill,
    /// All of it shows, with the colour beside it.
    Fit,
    /// In its own size.
    Center,
}

impl Placement {
    const ALL: [(Self, &'static str); 3] = [(Self::Fill, "fill"), (Self::Fit, "fit"), (Self::Center, "center")];

    pub fn name(self) -> &'static str {
        Self::ALL.iter().find(|(p, _)| *p == self).map_or("fill", |(_, name)| name)
    }
}

/// A picture that is damaged on purpose must not take the window server down, so
/// a process of its own reads it. None if it is not a picture. Waits for it.
fn read_apart(file: &Path, size: Size<i32, Buffer>, placement: Placement, color: Color) -> Option<Vec<u8>> {
    let part = |v: f32| (v * 255.0).round() as u32;
    let color = part(color.r) << 16 | part(color.g) << 8 | part(color.b);
    let result = Command::new("/proc/self/exe")
        .arg(FLAG)
        .arg(file)
        .args([size.w.to_string(), size.h.to_string(), placement.name().into(), color.to_string()])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .inspect_err(|err| tracing::error!("cannot read wallpapers: {err}"))
        .ok()?;
    let expected = size.w as usize * size.h as usize * 4;
    (result.status.success() && result.stdout.len() == expected).then_some(result.stdout)
}

const FLAG: &str = "--picture";

/// The other side. Returns whether this process was started for it.
pub fn read_if_asked() -> bool {
    let words: Vec<_> = std::env::args_os().skip(1).collect();
    let [flag, file, rest @ ..] = &words[..] else { return false };
    if flag != FLAG {
        return false;
    }
    // No picture needs more than this.
    for (resource, most) in [(Resource::As, 2 << 30), (Resource::Cpu, 20)] {
        let _ = setrlimit(resource, Rlimit { current: Some(most), maximum: Some(most) });
    }
    let word = |i: usize| rest.get(i).and_then(|word| word.to_str());
    let number = |i| word(i).and_then(|word| word.parse::<i32>().ok()).filter(|n| (1..=16384).contains(n));
    let placement = Placement::ALL.iter().find(|(_, name)| word(2) == Some(*name));
    let color = word(3).and_then(|word| word.parse().ok());
    let pixels = number(0).zip(number(1)).zip(placement.zip(color)).and_then(|(size, (placement, color))| {
        graphics::picture(Path::new(file), size.into(), placement.0, Color::new(color, 1.0))
    });
    let written = pixels.is_some_and(|pixels| std::io::stdout().write_all(&pixels).is_ok());
    std::process::exit(if written { 0 } else { 1 });
}

/// The settings file that the shell writes.
#[derive(Clone, PartialEq, Debug, serde::Deserialize)]
#[serde(default)]
struct Choice {
    /// The name of one of ours, the path of another, or nothing for a plain colour.
    picture: String,
    placement: Placement,
    /// Such as `#1d2b5c`.
    color: String,
    /// A film rests while the computer runs on its battery.
    #[serde(rename = "pausesOnBattery")]
    pauses_on_battery: bool,
}

impl Default for Choice {
    fn default() -> Self {
        Self { picture: USUAL.into(), placement: Placement::Fill, color: "#2b3a67".into(), pauses_on_battery: true }
    }
}

impl Choice {
    fn color(&self) -> Color {
        let hex = self.color.strip_prefix('#').filter(|hex| hex.len() == 6);
        Color::new(hex.and_then(|hex| u32::from_str_radix(hex, 16).ok()).unwrap_or(0x2b3a67), 1.0)
    }

    /// The files to try, the best first.
    fn files(&self, dark: bool) -> Vec<PathBuf> {
        if self.picture.is_empty() {
            return vec![];
        }
        if self.picture.starts_with('/') {
            return std::iter::once(self.picture.clone().into()).chain(ours(USUAL, dark)).collect();
        }
        // A name leads nowhere else.
        let name = if self.picture.contains(['/', '\0']) { USUAL } else { &self.picture };
        ours(name, dark).into_iter().chain(ours(USUAL, dark)).collect()
    }
}

fn ours(name: &str, dark: bool) -> Vec<PathBuf> {
    let shared = std::env::var("XDG_DATA_DIRS").ok().filter(|v| !v.is_empty()).unwrap_or("/usr/local/share:/usr/share".into());
    // One that moves has a still picture besides.
    let names = ["-dark.mp4", "-dark.jpg", ".mp4", ".jpg"].map(|end| (dark || !end.starts_with('-')).then(|| format!("{name}{end}")));
    let folders: Vec<_> = shared.split(':').map(|folder| Path::new(folder).join("backgrounds/larkspur")).collect();
    names.into_iter().flatten().flat_map(|name| folders.iter().map(move |folder| folder.join(&name))).collect()
}

/// What a screen should show: which choice, and how large.
type Wish = (u32, Size<i32, Physical>);

#[derive(Default)]
pub struct Wallpapers {
    choice: Choice,
    /// Counts the choices.
    version: u32,
    /// Those that play, one for each size of screen.
    films: Vec<Playing>,
    is_on_battery: bool,
}

struct Playing {
    wish: Wish,
    film: Film,
    size: Size<i32, Buffer>,
    /// Two take turns, as the graphics card may still be drawing the last one.
    textures: [Option<GlesTexture>; 2],
    count: usize,
}

impl Wallpapers {
    pub fn reload(&mut self) {
        let choice = read_settings("wallpaper").unwrap_or_default();
        if choice != self.choice {
            self.choice = choice;
            self.version += 1;
        }
    }

    pub fn check_power(&mut self) {
        self.is_on_battery = film::is_on_battery();
    }

    /// What plays, for tests: the pictures so far, and whether it goes on.
    pub fn describe_films(&self) -> String {
        self.films.iter().map(|p| format!("{}x{} {} {}\n", p.size.w, p.size.h, p.count, p.film.is_playing())).collect()
    }

    /// Some pictures have a version for the dark.
    pub fn appearance_changed(&mut self) {
        self.version += 1;
    }
}

/// On one screen.
#[derive(Default)]
pub struct Wallpaper {
    wish: Option<Wish>,
    shown: Option<Layer>,
    /// Still seen through the new one.
    old: Option<Layer>,
    fade: f64,
    /// Counts every picture and every step from one to the next.
    changes: usize,
    /// Whether white text can be read at its top.
    pub is_dark: bool,
}

/// How bright the first rows of a picture are, as the eye sees it: 0 to 1.
fn brightness(pixels: &[u8], size: Size<i32, Buffer>, rows: usize) -> f64 {
    let linear = |v: u8| (v as f64 / 255.0).powf(2.2);
    let row = size.w as usize * 4;
    // One in a few tells enough.
    let some = pixels[..(row * rows.clamp(1, size.h as usize)).min(pixels.len())].chunks_exact(4).step_by(7);
    let (sum, count) = some.fold((0.0, 0.0), |(sum, count), p| {
        (sum + 0.0722 * linear(p[0]) + 0.7152 * linear(p[1]) + 0.2126 * linear(p[2]), count + 1.0)
    });
    sum / f64::max(count, 1.0)
}
/// White text is preferred up to here, as on a sky.
const BRIGHT: f64 = 0.40;

fn is_dark(pixels: &[u8], size: Size<i32, Buffer>) -> bool {
    brightness(pixels, size, size.h as usize / 36) < BRIGHT
}

#[derive(Clone)]
struct Layer {
    /// Which of two names it goes by, so that the old one and the new differ.
    side: usize,
    commit: CommitCounter,
    texture: GlesTexture,
    size: Size<i32, Buffer>,
}

impl Wallpaper {
    fn change(&mut self, texture: GlesTexture, size: Size<i32, Buffer>) {
        // Keeps what is seen most if one was still fading in.
        if self.old.is_none() || self.fade > 0.5 {
            self.old = self.shown.take();
        }
        let side = self.old.as_ref().map_or(0, |old| 1 - old.side);
        self.changes += 1;
        self.shown = Some(Layer { side, commit: CommitCounter::from(self.changes), texture, size });
        // The first one is there at once.
        self.fade = if self.old.is_some() { 0.0 } else { 1.0 };
    }

    pub fn is_empty(&self) -> bool {
        self.shown.is_none()
    }

    /// The next picture of a film. Returns false if nothing shows yet.
    fn go_on(&mut self, texture: &GlesTexture, size: Size<i32, Buffer>) -> bool {
        let Some(shown) = &mut self.shown else { return false };
        self.changes += 1;
        (shown.texture, shown.size, shown.commit) = (texture.clone(), size, CommitCounter::from(self.changes));
        true
    }

    /// Returns whether it still changes.
    pub fn advance(&mut self, dt: f64) -> bool {
        let Some(shown) = self.shown.as_mut().filter(|_| self.fade < 1.0) else { return false };
        self.fade = (self.fade + dt / FADE).min(1.0);
        self.changes += 1;
        shown.commit = CommitCounter::from(self.changes);
        if self.fade == 1.0 {
            self.old = None;
        }
        true
    }

    /// What to draw, from front to back. The same may be drawn more than once,
    /// each time under names of its own, and cut to a shape.
    pub fn pictures<'a>(&'a self, area: Rectangle<i32, Physical>, names: &'a [Id; 2], clip: Option<Clip>) -> impl Iterator<Item = Picture> + 'a {
        let alpha = (self.fade * self.fade * (3.0 - 2.0 * self.fade)) as f32;
        let shown = self.shown.iter().map(move |layer| (layer, alpha, &names[layer.side]));
        shown.chain(self.old.iter().map(|layer| (layer, 1.0, &names[layer.side]))).map(move |(layer, alpha, name)| Picture {
            id: name.clone(),
            commit: layer.commit,
            texture: layer.texture.clone(),
            size: layer.size,
            area,
            alpha,
            clip: clip.clone(),
            opaque: true,
        })
    }
}

impl Larkspur {
    /// Sees to it that every screen gets the picture it should have.
    pub fn update_wallpapers(&mut self) {
        let mut wanted: Vec<Wish> = Vec::new();
        for screen in self.screens.iter_mut() {
            let wish = (self.wallpapers.version, screen.pixels());
            if screen.wallpaper.wish != Some(wish) && !wish.1.is_empty() {
                screen.wallpaper.wish = Some(wish);
                // Screens of the same size share one.
                if !wanted.contains(&wish) {
                    wanted.push(wish);
                }
            }
        }
        for wish in wanted {
            self.read_wallpaper(wish, true);
        }
        self.watch_films();
    }

    /// They play only where they can be seen.
    fn watch_films(&mut self) {
        if self.wallpapers.films.is_empty() {
            return;
        }
        let rests = calm() || self.lock.is_dark || self.graphics_lost
            || self.wallpapers.is_on_battery && self.wallpapers.choice.pauses_on_battery;
        let seen: Vec<_> = (0..self.screens.len()).filter(|i| !self.is_covered(*i)).map(|i| self.screens[i].wallpaper.wish).collect();
        let wished = |wish: Wish| self.screens.iter().any(|screen| screen.wallpaper.wish == Some(wish));
        self.wallpapers.films.retain(|playing| wished(playing.wish));
        for playing in &mut self.wallpapers.films {
            playing.film.set_playing(!rests && seen.contains(&Some(playing.wish)));
        }
    }

    fn play_wallpaper(&mut self, wish: Wish, file: PathBuf) {
        let size = film::size_for((wish.1.w, wish.1.h).into());
        let (sender, receiver) = channel::channel();
        let added = self.loop_handle.insert_source(receiver, move |event, _, state: &mut Larkspur| match event {
            Event::Msg(Some(pixels)) => state.show_film(wish, pixels),
            // Then at least a still picture.
            Event::Msg(None) => {
                state.wallpapers.films.retain(|playing| playing.wish != wish);
                state.read_wallpaper(wish, false);
            }
            Event::Closed => {}
        });
        if let Err(err) = added {
            return tracing::error!("no wallpaper: {err}");
        }
        // It may start anew, such as after the graphics card was reset.
        self.wallpapers.films.retain(|playing| playing.wish != wish);
        let choice = &self.wallpapers.choice;
        let film = Film::play(file, size, choice.placement, choice.color(), sender);
        self.wallpapers.films.push(Playing { wish, film, size, textures: [None, None], count: 0 });
    }

    fn show_film(&mut self, wish: Wish, pixels: Vec<u8>) {
        let Some(playing) = self.wallpapers.films.iter_mut().find(|playing| playing.wish == wish) else { return };
        let (size, turn, is_first) = (playing.size, playing.count % 2, playing.count == 0);
        playing.count += 1;
        let renderer = &mut self.backend.renderer;
        let shown = if self.graphics_lost {
            None
        } else {
            let texture = match playing.textures[turn].clone() {
                Some(texture) => renderer.update_memory(&texture, &pixels, Rectangle::from_size(size)).map(|_| texture),
                None => renderer.import_memory(&pixels, Fourcc::Argb8888, size, false),
            };
            texture.inspect_err(|err| tracing::error!("cannot show the wallpaper: {err}")).ok()
        };
        // Now and then is enough to know what can be read on it.
        let is_dark = (playing.count % 60 == 1).then(|| is_dark(&pixels, size));
        playing.film.recycle(pixels);
        let Some(texture) = shown else { return };
        playing.textures[turn] = Some(texture.clone());
        for screen in self.screens.iter_mut().filter(|screen| screen.wallpaper.wish == Some(wish)) {
            if is_first || !screen.wallpaper.go_on(&texture, size) {
                screen.wallpaper.change(texture.clone(), size);
            }
            screen.wallpaper.is_dark = is_dark.unwrap_or(screen.wallpaper.is_dark);
        }
        self.needs_redraw = true;
    }

    fn read_wallpaper(&mut self, wish: Wish, may_move: bool) {
        let (mut files, color, placement) = (self.wallpapers.choice.files(dark()), self.wallpapers.choice.color(), self.wallpapers.choice.placement);
        files.retain(|file| file.exists() && (may_move || !is_film(file)));
        if let Some(film) = files.first().filter(|file| is_film(file)) {
            return self.play_wallpaper(wish, film.clone());
        }
        let (sender, receiver) = channel::channel();
        let added = self.loop_handle.insert_source(receiver, move |event, _, state: &mut Larkspur| {
            if let Event::Msg((pixels, size)) = event {
                state.show_wallpaper(wish, pixels, size);
            }
        });
        if let Err(err) = added {
            return tracing::error!("no wallpaper: {err}");
        }
        std::thread::spawn(move || {
            let size = (wish.1.w, wish.1.h).into();
            let read = files.iter().find_map(|file| {
                let found = read_apart(file, size, placement, color);
                if found.is_none() {
                    tracing::warn!("{} is not a picture", file.display());
                }
                found
            });
            // A colour needs no more than one pixel.
            let plain = || (graphics::draw((1, 1).into(), 1.0, |canvas| canvas.fill((0.0, 0.0, 1.0, 1.0), 0.0, color)), (1, 1).into());
            let _ = sender.send(read.map(|pixels| (pixels, size)).unwrap_or_else(plain));
        });
    }

    fn show_wallpaper(&mut self, wish: Wish, pixels: Vec<u8>, size: Size<i32, Buffer>) {
        // Another may have been chosen in the meantime.
        if self.graphics_lost || !self.screens.iter().any(|screen| screen.wallpaper.wish == Some(wish)) {
            return;
        }
        let is_dark = is_dark(&pixels, size);
        match self.backend.renderer.import_memory(&pixels, Fourcc::Argb8888, size, false) {
            Ok(texture) => {
                for screen in self.screens.iter_mut().filter(|screen| screen.wallpaper.wish == Some(wish)) {
                    screen.wallpaper.change(texture.clone(), size);
                    screen.wallpaper.is_dark = is_dark;
                }
                self.needs_redraw = true;
            }
            Err(err) => tracing::error!("cannot show the wallpaper: {err}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn choice(text: &str) -> Choice {
        serde_json::from_str(text).unwrap()
    }

    #[test]
    fn files_of_a_choice() {
        assert_eq!(choice("{}"), Choice::default());
        let names = |choice: Choice, dark| -> Vec<String> { choice.files(dark).iter().map(|f| f.file_name().unwrap().to_string_lossy().into()).collect() };
        let dark = names(choice(r#"{"picture": "Silk"}"#), true);
        assert!(dark[0] == "Silk-dark.mp4" && dark.contains(&"Silk-dark.jpg".into()) && dark.contains(&"Silk.jpg".into()) && dark.last().unwrap() == "Larkspur.jpg");
        assert_eq!(choice(r#"{"picture": "/home/me/cat.png"}"#).files(false)[0], Path::new("/home/me/cat.png"));
        assert!(names(choice(r#"{"picture": "../../secret"}"#), false).iter().all(|name| name.starts_with("Larkspur.")));
        assert!(choice(r##"{"picture": "", "color": "#ff0000", "placement": "fit"}"##).files(true).is_empty());
    }

    #[test]
    fn brightness_of_the_top() {
        let picture: Vec<u8> = [[255u8, 255, 255, 255]; 16].into_iter().chain([[0, 0, 0, 255]; 16]).flatten().collect();
        assert!(brightness(&picture, (8, 4).into(), 2) > 0.99);
        assert!((0.3..0.7).contains(&brightness(&picture, (8, 4).into(), 4)));
        // A clear sky, as on many pictures.
        assert!(brightness(&[200, 140, 60, 255], (1, 1).into(), 1) < BRIGHT);
    }

    #[test]
    fn colors() {
        assert_eq!(choice(r##"{"color": "#ff0000"}"##).color(), Color::new(0xff0000, 1.0));
        assert_eq!(choice(r#"{"color": "red"}"#).color(), Choice::default().color());
    }
}
