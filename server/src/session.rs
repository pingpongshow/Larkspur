//! Announces the session to the rest of the system.
//!
//! Background services, such as the portals that show file dialogs, are started
//! by systemd rather than by us. They only find the screen if we tell systemd
//! where it is; until then, any app that needs them hangs.

use std::{env, ffi::{OsStr, OsString}, os::unix::process::CommandExt, process::Command, sync::LazyLock};

use smithay::reexports::rustix::process::{getrlimit, setrlimit, Resource, Rlimit};

const TARGET: &str = "larkspur-session.target";

/// Where programs look for apps, icons and kinds of files. Apps that are one
/// folder, such as those in Applications, are described in the last place,
/// see `LaunchService` in `system`; those from Flathub in the two before.
static DATA: LazyLock<OsString> = LazyLock::new(|| {
    let set = |name: &str| env::var(name).ok().filter(|value| !value.is_empty());
    let home = set("HOME").unwrap_or_default();
    let own = set("XDG_DATA_HOME").unwrap_or_else(|| format!("{home}/.local/share"));
    let mut all: Vec<String> = set("XDG_DATA_DIRS").unwrap_or_else(|| "/usr/local/share:/usr/share".into()).split(':').map(String::from).collect();
    for folder in [format!("{own}/flatpak/exports/share"), "/var/lib/flatpak/exports/share".into(), format!("{own}/larkspur/apps")] {
        if !all.contains(&folder) {
            all.push(folder);
        }
    }
    all.join(":").into()
});

fn variables(display: &OsStr) -> [(&'static str, &OsStr); 8] {
    [
        ("XDG_DATA_DIRS", DATA.as_os_str()),
        ("WAYLAND_DISPLAY", display),
        ("XDG_CURRENT_DESKTOP", OsStr::new("Larkspur")),
        ("XDG_SESSION_TYPE", OsStr::new("wayland")),
        // For apps that draw the pointer themselves, such as those for X11.
        ("XCURSOR_THEME", OsStr::new("Larkspur")),
        // GTK and Qt then ask for files with the dialog of Files, as our own apps do.
        ("GTK_USE_PORTAL", OsStr::new("1")),
        ("GDK_DEBUG", OsStr::new("portals")),
        ("QT_QPA_PLATFORMTHEME", OsStr::new("xdgdesktopportal")),
    ]
}

/// Apps hand over files, such as pictures, and one that hoards them must not
/// use up the server's. Returns the limit that programs get, as some are slow
/// with a high one.
static FILES: LazyLock<Rlimit> =
    LazyLock::new(|| getrlimit(Resource::Nofile));

pub fn raise_file_limit() {
    let maximum = FILES.maximum;
    if let Err(err) = setrlimit(Resource::Nofile, Rlimit { current: maximum, maximum }) {
        tracing::warn!("cannot raise the limit of open files: {err}");
    }
}

/// A shell command that runs as an app of this session.
pub fn command(command: &str, display: &OsStr, x11: Option<&str>) -> Command {
    let mut process = Command::new("/bin/sh");
    process.args(["-c", command]).envs(variables(display)).envs(x11.map(|name| ("DISPLAY", name)));
    let files = FILES.clone();
    // SAFETY: only async-signal-safe functions run in the child.
    unsafe {
        process.pre_exec(move || {
            // We wait for the signals to end in our own way, and the child would
            // inherit that: nothing but force could end it, or what it starts.
            let mut none: libc::sigset_t = std::mem::zeroed();
            libc::sigemptyset(&mut none);
            libc::sigprocmask(libc::SIG_SETMASK, &none, std::ptr::null_mut());
            Ok(setrlimit(Resource::Nofile, files.clone())?)
        });
    }
    process
}

fn run(program: &str, configure: impl FnOnce(&mut Command) -> &mut Command) {
    match configure(&mut Command::new(program)).status() {
        Ok(status) if status.success() => {}
        Ok(status) => tracing::warn!("{program}: {status}"),
        Err(err) => tracing::warn!("cannot run {program}: {err}"),
    }
}

pub fn begin(display: &OsStr, x11: Option<&str>) {
    let all: Vec<_> = variables(display).into_iter().chain(x11.map(|name| ("DISPLAY", OsStr::new(name)))).collect();
    // After a crash, services of the old session may still look for its screen.
    run("systemctl", |c| c.args(["--user", "stop", TARGET]));
    run("dbus-update-activation-environment", |c| {
        c.arg("--systemd").args(all.iter().map(|(name, _)| name)).envs(all.iter().copied())
    });
    run("systemctl", |c| c.args(["--user", "start", "--no-block", TARGET]));
}

pub fn end() {
    run("systemctl", |c| c.args(["--user", "stop", "--no-block", TARGET]));
    run("systemctl", |c| {
        c.args(["--user", "unset-environment"]).args(variables(OsStr::new("")).map(|(name, _)| name)).arg("DISPLAY")
    });
}
