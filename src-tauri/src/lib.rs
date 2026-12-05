pub mod commands;
pub mod font;
pub mod models;
pub mod settings;

use crate::commands::*;
pub use font::*;
pub use models::ipc::*;
pub use settings::*;
use tauri::Manager;
use tauri_plugin_log::{Target, TargetKind};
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
        .plugin(tauri_plugin_store::Builder::new().build())
        .manage(AppState::default())
        .setup(|app| {
            // Load persisted settings (migrated on read) or fall back to defaults.
            let handle = app.handle();
            if let Ok(settings) = settings::load(&handle) {
                let state = app.state::<AppState>();
                *state.app_settings.write().unwrap() = settings;
            }

            #[cfg(debug_assertions)]
            {
                let window = app.get_webview_window("main").unwrap();
                window.open_devtools();
            }

            Ok(())
        });

    builder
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
            read_file,
            write_file,
            list_files,
        ])
        .run(tauri::generate_context!())
        .expect("error while building tauri application");
}
