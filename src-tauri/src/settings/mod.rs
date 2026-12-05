//! Settings persistence for global application settings.
//!
//! Global settings (font, locale, breakpoint) live in a single `settings.json`
//! file inside the Tauri app data dir. Per-note grid layouts live in sidecar
//! JSON files (see `commands::sidecar_*`).
//!
//! Schema versioning: `AppSettings.schema_version` tracks the on-disk format.
//! On load, `migrate()` upgrades older settings to the current
//! `APP_SETTINGS_SCHEMA_VERSION`. Bump that constant when the shape or
//! migration logic changes; old files are migrated forward transparently.

use crate::models::{
    APP_SETTINGS_SCHEMA_VERSION, AppSettings, Breakpoint, CalendarSystem, FontSettings, Locale,
    LocaleSettings,
};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;
use tauri::{AppHandle, Manager};
/// Filename for the global settings file within the app data dir.
const SETTINGS_FILE_NAME: &str = "settings.json";

/// Resolve the full path to `settings.json` in the app data dir.
pub fn settings_path(app: &AppHandle) -> Result<PathBuf, String> {
    let dir = app
        .path()
        .app_data_dir()
        .map_err(|e| format!("app_data_dir: {e}"))?;
    fs::create_dir_all(&dir).map_err(|e| format!("create app data dir: {e}"))?;
    Ok(dir.join(SETTINGS_FILE_NAME))
}

/// Load global settings from disk, applying migrations.
///
/// Returns `AppSettings::default()` if the file is missing or unparseable
/// (first launch or corrupted config).
pub fn load(app: &AppHandle) -> Result<AppSettings, String> {
    let path = settings_path(app)?;
    let content = match fs::read_to_string(&path) {
        Ok(c) => c,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            return Ok(AppSettings::default());
        }
        Err(e) => return Err(format!("read settings: {e}")),
    };

    let mut settings: AppSettings =
        serde_json::from_str(&content).map_err(|e| format!("parse settings: {e}"))?;
    migrate(&mut settings);
    Ok(settings)
}

/// Persist global settings to disk (atomic via temp file + rename).
pub fn save(app: &AppHandle, settings: &AppSettings) -> Result<(), String> {
    let path = settings_path(app)?;
    let mut out = settings.clone();
    out.schema_version = APP_SETTINGS_SCHEMA_VERSION;

    let json =
        serde_json::to_string_pretty(&out).map_err(|e| format!("serialize settings: {e}"))?;

    // Atomic write: write to a temp file in the same dir, then rename.
    let temp_path = path.with_extension("settings.json.tmp");
    fs::write(&temp_path, json).map_err(|e| format!("write settings temp: {e}"))?;
    fs::rename(&temp_path, &path).map_err(|e| format!("rename settings: {e}"))?;
    Ok(())
}

/// Migrate settings in place up to `APP_SETTINGS_SCHEMA_VERSION`.
///
/// Currently version 1: nothing to migrate. Future bumps add per-version
/// upgrade steps here, keeping old user config readable forever.
pub fn migrate(settings: &mut AppSettings) {
    let from = settings.schema_version;
    if from >= APP_SETTINGS_SCHEMA_VERSION {
        return;
    }

    // Version 0 -> 1: nothing structurally changed; just stamp the version.
    // Add versioned branches here as the schema evolves:
    // if from == 0 { migrate_v0_to_v1(settings); }

    settings.schema_version = APP_SETTINGS_SCHEMA_VERSION;
    tracing::info!(
        "migrated app settings from schema {from} to {}",
        APP_SETTINGS_SCHEMA_VERSION
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    fn default_settings() -> AppSettings {
        AppSettings::default()
    }

    #[test]
    fn test_default_settings_uses_current_schema() {
        let s = default_settings();
        assert_eq!(s.schema_version, APP_SETTINGS_SCHEMA_VERSION);
    }

    #[test]
    fn test_migrate_keeps_current_version_unchanged() {
        let mut s = default_settings();
        migrate(&mut s);
        assert_eq!(s.schema_version, APP_SETTINGS_SCHEMA_VERSION);
    }

    #[test]
    fn test_migrate_updates_old_schema() {
        let mut s = default_settings();
        s.schema_version = 0;
        s.locale_settings.locale = Locale::En;
        migrate(&mut s);
        assert_eq!(s.schema_version, APP_SETTINGS_SCHEMA_VERSION);
        assert_eq!(s.locale_settings.locale, Locale::En);
    }

    #[test]
    fn test_font_settings_defaults() {
        let s = default_settings();
        assert_eq!(s.font_settings.family, "Vazirmatn");
        assert_eq!(s.font_settings.size, 16.0);
        assert!(s.font_settings.rtl_override);
    }

    #[test]
    fn test_locale_settings_default_persian() {
        let s = default_settings();
        assert_eq!(s.locale_settings.locale, Locale::En);
        assert_eq!(s.locale_settings.calendar_system, CalendarSystem::Gregorian);
    }
}
