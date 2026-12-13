//! Code generated from the Larkspur protocols in `protocols/`.

#![allow(clippy::all, non_camel_case_types, non_upper_case_globals, unused)]

macro_rules! protocol {
    ($name:ident, $path:literal $(, uses $($other:ident)::+)?) => {
        pub mod $name {
            use smithay::reexports::wayland_server;
            use wayland_server::protocol::*;
            $(use smithay::reexports::$($other)::+::*;)?

            pub mod __interfaces {
                use smithay::reexports::wayland_server;
                use wayland_server::backend as wayland_backend;
                use wayland_server::protocol::__interfaces::*;
                $(use smithay::reexports::$($other)::+::__interfaces::*;)?
                wayland_scanner::generate_interfaces!($path);
            }
            use self::__interfaces::*;
            wayland_scanner::generate_server_code!($path);
        }
    };
}

protocol!(app, "../protocols/larkspur-app-v1.xml");
protocol!(appmenu, "../protocols/foreign/kde-appmenu.xml");
protocol!(capture, "../protocols/larkspur-capture-v1.xml");
protocol!(displays, "../protocols/larkspur-displays-v1.xml");
protocol!(gtk, "../protocols/foreign/gtk-shell.xml");
protocol!(lock, "../protocols/larkspur-lock-v1.xml");
protocol!(material, "../protocols/larkspur-material-v1.xml");
protocol!(shell, "../protocols/larkspur-shell-v1.xml");
protocol!(window, "../protocols/larkspur-window-v1.xml", uses wayland_protocols::xdg::shell::server);
