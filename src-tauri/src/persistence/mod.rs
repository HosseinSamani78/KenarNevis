//! PersistenceLayer for Notes (`.md` + YAML frontmatter), grid layout sidecars
//! (`.json` with schema migration), atomic writes, startup reload, delete cascade,
//! and optional local git history integration.

use crate::models::ipc::{
    GRID_LAYOUT_SCHEMA_VERSION, GridCoordinates, GridLayoutSidecar, Note, Widget,
};
use chrono::{DateTime, Utc};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use uuid::Uuid;

const NOTES_DIR_NAME: &str = "notes";
const GRIDS_DIR_NAME: &str = "grids";
const RESERVED_NOTE_KEYS: [&str; 4] = ["id", "title", "created_at", "updated_at"];

/// Ensure directory `dir` exists on disk.
pub fn ensure_dir(dir: &Path) -> Result<(), String> {
    fs::create_dir_all(dir).map_err(|e| format!("create dir {}: {e}", dir.display()))
}

/// Directory storing persisted `.md` notes inside the app data dir.
pub fn notes_dir(app_data_dir: &Path) -> PathBuf {
    app_data_dir.join(NOTES_DIR_NAME)
}

/// Directory storing per-note `GridLayoutSidecar` `.json` files.
pub fn grids_dir(app_data_dir: &Path) -> PathBuf {
    app_data_dir.join(GRIDS_DIR_NAME)
}

/// Canonical `.md` path for a `Note` within `app_data_dir`.
pub fn note_path(app_data_dir: &Path, note_id: Uuid) -> PathBuf {
    notes_dir(app_data_dir).join(format!("{note_id}.md"))
}

/// Canonical `.json` sidecar path for a `Note`'s grid layout within `dir`.
pub fn sidecar_path(dir: &Path, note_id: Uuid) -> PathBuf {
    dir.join(format!("{note_id}.json"))
}

/// Atomically write `contents` to `path` via a sibling temporary file + rename.
pub fn write_atomic(path: &Path, contents: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("create parent dir: {e}"))?;
    }

    let file_name = path.file_name().and_then(|n| n.to_str()).unwrap_or("file");
    let temp_path = path.with_file_name(format!(".{file_name}.tmp.{}", Uuid::new_v4()));

    if let Err(e) = fs::write(&temp_path, contents) {
        let _ = fs::remove_file(&temp_path);
        return Err(format!("write temp file: {e}"));
    }

    if let Err(e) = fs::rename(&temp_path, path) {
        let _ = fs::remove_file(&temp_path);
        return Err(format!("rename temp file: {e}"));
    }

    Ok(())
}

/// Split optional leading YAML frontmatter (`---` ... `---`) from the markdown body.
pub fn split_yaml_frontmatter(raw: &str) -> (Option<&str>, &str) {
    let after_open = if let Some(rest) = raw.strip_prefix("---\r\n") {
        rest
    } else if let Some(rest) = raw.strip_prefix("---\n") {
        rest
    } else {
        return (None, raw);
    };

    let mut offset = 0usize;
    for segment in after_open.split_inclusive('\n') {
        let trimmed = segment.trim_end_matches(['\r', '\n']);
        if trimmed == "---" {
            let yaml = &after_open[..offset];
            let body = &after_open[offset + segment.len()..];
            return (Some(yaml), body);
        }
        offset += segment.len();
    }

    // Handle closing `---` at EOF without a trailing newline.
    if after_open[offset..].trim_end_matches('\r') == "---" {
        return (Some(&after_open[..offset]), "");
    }

    (None, raw)
}

