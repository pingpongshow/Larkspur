//! What the shell knows of the desktops and the overview, and what it asks for.

use smithay::{
    reexports::wayland_server::{backend::ClientId, protocol::wl_surface::WlSurface, Client, DataInit, Dispatch, DisplayHandle},
    wayland::compositor::with_states,
};

use crate::{
    overview::{Kind, Places},
    protocols::shell::{
        larkspur_shell_space_v1::{self, LarkspurShellSpaceV1, State as SpaceState},
        larkspur_shell_v1::{LarkspurShellV1, Overview as Shown},
    },
    rules::{app, AppKey},
    spring::Frame,
    state::Larkspur,
};

/// A desktop as the shell knows it.
pub struct ToldSpace {
    id: u32,
    object: LarkspurShellSpaceV1,
    position: Option<(String, u32)>,
    full: Option<(Option<AppKey>, String)>,
    state: Option<SpaceState>,
}

impl Larkspur {
    /// Returns whether anything changed.
    pub fn tell_spaces(&mut self, shell: &LarkspurShellV1, client: &Client) -> bool {
        let mut changed = false;
        let target = self.drop_target();
        let mut now = Vec::new();
        for screen in self.screens.iter() {
            for (index, desk) in screen.desks.row.iter().enumerate() {
                let mut state = SpaceState::empty();
                state.set(SpaceState::Current, index == screen.desks.current);
                state.set(SpaceState::Target, target == Some(desk.id));
                let full = desk.window.as_ref().map(|window| (app(window), window.title()));
                now.push((desk.id, (screen.name.clone(), index as u32), full, state));
            }
        }
        self.shell.spaces.retain(|told| {
            let stays = now.iter().any(|(id, ..)| *id == told.id);
            if !stays {
                told.object.closed();
                changed = true;
            }
            stays
        });
        for (id, position, full, state) in now {
            let index = match self.shell.spaces.iter().position(|told| told.id == id) {
                Some(index) => index,
                None => {
                    let made = client.create_resource::<LarkspurShellSpaceV1, _, Self>(&self.display_handle, 1, id);
                    let Ok(object) = made else { return changed };
                    shell.space_added(&object);
                    self.shell.spaces.push(ToldSpace { id, object, position: None, full: None, state: None });
                    self.shell.spaces.len() - 1
                }
            };
            let owner = full.as_ref().and_then(|(key, _)| self.shell.app_object_told(key.as_ref()?));
            let told = &mut self.shell.spaces[index];
            if told.position.as_ref() != Some(&position) {
                told.object.position(position.0.clone(), position.1);
                told.position = Some(position);
                changed = true;
            }
            if let Some(full) = full.filter(|full| told.full.as_ref() != Some(full)) {
                told.object.full_screen(owner.as_ref(), full.1.clone());
                // Its app may only be told later.
                told.full = (owner.is_some() || full.0.is_none()).then_some(full);
                changed = true;
            }
            if told.state != Some(state) {
                told.object.state(state);
                told.state = Some(state);
                changed = true;
            }
        }

        // Places first, so that all is known when the overview opens.
        for index in 0..self.shell.windows.len() {
            let window = self.shell.windows[index].window.clone();
            let place = self.thumbnail(&window).map(|(screen, frame)| (self.screens[screen].name.clone(), frame));
            let told = &mut self.shell.windows[index];
            if told.thumbnail != place {
                let (screen, frame) = place.clone().unwrap_or_default();
                told.object.thumbnail(screen, frame.loc.x, frame.loc.y, frame.size.w, frame.size.h);
                told.thumbnail = place;
                changed = true;
            }
        }
        let kind = match &self.overview.kind {
            None => Shown::None,
            Some(Kind::Windows) => Shown::Windows,
            Some(Kind::App(_)) => Shown::App,
            Some(Kind::Desktop) => Shown::Desktop,
        };
        let leaving = kind != Shown::None && !self.overview.is_open && !self.overview.held;
        if self.shell.overview != Some((kind, leaving)) {
            shell.overview(kind, leaving as u32);
            self.shell.overview = Some((kind, leaving));
            changed = true;
        }
        changed
    }

    pub fn show_overview(&mut self, kind: Shown) {
        self.finish_shell_menu();
        match kind {
            Shown::None => self.close_overview(),
            Shown::Windows => self.open_overview(Kind::Windows),
            Shown::Desktop => self.open_overview(Kind::Desktop),
            Shown::App => {
                if let Some(kind) = self.app_overview() {
                    self.open_overview(kind);
                }
            }
        }
    }

    /// `frame` is `None` if it is to be taken away.
    pub fn place_space(&mut self, surface: &WlSurface, id: Option<u32>, frame: Option<Frame>, radius: f64) {
        if self.overview.part(surface).is_none() {
            return;
        }
        with_states(surface, |states| {
            let mut cached = states.cached_state.get::<Places>();
            let places = cached.pending();
            match id {
                None => places.new = frame,
                Some(id) => {
                    places.desks.retain(|(of, ..)| *of != id);
                    places.desks.extend(frame.map(|frame| (id, frame, radius)));
                }
            }
        });
    }
}

/// A rectangle that a client sent; one without a size stands for none.
pub fn given(x: f64, y: f64, width: f64, height: f64) -> Option<Frame> {
    let is_usable = width >= 1.0 && height >= 1.0 && width <= 4096.0 && height <= 4096.0;
    is_usable.then(|| Frame::new((x, y).into(), (width, height).into()))
}

impl Dispatch<LarkspurShellSpaceV1, u32> for Larkspur {
    fn request(
        state: &mut Self, _: &Client, _: &LarkspurShellSpaceV1, request: larkspur_shell_space_v1::Request, id: &u32,
        _: &DisplayHandle, _: &mut DataInit<'_, Self>,
    ) {
        use larkspur_shell_space_v1::Request;
        match request {
            Request::Activate => {
                state.finish_shell_menu();
                if let Some((screen, index)) = state.find_desk(*id) {
                    state.go_to_desk(screen, index);
                }
                state.close_overview();
            }
            Request::Remove => state.remove_desk(*id),
            Request::Move { index } => state.move_desk(*id, index as usize),
            Request::Place { surface, x, y, width, height, radius } => {
                state.place_space(&surface, Some(*id), given(x, y, width, height), radius.clamp(0.0, 64.0));
            }
            Request::Destroy => {}
        }
    }

    fn destroyed(state: &mut Self, _: ClientId, object: &LarkspurShellSpaceV1, _: &u32) {
        state.shell.spaces.retain(|told| told.object != *object);
    }
}
