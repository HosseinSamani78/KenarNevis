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
use std::ffi::OsStr;
use std::path::{Path, PathBuf};
use tauri::Manager;
use tauri::utils::config::AppDirectoriesOverride;
use tauri_plugin_log::{Target, TargetKind};

/// Environment variable used to override all runtime app directories (data, config, local data, cache, logs).
pub const DATA_DIR_ENV_VAR: &str = "KENAR_NEVIS_DATA_DIR";

/// CLI flag used to override all runtime app directories (`--data-dir <path>` or `--data-dir=<path>`).
pub const DATA_DIR_FLAG: &str = "--data-dir";

/// Resolve an optional isolated runtime data directory from CLI arguments or environment variable.
///
/// CLI `--data-dir` takes precedence over `KENAR_NEVIS_DATA_DIR`. Relative paths are resolved
/// against `current_dir` (or `std::env::current_dir()`). When unset or empty, returns `Ok(None)`
/// so Tauri preserves default OS directory resolution.
pub fn resolve_data_dir_override<I, S>(
    args: I,
    env_value: Option<&str>,
    current_dir: Option<&Path>,
) -> Result<Option<PathBuf>, String>
where
    I: IntoIterator<Item = S>,
    S: AsRef<OsStr>,
{
    let mut cli_dir: Option<PathBuf> = None;
    let mut iter = args.into_iter();

    while let Some(arg) = iter.next() {
        let arg_os = arg.as_ref();
        if arg_os == OsStr::new(DATA_DIR_FLAG) {
            let value = iter
                .next()
                .ok_or_else(|| format!("Missing path after {DATA_DIR_FLAG}"))?;
            let value_os = value.as_ref();
            if value_os.to_string_lossy().trim().is_empty() {
                return Err(format!("Missing path after {DATA_DIR_FLAG}"));
            }
            cli_dir = Some(PathBuf::from(value_os));
        } else if let Some(arg_str) = arg_os.to_str()
            && let Some(raw_path) = arg_str.strip_prefix("--data-dir=")
        {
            if raw_path.trim().is_empty() {
                return Err(format!("Missing path after {DATA_DIR_FLAG}="));
            }
            cli_dir = Some(PathBuf::from(raw_path));
        }
    }

    let selected = cli_dir.or_else(|| {
        env_value
            .filter(|v| !v.trim().is_empty())
            .map(PathBuf::from)
    });

    match selected {
        None => Ok(None),
        Some(path) if path.is_absolute() => Ok(Some(path)),
        Some(path) => {
            let base = match current_dir {
                Some(cwd) => cwd.to_path_buf(),
                None => std::env::current_dir()
                    .map_err(|e| format!("resolve current working directory: {e}"))?,
            };
            Ok(Some(base.join(path)))
        }
    }
}

/// Apply an isolated root directory override to Tauri's `Context` before launching the app.
pub fn apply_data_dir_override<R: tauri::Runtime>(
    context: &mut tauri::Context<R>,
    data_dir: Option<PathBuf>,
) {
    if let Some(dir) = data_dir {
        context.config_mut().app.app_directories_override = Some(AppDirectoriesOverride::Root(dir));
    }
}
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

            #[cfg(all(debug_assertions, not(feature = "webdriver")))]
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
    let env_value = std::env::var(DATA_DIR_ENV_VAR).ok();
    let override_dir = resolve_data_dir_override(
        std::env::args_os().skip(1),
        env_value.as_deref(),
        std::env::current_dir().ok().as_deref(),
    )
    .expect("invalid runtime data directory override");

    if let Some(ref dir) = override_dir {
        persistence::ensure_dir(dir).expect("failed to create runtime data directory");
    }

    let mut context = tauri::generate_context!();
    apply_data_dir_override(&mut context, override_dir);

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

    #[cfg(feature = "webdriver")]
    let builder = builder.plugin(tauri_plugin_webdriver::init());

    configure_builder(builder)
        .run(context)
        .expect("error while building tauri application");
}