/// Serialize a `Note` as Markdown with YAML frontmatter.
pub fn serialize_note_markdown(note: &Note) -> Result<String, String> {
    let mut mapping = serde_yaml::Mapping::new();
    mapping.insert(
        serde_yaml::Value::String("id".to_string()),
        serde_yaml::Value::String(note.id.to_string()),
    );
    mapping.insert(
        serde_yaml::Value::String("title".to_string()),
        serde_yaml::Value::String(note.title.clone()),
    );
    mapping.insert(
        serde_yaml::Value::String("created_at".to_string()),
        serde_yaml::Value::String(note.created_at.to_rfc3339()),
    );
    mapping.insert(
        serde_yaml::Value::String("updated_at".to_string()),
        serde_yaml::Value::String(note.updated_at.to_rfc3339()),
    );

    if let serde_json::Value::Object(extra) = &note.frontmatter {
        for (key, value) in extra {
            if RESERVED_NOTE_KEYS.contains(&key.as_str()) {
                continue;
            }
            let yaml_val =
                serde_yaml::to_value(value).map_err(|e| format!("serialize frontmatter: {e}"))?;
            mapping.insert(serde_yaml::Value::String(key.clone()), yaml_val);
        }
    }

    let mut yaml = serde_yaml::to_string(&serde_yaml::Value::Mapping(mapping))
        .map_err(|e| format!("serialize note yaml: {e}"))?;
    if !yaml.ends_with('\n') {
        yaml.push('\n');
    }

    Ok(format!("---\n{yaml}---\n{}", note.content))
}

fn parse_rfc3339_or_fallback(
    value: Option<&serde_yaml::Value>,
    fallback: DateTime<Utc>,
) -> DateTime<Utc> {
    value
        .and_then(|v| v.as_str())
        .and_then(|s| DateTime::parse_from_rfc3339(s).ok())
        .map(|dt| dt.with_timezone(&Utc))
        .unwrap_or(fallback)
}

/// Parse a persisted `.md` file into a `Note`.
pub fn parse_note_markdown(path: &Path, raw: &str) -> Result<Note, String> {
    let (yaml_opt, body) = split_yaml_frontmatter(raw);
    let mapping = match yaml_opt {
        Some(yaml_str) if !yaml_str.trim().is_empty() => {
            match serde_yaml::from_str::<serde_yaml::Value>(yaml_str) {
                Ok(serde_yaml::Value::Mapping(map)) => map,
                Ok(_) => serde_yaml::Mapping::new(),
                Err(e) => return Err(format!("parse note frontmatter {}: {e}", path.display())),
            }
        }
        _ => serde_yaml::Mapping::new(),
    };

    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("untitled");

    let id = mapping
        .get(serde_yaml::Value::String("id".to_string()))
        .and_then(|v| v.as_str())
        .and_then(|s| Uuid::parse_str(s).ok())
        .or_else(|| Uuid::parse_str(stem).ok())
        .unwrap_or_else(Uuid::new_v4);

    let title = mapping
        .get(serde_yaml::Value::String("title".to_string()))
        .and_then(|v| v.as_str())
        .map(ToString::to_string)
        .unwrap_or_else(|| stem.to_string());

    let fallback_ts = fs::metadata(path)
        .ok()
        .and_then(|m| m.modified().ok())
        .map(DateTime::<Utc>::from)
        .unwrap_or_else(Utc::now);

    let created_at = parse_rfc3339_or_fallback(
        mapping.get(serde_yaml::Value::String("created_at".to_string())),
        fallback_ts,
    );
    let updated_at = parse_rfc3339_or_fallback(
        mapping.get(serde_yaml::Value::String("updated_at".to_string())),
        created_at,
    );

    let mut frontmatter = serde_json::Map::new();
    for (k, v) in mapping {
        if let Some(key_str) = k.as_str() {
            if RESERVED_NOTE_KEYS.contains(&key_str) {
                continue;
            }
            let json_val =
                serde_json::to_value(v).map_err(|e| format!("convert frontmatter: {e}"))?;
            frontmatter.insert(key_str.to_string(), json_val);
        }
    }

    Ok(Note {
        id,
        title,
        content: body.to_string(),
        frontmatter: serde_json::Value::Object(frontmatter),
        created_at,
        updated_at,
        file_path: Some(path.to_string_lossy().to_string()),
    })
}

/// Persist a `Note` as `.md` with YAML frontmatter and update its `file_path`.
pub fn save_note(app_data_dir: &Path, note: &mut Note) -> Result<PathBuf, String> {
    let path = note_path(app_data_dir, note.id);
    note.file_path = Some(path.to_string_lossy().to_string());
    let markdown = serialize_note_markdown(note)?;
    write_atomic(&path, markdown.as_bytes())?;
    Ok(path)
}

