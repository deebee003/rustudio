//! rustudio: a browser editor for Roblox place and model files.
//!
//! This crate is the studio: the editor (`app::Editor`), its panels and
//! viewport, the plugin host and plugin API, the toolbox, and the widgets the
//! web build shares. It is compiled to `wasm32-unknown-unknown` and started by
//! `crates/rustudio-web`, and it builds on the crates under `crates/` —
//! `rustudio-core` (document, math, assets, logging), `rustudio-physics`
//! (solver, bodies, collision, queries), `rustudio-render` (wgpu renderer,
//! scene, lighting), `rustudio-engine` (Luau runtime, API domains,
//! replication, GUI, audio, rigs), `rustudio-account` (the Roblox session)
//! and `rustudio-net` (Team Create).
//!
//! What is not added here: code that belongs to a crate below (a domain, a
//! renderer pass, a solver step) and code that only the player needs. An
//! import that points up from one of those crates does not compile, which is
//! the boundary this crate sits on top of.
//!
//! The browser entry point is `crates/rustudio-web/src/main.rs`.

pub mod addons;
pub mod android_bridge;
pub mod anim_editor;
pub mod mobile_ui;
pub mod setup_screen;
pub mod command_bar;
pub mod asset_manager;
pub mod plugin_store;
pub mod toolbox;
pub mod ui_pointer;
pub mod account_ui;
pub mod char_builder;
pub mod ribbon_quick;
pub mod collaborate_ui;
pub mod game_settings_ui;
pub mod join_ui;
pub mod app;
mod viewport_fullscreen;
pub use rustudio_player::{account, asset_report, emote_wheel, game, game_view, keys, offscreen, run_harness, player_app, play};
pub mod class_icons;
pub mod christmas;
pub mod debug_report;
pub mod device_sim;
pub mod explorer;
pub mod file_dialog;
pub mod studio_settings;
pub mod icons;
pub mod bytecode_panel;
pub mod drafts_panel;
pub mod live_drafts;
pub mod live_sync;
pub mod mcp;
pub mod assistant;
pub mod layout_store;
pub mod camera_store;
mod panel_cache;
pub mod panels;
pub mod part_drag;
pub mod part_comments;
pub mod output_panel;
pub mod os_clipboard;
pub mod wayland_dnd;
pub mod props_layout;
pub mod prop_slider;
pub mod color_editors;
pub mod number_sequence_editor;
pub mod color_sequence_editor;
pub mod plugin_host;
mod mesh_export;
pub mod properties;
pub mod save_to_roblox;
pub mod script_editor;
pub mod shortcuts;
pub mod terrain_editor;
pub mod terrain_ui;
pub mod terrain_brush;
pub mod terrain_gen;
pub mod studio_ui;
pub mod studio_actions;
pub mod studio_ribbon;
pub mod service_visibility;
pub mod studio_panels;
pub mod start_page;
pub mod group_icons;
pub mod touch_scroll;
pub mod viewport;
pub mod gui_gizmo;
pub mod viewport_menu;

/// The desktop and mobile builds are gone: the website is the product.
/// These stubs keep the shared editor UI compiling in the browser, where the
/// native-only windows, file sync, updater and self-test harness do not exist.
#[cfg(target_arch = "wasm32")]
mod wasm_stubs;
#[cfg(target_arch = "wasm32")]
pub use wasm_stubs::{
    cloud_ui, file_sync, frame_watchdog,
    hypr, native_loop, project,
    project_config, project_export, project_sync, project_ui, selftest, studio_hooks,
    ui_shots, update,
};
