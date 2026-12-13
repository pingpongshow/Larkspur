//! Notices apps that have stopped answering, so that the mouse says so and
//! their windows can still be moved, put away and closed.

use std::{
    collections::HashMap,
    time::{Duration, Instant},
};

use calloop::timer::{TimeoutAction, Timer};
use smithay::{
    reexports::{
        rustix::process::{kill_process, Pid, Signal},
        wayland_server::{
            backend::{ClientId, DisconnectReason},
            protocol::wl_surface::WlSurface,
            Resource,
        },
    },
    utils::SERIAL_COUNTER,
    wayland::shell::xdg::ShellClient,
};

use crate::{
    state::{ClientState, Larkspur, Role},
    rules::{app, AppKey},
    window::Window,
};

/// Apps may take a moment over some things without anybody minding.
const PATIENCE: Duration = Duration::from_secs(3);
/// How often to ask while the app is used.
const PAUSE: Duration = Duration::from_secs(1);
/// How fast the wait pointer turns.
const TURN: Duration = Duration::from_millis(crate::cursor::PHASE_TIME as u64);

pub struct Question {
    shell: ShellClient,
    asked: Instant,
    answered: bool,
    /// It took too long. The mouse stays away from it until it answers.
    busy: bool,
}

pub type Questions = HashMap<ClientId, Question>;

impl Larkspur {
    pub fn is_busy(&self, window: &Window) -> bool {
        let client = window.surface().wl_surface().client();
        client.is_some_and(|c| self.questions.get(&c.id()).is_some_and(|q| q.busy))
    }

    /// Asks the app of a surface for an answer. Called when the user does
    /// something with it, as it does not matter otherwise.
    pub fn ask_if_alive(&mut self, surface: &WlSurface) {
        let Some(client) = surface.client() else { return };
        let id = client.id();
        if self.questions.get(&id).is_some_and(|q| !q.answered || q.asked.elapsed() < PAUSE) {
            return;
        }
        let Some(window) = self.all_windows().find(|w| w.surface().wl_surface().client().is_some_and(|c| c.id() == id)) else { return };
        let shell = window.surface().client();
        // An error means that an earlier question still waits, which is as good.
        let _ = shell.send_ping(SERIAL_COUNTER.next_serial());
        let asked = Instant::now();
        self.questions.insert(id.clone(), Question { shell, asked, answered: false, busy: false });
        let _ = self.loop_handle.insert_source(Timer::from_duration(PATIENCE), move |_, _, state| {
            if let Some(question) = state.questions.get_mut(&id).filter(|q| q.asked == asked && !q.answered) {
                question.busy = true;
                tracing::warn!("an app does not answer");
                state.point_again();
                state.turn_pointer();
            }
            TimeoutAction::Drop
        });
    }

    pub fn app_answered(&mut self, shell: &ShellClient) {
        let Some(question) = self.questions.values_mut().find(|q| q.shell == *shell) else { return };
        question.answered = true;
        if std::mem::take(&mut question.busy) {
            tracing::info!("the app answers again");
            self.point_again();
        }
    }

    /// The same place may now mean something else.
    fn point_again(&mut self) {
        let location = self.seat.get_pointer().unwrap().current_location();
        let time = self.start_time.elapsed().as_millis() as u32;
        self.point_at(location, time);
    }

    /// Keeps a pointer moving that says that something is at work.
    pub fn turn_pointer(&mut self) {
        if std::mem::replace(&mut self.pointer_turns, true) {
            return;
        }
        let _ = self.loop_handle.insert_source(Timer::from_duration(TURN), |_, _, state| {
            let turns = state.cursor_icon().is_some_and(crate::cursor::turns);
            if !turns && !state.questions.values().any(|q| q.busy) {
                state.pointer_turns = false;
                return TimeoutAction::Drop;
            }
            state.needs_redraw |= turns;
            TimeoutAction::ToDuration(TURN)
        });
    }

    pub fn forget_dead_apps(&mut self) {
        if self.questions.is_empty() {
            return;
        }
        let mut alive: Vec<_> = Vec::new();
        for window in self.all_windows() {
            alive.extend(window.surface().wl_surface().client().map(|c| c.id()));
        }
        self.questions.retain(|id, _| alive.contains(id));
    }

    /// Ends an app at once, without asking it.
    pub fn force_quit(&mut self, key: &AppKey) {
        let windows = || self.all_windows().find(|w| app(w).as_ref() == Some(key)).and_then(|w| w.surface().wl_surface().client());
        let Some(client) = self.app_object(key).and_then(|app| app.object.client()).or_else(windows) else { return };
        if client.get_data::<ClientState>().is_none_or(|c| c.role != Role::App) {
            // One program serves all X11 apps, so ending it would end them all.
            return self.quit_app(key);
        }
        if let Ok(credentials) = client.get_credentials(&self.display_handle) {
            if let Some(pid) = Pid::from_raw(credentials.pid).filter(|_| credentials.pid > 1) {
                tracing::info!("ending process {} on request", credentials.pid);
                if let Err(err) = kill_process(pid, Signal::KILL) {
                    tracing::warn!("cannot end it: {err}");
                }
            }
        }
        // Its windows go now, even if the process lingers.
        self.display_handle.backend_handle().kill_client(client.id(), DisconnectReason::ConnectionClosed);
    }
}