/// Load all persisted `.md` notes from `notes_dir(app_data_dir)`.
pub fn load_all_notes(app_data_dir: &Path) -> Result<Vec<Note>, String> {
    let dir = notes_dir(app_data_dir);
    if !dir.exists() {
        return Ok(Vec::new());
    }

    let mut entries: Vec<PathBuf> = fs::read_dir(&dir)
        .map_err(|e| format!("read notes dir: {e}"))?
        .filter_map(|e| e.ok().map(|entry| entry.path()))
        .filter(|p| p.extension().and_then(|ext| ext.to_str()) == Some("md"))
        .collect();
    entries.sort();

    let mut notes = Vec::with_capacity(entries.len());
    for path in entries {
        let raw =
            fs::read_to_string(&path).map_err(|e| format!("read note {}: {e}", path.display()))?;
        notes.push(parse_note_markdown(&path, &raw)?);
    }

    Ok(notes)
}

/// Migrate a `GridLayoutSidecar` in place to `GRID_LAYOUT_SCHEMA_VERSION`.
pub fn migrate_sidecar(sidecar: &mut GridLayoutSidecar) {
    let from = sidecar.schema_version;
    if from >= GRID_LAYOUT_SCHEMA_VERSION {
        return;
    }

    // Version 0 -> 1: stamp current schema version while preserving layouts.
    sidecar.schema_version = GRID_LAYOUT_SCHEMA_VERSION;
    tracing::info!(
        "migrated grid layout sidecar for {} from schema {from} to {}",
        sidecar.note_id,
        GRID_LAYOUT_SCHEMA_VERSION
    );
}

/// Write a `GridLayoutSidecar` atomically, stamping `GRID_LAYOUT_SCHEMA_VERSION`.
pub fn write_sidecar(dir: &Path, sidecar: &GridLayoutSidecar) -> Result<(), String> {
    let path = sidecar_path(dir, sidecar.note_id);
    let mut out = sidecar.clone();
    out.schema_version = GRID_LAYOUT_SCHEMA_VERSION;
    let json = serde_json::to_string_pretty(&out).map_err(|e| format!("serialize sidecar: {e}"))?;
    write_atomic(&path, json.as_bytes())
}

/// Read and migrate a `GridLayoutSidecar` from `dir`.
pub fn read_sidecar(dir: &Path, note_id: Uuid) -> Result<Option<GridLayoutSidecar>, String> {
    let path = sidecar_path(dir, note_id);
    match fs::read_to_string(&path) {
        Ok(content) => {
            let mut sidecar: GridLayoutSidecar =
                serde_json::from_str(&content).map_err(|e| format!("parse sidecar: {e}"))?;
            migrate_sidecar(&mut sidecar);
            Ok(Some(sidecar))
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("read sidecar: {e}")),
    }
}

/// Reconstruct `Widget`s from persisted sidecars for loaded notes.
pub fn load_widgets_from_sidecars(
    app_data_dir: &Path,
    note_ids: &HashSet<Uuid>,
) -> Result<Vec<Widget>, String> {
    let dir = grids_dir(app_data_dir);
    if !dir.exists() {
        return Ok(Vec::new());
    }

    let mut widgets_by_id: HashMap<Uuid, Widget> = HashMap::new();
    let mut paths: Vec<PathBuf> = fs::read_dir(&dir)
        .map_err(|e| format!("read grids dir: {e}"))?
        .filter_map(|e| e.ok().map(|entry| entry.path()))
        .filter(|p| p.extension().and_then(|ext| ext.to_str()) == Some("json"))
        .collect();
    paths.sort();

    for path in paths {
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
            continue;
        };
        let Ok(note_id) = Uuid::parse_str(stem) else {
            continue;
        };
        if !note_ids.contains(&note_id) {
            continue;
        }
        let Some(sidecar) = read_sidecar(&dir, note_id)? else {
            continue;
        };
        if !note_ids.contains(&sidecar.note_id) {
            continue;
        }

        for (breakpoint, coords_list) in sidecar.layouts {
            for wc in coords_list {
                let entry = widgets_by_id.entry(wc.widget_id).or_insert_with(|| Widget {
                    id: wc.widget_id,
                    note_id: sidecar.note_id,
                    widget_type: wc.widget_type.clone(),
                    coordinates: HashMap::<String, GridCoordinates>::new(),
                    fragment_id: wc.fragment_id.clone(),
                    created_at: sidecar.updated_at,
                    updated_at: sidecar.updated_at,
                });
                entry.coordinates.insert(breakpoint.clone(), wc.coordinates);
            }
        }
    }

    Ok(widgets_by_id.into_values().collect())
}

