pub mod commands;
pub mod font;
pub mod models;
pub mod persistence;
pub mod settings;

use crate::commands::*;
pub use font::*;
pub use models::ipc::*;
pub use settings::*;
use std::collections::HashSet;
use tauri::Manager;
use tauri_plugin_log::{Target, TargetKind};
/// Configure shared application state, startup persistence hydration, and all `TauriBridge` commands.
pub fn configure_builder<R: tauri::Runtime>(builder: tauri::Builder<R>) -> tauri::Builder<R> {
    builder
        .manage(AppState::default())
        .setup(|app| {
            // Load persisted settings (migrated on read) or fall back to defaults.
            let handle = app.handle();
            let state = app.state::<AppState>();
            if let Ok(settings) = settings::load(handle) {
                sync_app_settings_mirrors(&state, &settings);
            }

            match handle.path().app_data_dir() {
                Ok(app_data_dir) => match persistence::load_all_notes(&app_data_dir) {
                    Ok(notes) => {
                        let note_ids: HashSet<uuid::Uuid> = notes.iter().map(|n| n.id).collect();
                        let mut notes_map = state.notes.write().unwrap();
                        for note in notes {
                            notes_map.insert(note.id, note);
                        }
                        drop(notes_map);

                        match persistence::load_widgets_from_sidecars(&app_data_dir, &note_ids) {
                            Ok(widgets) => {
                                let mut widgets_map = state.widgets.write().unwrap();
                                for widget in widgets {
                                    widgets_map.insert(widget.id, widget);
                                }
                            }
                            Err(e) => tracing::warn!("failed to load persisted sidecars: {e}"),
                        }
                    }
                    Err(e) => tracing::warn!("failed to load persisted notes: {e}"),
                },
                Err(e) => tracing::warn!("failed to resolve app_data_dir on startup: {e}"),
            }

            #[cfg(debug_assertions)]
            if let Some(window) = app.get_webview_window("main") {
                window.open_devtools();
            }

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            create_note,
            get_note,
            list_notes,
            update_note,
            delete_note,
            add_widget,
            move_widget,
            resize_widget,
            remove_widget,
            list_widgets,
            get_grid_layout,
            save_grid_layout,
            load_grid_layout,
            recalculate_grid,
            get_font_settings,
            update_font_settings,
            get_settings,
            reset_settings,
            list_fonts,
            shape_text,
            measure_text,
            resolve_font_fallback,
            get_current_breakpoint,
            set_breakpoint,
            parse_markdown,
            get_locale_settings,
            update_locale_settings,
            format_date,
            translate,
            read_file,
            write_file,
            list_files,
        ])
}

pub fn run() {
    let builder = tauri::Builder::default()
        .plugin(
            tauri_plugin_log::Builder::default()
                .targets([
                    Target::new(TargetKind::Stdout),
                    Target::new(TargetKind::LogDir {
                        file_name: Some("kenar-nevis.log".to_string()),
                    }),
                ])
                .level(log::LevelFilter::Info)
                .build(),
        )
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_fs::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_store::Builder::new().build());

    configure_builder(builder)
        .run(tauri::generate_context!())
        .expect("error while building tauri application");
}