fn remove_if_exists(path: &Path) -> Result<bool, String> {
    match fs::remove_file(path) {
        Ok(()) => Ok(true),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(e) => Err(format!("remove file {}: {e}", path.display())),
    }
}

/// Remove a note's `.md` file and associated `GridLayoutSidecar` `.json` file.
/// Returns the paths that existed and were removed.
pub fn delete_note_files(
    app_data_dir: &Path,
    note_id: Uuid,
    file_path: Option<&str>,
) -> Result<Vec<PathBuf>, String> {
    let mut removed = Vec::new();

    let canonical_note = note_path(app_data_dir, note_id);
    if remove_if_exists(&canonical_note)? {
        removed.push(canonical_note.clone());
    }

    if let Some(fp) = file_path {
        let candidate = PathBuf::from(fp);
        if candidate != canonical_note
            && candidate.starts_with(app_data_dir)
            && remove_if_exists(&candidate)?
        {
            removed.push(candidate);
        }
    }

    let sidecar = sidecar_path(&grids_dir(app_data_dir), note_id);
    if remove_if_exists(&sidecar)? {
        removed.push(sidecar);
    }

    Ok(removed)
}

fn git_config_present(repo_root: &Path, git_binary: &str, key: &str) -> bool {
    Command::new(git_binary)
        .arg("-C")
        .arg(repo_root)
        .args(["config", "--get", key])
        .output()
        .map(|out| out.status.success() && !out.stdout.is_empty())
        .unwrap_or(false)
}

/// Record a git commit for `paths` inside `repo_root` when git is available
/// and `repo_root` is an initialized repository. Never fails on missing git or
/// uninitialized directories.
pub fn try_commit_changes(repo_root: &Path, paths: &[&Path], message: &str) {
    try_commit_changes_with_binary(repo_root, paths, message, "git");
}

/// Variant of `try_commit_changes` allowing callers/tests to specify the git executable.
pub fn try_commit_changes_with_binary(
    repo_root: &Path,
    paths: &[&Path],
    message: &str,
    git_binary: &str,
) {
    if paths.is_empty() || !repo_root.join(".git").exists() {
        return;
    }

    let inside_worktree = Command::new(git_binary)
        .arg("-C")
        .arg(repo_root)
        .args(["rev-parse", "--is-inside-work-tree"])
        .output()
        .map(|out| out.status.success())
        .unwrap_or(false);

    if !inside_worktree {
        return;
    }

    let mut add_cmd = Command::new(git_binary);
    add_cmd.arg("-C").arg(repo_root).args(["add", "-A", "--"]);
    for path in paths {
        let arg_path = path.strip_prefix(repo_root).unwrap_or(path);
        add_cmd.arg(arg_path);
    }

    match add_cmd.output() {
        Ok(out) if out.status.success() => {}
        Ok(out) => {
            tracing::warn!(
                "git add skipped: {}",
                String::from_utf8_lossy(&out.stderr).trim()
            );
            return;
        }
        Err(e) => {
            tracing::debug!("git binary unavailable ({git_binary}): {e}");
            return;
        }
    }

    let has_staged_changes = Command::new(git_binary)
        .arg("-C")
        .arg(repo_root)
        .args(["diff", "--cached", "--quiet"])
        .status()
        .map(|s| !s.success())
        .unwrap_or(false);

    if !has_staged_changes {
        return;
    }

    let mut commit_cmd = Command::new(git_binary);
    commit_cmd.arg("-C").arg(repo_root);
    if !git_config_present(repo_root, git_binary, "user.name") {
        commit_cmd.args(["-c", "user.name=KenarNevis"]);
    }
    if !git_config_present(repo_root, git_binary, "user.email") {
        commit_cmd.args(["-c", "user.email=kenarnevis@local"]);
    }
    commit_cmd.args(["commit", "-m", message, "--quiet"]);

    if let Err(e) = commit_cmd.output() {
        tracing::warn!("git commit failed: {e}");
    }
}
