use kenar_nevis_lib::font::{
    FontFallbackResponse, FontInfo, FontStyle, MeasureTextResponse, ShapeTextResponse,
    TextDirection, TextScript,
};
use kenar_nevis_lib::models::ipc::*;
use kenar_nevis_lib::models::localization::{
    CalendarSystem, Locale, LocaleSettings, NumeralSystem,
};
use kenar_nevis_lib::{
    DATA_DIR_ENV_VAR, apply_data_dir_override, configure_builder, resolve_data_dir_override,
};
use serde::de::DeserializeOwned;
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use tauri::test::{INVOKE_KEY, MockRuntime, mock_builder, mock_context, noop_assets};
use tauri::{App, Listener, Manager, WebviewWindow, WebviewWindowBuilder};
use uuid::Uuid;

struct TempDirGuard {
    path: PathBuf,
}

impl TempDirGuard {
    fn new(prefix: &str) -> Self {
        let path = std::env::temp_dir().join(format!("{prefix}-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&path).expect("create isolated temp app_data_dir");
        Self { path }
    }
}

impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.path);
    }
}

struct TestBridge {
    app: App<MockRuntime>,
    webview: WebviewWindow<MockRuntime>,
}

impl TestBridge {
    fn from_override(data_dir: Option<PathBuf>) -> Self {
        let mut context: tauri::Context<MockRuntime> = mock_context(noop_assets());
        context.config_mut().identifier = "com.hsforhermes.kenarnevis.test".into();
        apply_data_dir_override(&mut context, data_dir);

        let mut app = configure_builder(mock_builder())
            .build(context)
            .expect("build headless MockRuntime app");
        #[allow(deprecated)]
        app.run_iteration(|_, _| {});
        let webview = WebviewWindowBuilder::new(&app, "main", Default::default())
            .build()
            .expect("build headless mock webview");

        Self { app, webview }
    }

    fn new(data_dir: &Path) -> Self {
        Self::from_override(Some(data_dir.to_path_buf()))
    }

    fn data_dir(&self) -> PathBuf {
        self.app
            .path()
            .app_data_dir()
            .expect("resolve mock app_data_dir")
    }

    fn capture_events(&self, event_name: &str) -> Arc<Mutex<Vec<Value>>> {
        let log = Arc::new(Mutex::new(Vec::new()));
        let log_clone = Arc::clone(&log);
        self.app.listen(event_name, move |event| {
            if let Ok(val) = serde_json::from_str::<Value>(event.payload()) {
                log_clone.lock().unwrap().push(val);
            }
        });
        log
    }

    fn invoke<T: DeserializeOwned>(&self, cmd: &str, args: Value) -> Result<T, String> {
        let url = if cfg!(any(windows, target_os = "android")) {
            "http://tauri.localhost"
        } else {
            "tauri://localhost"
        };

        let response = tauri::test::get_ipc_response(
            &self.webview,
            tauri::webview::InvokeRequest {
                cmd: cmd.into(),
                callback: tauri::ipc::CallbackFn(0),
                error: tauri::ipc::CallbackFn(1),
                url: url.parse().unwrap(),
                body: tauri::ipc::InvokeBody::Json(args),
                headers: Default::default(),
                invoke_key: INVOKE_KEY.to_string(),
            },
        );

        match response {
            Ok(body) => body
                .deserialize::<T>()
                .map_err(|e| format!("deserialize response for {cmd}: {e}")),
            Err(err_val) => Err(err_val
                .as_str()
                .map(ToString::to_string)
                .unwrap_or_else(|| err_val.to_string())),
        }
    }
}

fn create_test_note(bridge: &TestBridge, title: &str, content: &str) -> Note {
    bridge
        .invoke(
            "create_note",
            json!({
                "request": {
                    "title": title,
                    "content": content,
                    "frontmatter": { "tags": ["persian", "bento"] }
                }
            }),
        )
        .expect("create_note should succeed")
}

fn add_test_widget(
    bridge: &TestBridge,
    note_id: Uuid,
    breakpoint: &str,
    coords: GridCoordinates,
) -> Widget {
    bridge
        .invoke(
            "add_widget",
            json!({
                "request": {
                    "note_id": note_id,
                    "widget_type": "note",
                    "breakpoint": breakpoint,
                    "coordinates": coords,
                    "fragment_id": null
                }
            }),
        )
        .expect("add_widget should succeed")
}

// ===== Headless TauriBridge Seam =====

#[test]
fn test_tauri_bridge_headless_isolated_app_data_dir() {
    let dir = TempDirGuard::new("kenar-bridge-smoke");
    let bridge = TestBridge::new(&dir.path);

    let settings: AppSettings = bridge
        .invoke("get_settings", json!({}))
        .expect("get_settings should succeed headlessly");
    assert_eq!(settings.schema_version, APP_SETTINGS_SCHEMA_VERSION);
    assert_eq!(
        bridge.data_dir().canonicalize().unwrap(),
        dir.path.canonicalize().unwrap()
    );
}

// ===== Note CRUD & PersistenceLayer =====

#[test]
fn test_note_create_writes_markdown_with_frontmatter_and_is_retrievable() {
    let dir = TempDirGuard::new("kenar-note-create");
    let bridge = TestBridge::new(&dir.path);
    let created_events = bridge.capture_events("note_created");

    let created = create_test_note(&bridge, "یادداشت اول", "# سلام\n\nمتن نمونه");
    assert_eq!(created_events.lock().unwrap().len(), 1);

    let md_path = PathBuf::from(created.file_path.as_ref().expect("persisted file_path"));
    assert!(md_path.exists());
    assert!(md_path.starts_with(&dir.path));
    let raw_md = std::fs::read_to_string(&md_path).unwrap();
    assert!(raw_md.starts_with("---\n"));

    let fetched: Option<Note> = bridge
        .invoke("get_note", json!({ "id": created.id }))
        .unwrap();
    assert_eq!(fetched.as_ref().map(|n| n.id), Some(created.id));

    let listed: Vec<Note> = bridge.invoke("list_notes", json!({})).unwrap();
    assert_eq!(listed.len(), 1);
}

#[test]
fn test_note_update_persists_across_app_state_reload() {
    let dir = TempDirGuard::new("kenar-note-reload");
    let bridge = TestBridge::new(&dir.path);
    let updated_events = bridge.capture_events("note_updated");

    let created = create_test_note(&bridge, "Draft", "Initial");
    let updated: Note = bridge
        .invoke(
            "update_note",
            json!({
                "request": {
                    "id": created.id,
                    "title": "عنوان جدید",
                    "content": "---\nembedded: true\n---\n# بدنه",
                    "frontmatter": { "tags": ["updated"] }
                }
            }),
        )
        .expect("update_note should succeed");
    assert_eq!(updated_events.lock().unwrap().len(), 1);
    drop(bridge);

    let reloaded_bridge = TestBridge::new(&dir.path);
    let reloaded: Note = reloaded_bridge
        .invoke::<Option<Note>>("get_note", json!({ "id": created.id }))
        .unwrap()
        .expect("persisted note must reload on startup");

    assert_eq!(reloaded.id, created.id);
    assert_eq!(reloaded.title, "عنوان جدید");
    assert_eq!(reloaded.content, "---\nembedded: true\n---\n# بدنه");
    assert_eq!(reloaded.frontmatter, json!({ "tags": ["updated"] }));
    assert_eq!(reloaded.created_at, created.created_at);
    assert_eq!(reloaded.updated_at, updated.updated_at);
}

#[test]
fn test_note_delete_cascades_to_widgets_markdown_and_sidecar() {
    let dir = TempDirGuard::new("kenar-delete-cascade");
    let bridge = TestBridge::new(&dir.path);
    let deleted_events = bridge.capture_events("note_deleted");

    let note = create_test_note(&bridge, "Temp Note", "Body");
    let w1 = add_test_widget(
        &bridge,
        note.id,
        "desktop",
        GridCoordinates::new(1, 1, 2, 4),
    );
    let _: GridLayoutSidecar = bridge
        .invoke(
            "save_grid_layout",
            json!({
                "request": {
                    "note_id": note.id,
                    "breakpoint": "desktop",
                    "widgets": [{
                        "widget_id": w1.id,
                        "widget_type": "note",
                        "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 4 },
                        "fragment_id": null
                    }]
                }
            }),
        )
        .unwrap();

    let md_path = PathBuf::from(note.file_path.unwrap());
    let sidecar_path = dir.path.join("grids").join(format!("{}.json", note.id));
    assert!(md_path.exists());
    assert!(sidecar_path.exists());

    let _: () = bridge
        .invoke("delete_note", json!({ "request": { "id": note.id } }))
        .expect("delete_note should succeed");

    assert_eq!(deleted_events.lock().unwrap().len(), 1);
    assert!(!md_path.exists());
    assert!(!sidecar_path.exists());
    assert!(
        bridge
            .invoke::<Option<Note>>("get_note", json!({ "id": note.id }))
            .unwrap()
            .is_none()
    );
    assert!(
        bridge
            .invoke::<Vec<Widget>>("list_widgets", json!({}))
            .unwrap()
            .is_empty()
    );

    drop(bridge);
    let reloaded = TestBridge::new(&dir.path);
    assert!(
        reloaded
            .invoke::<Vec<Note>>("list_notes", json!({}))
            .unwrap()
            .is_empty()
    );
    assert!(
        reloaded
            .invoke::<Vec<Widget>>("list_widgets", json!({}))
            .unwrap()
            .is_empty()
    );
}

#[test]
fn test_persistence_succeeds_without_git_repo() {
    let dir = TempDirGuard::new("kenar-git-uninit");
    let bridge = TestBridge::new(&dir.path);

    let note = create_test_note(&bridge, "No Git", "Works");
    assert!(!dir.path.join(".git").exists());
    assert!(
        bridge
            .invoke::<Option<Note>>("get_note", json!({ "id": note.id }))
            .unwrap()
            .is_some()
    );
}

#[test]
fn test_persistence_records_git_commits_when_initialized() {
    let dir = TempDirGuard::new("kenar-git-init");
    let init_status = std::process::Command::new("git")
        .args(["init", "--quiet"])
        .current_dir(&dir.path)
        .status()
        .expect("git init");
    assert!(init_status.success());

    let bridge = TestBridge::new(&dir.path);
    let note = create_test_note(&bridge, "Git Note", "v1");
    let _: Note = bridge
        .invoke(
            "update_note",
            json!({
                "request": { "id": note.id, "title": "Git Note v2", "content": "v2", "frontmatter": null }
            }),
        )
        .unwrap();
    let _: () = bridge
        .invoke("delete_note", json!({ "request": { "id": note.id } }))
        .unwrap();

    let log_output = std::process::Command::new("git")
        .args(["log", "--oneline"])
        .current_dir(&dir.path)
        .output()
        .expect("git log");
    assert!(log_output.status.success());
    let commits: Vec<&str> = std::str::from_utf8(&log_output.stdout)
        .unwrap()
        .lines()
        .collect();
    assert!(commits.len() >= 3, "expected >= 3 commits, got {commits:?}");
}

#[test]
fn test_persistence_git_integration_ignores_unavailable_git_binary() {
    let dir = TempDirGuard::new("kenar-git-missing-bin");
    assert!(
        std::process::Command::new("git")
            .args(["init", "--quiet"])
            .current_dir(&dir.path)
            .status()
            .unwrap()
            .success()
    );
    let sentinel = dir.path.join("notes").join("manual.md");
    std::fs::create_dir_all(sentinel.parent().unwrap()).unwrap();
    std::fs::write(&sentinel, "hello").unwrap();

    kenar_nevis_lib::persistence::try_commit_changes_with_binary(
        &dir.path,
        &[sentinel.as_path()],
        "should not fail",
        "nonexistent-git-binary-kenarnevis",
    );
}

// ===== BentoGrid & Sidecar =====

#[test]
fn test_widget_add_rejects_missing_note() {
    let dir = TempDirGuard::new("kenar-widget-missing-note");
    let bridge = TestBridge::new(&dir.path);

    let err = bridge
        .invoke::<Widget>(
            "add_widget",
            json!({
                "request": {
                    "note_id": Uuid::new_v4(),
                    "widget_type": "note",
                    "breakpoint": "desktop",
                    "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 4 },
                    "fragment_id": null
                }
            }),
        )
        .unwrap_err();
    assert!(err.contains("Note not found"), "unexpected err: {err}");
}

#[test]
fn test_widget_validation_rejects_zero_based_and_out_of_bounds_coordinates() {
    let dir = TempDirGuard::new("kenar-widget-bounds");
    let bridge = TestBridge::new(&dir.path);
    let note = create_test_note(&bridge, "Bounds", "");

    for invalid_coords in [
        json!({ "row_start": 0, "col_start": 1, "row_span": 2, "col_span": 2 }),
        json!({ "row_start": 1, "col_start": 0, "row_span": 2, "col_span": 2 }),
        json!({ "row_start": 1, "col_start": 1, "row_span": 0, "col_span": 2 }),
        json!({ "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 0 }),
    ] {
        let err = bridge
            .invoke::<Widget>(
                "add_widget",
                json!({
                    "request": {
                        "note_id": note.id,
                        "widget_type": "note",
                        "breakpoint": "desktop",
                        "coordinates": invalid_coords,
                        "fragment_id": null
                    }
                }),
            )
            .unwrap_err();
        assert!(err.contains("1-based"), "expected 1-based error: {err}");
    }

    // Mobile has 4 columns even when current_breakpoint is desktop (12 columns).
    let overflow = bridge
        .invoke::<Widget>(
            "add_widget",
            json!({
                "request": {
                    "note_id": note.id,
                    "widget_type": "note",
                    "breakpoint": "mobile",
                    "coordinates": { "row_start": 1, "col_start": 3, "row_span": 2, "col_span": 4 },
                    "fragment_id": null
                }
            }),
        )
        .unwrap_err();
    assert!(overflow.contains("exceeds grid columns"));
}

#[test]
fn test_widget_mutations_move_resize_remove_and_collision_guard() {
    let dir = TempDirGuard::new("kenar-widget-mutations");
    let bridge = TestBridge::new(&dir.path);
    let moved_events = bridge.capture_events("widget_moved");
    let resized_events = bridge.capture_events("widget_resized");
    let removed_events = bridge.capture_events("widget_removed");

    let note = create_test_note(&bridge, "Widgets", "");
    let w1 = add_test_widget(
        &bridge,
        note.id,
        "desktop",
        GridCoordinates::new(1, 1, 2, 4),
    );
    let w2 = add_test_widget(
        &bridge,
        note.id,
        "desktop",
        GridCoordinates::new(1, 5, 2, 4),
    );

    let move_overlap = bridge
        .invoke::<Widget>(
            "move_widget",
            json!({
                "request": {
                    "widget_id": w2.id,
                    "breakpoint": "desktop",
                    "coordinates": { "row_start": 1, "col_start": 2, "row_span": 2, "col_span": 2 }
                }
            }),
        )
        .unwrap_err();
    assert!(move_overlap.contains("overlaps"));

    let moved: Widget = bridge
        .invoke(
            "move_widget",
            json!({
                "request": {
                    "widget_id": w2.id,
                    "breakpoint": "desktop",
                    "coordinates": { "row_start": 3, "col_start": 1, "row_span": 2, "col_span": 4 }
                }
            }),
        )
        .unwrap();
    assert_eq!(
        moved.get_coordinates("desktop").unwrap(),
        &GridCoordinates::new(3, 1, 2, 4)
    );
    assert_eq!(moved_events.lock().unwrap().len(), 1);

    let resized: Widget = bridge
        .invoke(
            "resize_widget",
            json!({
                "request": {
                    "widget_id": w2.id,
                    "breakpoint": "desktop",
                    "coordinates": { "row_start": 3, "col_start": 1, "row_span": 3, "col_span": 8 }
                }
            }),
        )
        .unwrap();
    assert_eq!(
        resized.get_coordinates("desktop").unwrap(),
        &GridCoordinates::new(3, 1, 3, 8)
    );
    assert_eq!(resized_events.lock().unwrap().len(), 1);

    let layout: GridLayout = bridge.invoke("get_grid_layout", json!({})).unwrap();
    assert_eq!(layout.widgets.len(), 2);

    let _: () = bridge
        .invoke(
            "remove_widget",
            json!({ "request": { "widget_id": w2.id } }),
        )
        .unwrap();
    assert_eq!(removed_events.lock().unwrap().len(), 1);

    let remaining: Vec<Widget> = bridge.invoke("list_widgets", json!({})).unwrap();
    assert_eq!(remaining.len(), 1);
    assert_eq!(remaining[0].id, w1.id);
}

#[test]
fn test_recalculate_grid_reflows_across_all_breakpoints_and_syncs_settings() {
    let dir = TempDirGuard::new("kenar-grid-recalc");
    let bridge = TestBridge::new(&dir.path);
    let note = create_test_note(&bridge, "Recalc Note", "");

    let _: Breakpoint = bridge
        .invoke(
            "set_breakpoint",
            json!({ "breakpoint": Breakpoint::from_width(1440) }),
        )
        .unwrap();

    for (col_start, col_span) in [(1, 6), (7, 6), (13, 4)] {
        add_test_widget(
            &bridge,
            note.id,
            "wide",
            GridCoordinates::new(1, col_start, 2, col_span),
        );
    }

    for (from_bp, to_bp, expected_cols) in [
        ("wide", "desktop", 12),
        ("desktop", "tablet", 8),
        ("tablet", "mobile", 4),
    ] {
        let layout: GridLayout = bridge
            .invoke(
                "recalculate_grid",
                json!({
                    "request": {
                        "note_id": note.id,
                        "from_breakpoint": from_bp,
                        "to_breakpoint": to_bp
                    }
                }),
            )
            .unwrap();

        assert_eq!(layout.breakpoint.name, to_bp);
        assert_eq!(layout.breakpoint.column_count, expected_cols);
        assert_eq!(layout.widgets.len(), 3);

        let coords_list: Vec<&GridCoordinates> = layout
            .widgets
            .iter()
            .map(|w| w.get_coordinates(to_bp).expect("target breakpoint coords"))
            .collect();
        for c in &coords_list {
            assert!(c.row_start >= 1 && c.col_start >= 1);
            assert!(c.col_start + c.col_span <= expected_cols + 1);
        }
        for i in 0..coords_list.len() {
            for j in (i + 1)..coords_list.len() {
                assert!(!coords_list[i].overlaps(coords_list[j]));
            }
        }
    }

    let settings: AppSettings = bridge.invoke("get_settings", json!({})).unwrap();
    assert_eq!(settings.current_breakpoint.name, "mobile");

    drop(bridge);
    let reloaded = TestBridge::new(&dir.path);
    let reloaded_bp: Breakpoint = reloaded
        .invoke("get_current_breakpoint", json!({}))
        .unwrap();
    assert_eq!(reloaded_bp.name, "mobile");
}

#[test]
fn test_sidecar_preserves_multiple_breakpoints_across_saves() {
    let dir = TempDirGuard::new("kenar-sidecar-multi");
    let bridge = TestBridge::new(&dir.path);
    let layout_events = bridge.capture_events("grid_layout_changed");
    let note = create_test_note(&bridge, "Sidecar Note", "");
    let wid = Uuid::new_v4();

    let _: GridLayoutSidecar = bridge
        .invoke(
            "save_grid_layout",
            json!({
                "request": {
                    "note_id": note.id,
                    "breakpoint": "desktop",
                    "widgets": [{
                        "widget_id": wid,
                        "widget_type": "note",
                        "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 6 },
                        "fragment_id": null
                    }]
                }
            }),
        )
        .unwrap();

    let _: GridLayoutSidecar = bridge
        .invoke(
            "save_grid_layout",
            json!({
                "request": {
                    "note_id": note.id,
                    "breakpoint": "mobile",
                    "widgets": [{
                        "widget_id": wid,
                        "widget_type": "note",
                        "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 4 },
                        "fragment_id": null
                    }]
                }
            }),
        )
        .unwrap();

    let loaded_desktop: Option<Vec<WidgetCoordinates>> = bridge
        .invoke(
            "load_grid_layout",
            json!({ "request": { "note_id": note.id, "breakpoint": "desktop" } }),
        )
        .unwrap();
    let loaded_mobile: Option<Vec<WidgetCoordinates>> = bridge
        .invoke(
            "load_grid_layout",
            json!({ "request": { "note_id": note.id, "breakpoint": "mobile" } }),
        )
        .unwrap();

    assert_eq!(
        loaded_desktop.unwrap()[0].coordinates,
        GridCoordinates::new(1, 1, 2, 6)
    );
    assert_eq!(
        loaded_mobile.unwrap()[0].coordinates,
        GridCoordinates::new(1, 1, 2, 4)
    );
    assert_eq!(layout_events.lock().unwrap().len(), 2);
}

#[test]
fn test_sidecar_migrates_v0_schema_on_read() {
    let dir = TempDirGuard::new("kenar-sidecar-migrate");
    let bridge = TestBridge::new(&dir.path);

    let legacy_note_id = Uuid::new_v4();
    let legacy_wid = Uuid::new_v4();
    let grids_dir = dir.path.join("grids");
    std::fs::create_dir_all(&grids_dir).unwrap();
    let legacy_json = json!({
        "note_id": legacy_note_id,
        "layouts": {
            "tablet": [{
                "widget_id": legacy_wid,
                "widget_type": "embed",
                "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 4 },
                "fragment_id": null
            }]
        },
        "updated_at": "2026-01-01T00:00:00Z"
    });
    std::fs::write(
        grids_dir.join(format!("{legacy_note_id}.json")),
        serde_json::to_string_pretty(&legacy_json).unwrap(),
    )
    .unwrap();

    let migrated = kenar_nevis_lib::persistence::read_sidecar(&grids_dir, legacy_note_id)
        .unwrap()
        .expect("legacy sidecar must load");
    assert_eq!(migrated.schema_version, GRID_LAYOUT_SCHEMA_VERSION);

    let loaded_tablet: Option<Vec<WidgetCoordinates>> = bridge
        .invoke(
            "load_grid_layout",
            json!({ "request": { "note_id": legacy_note_id, "breakpoint": "tablet" } }),
        )
        .unwrap();
    assert_eq!(loaded_tablet.unwrap()[0].widget_id, legacy_wid);
}

// ===== RTLTextEngine & FontFallbackChain =====

#[test]
fn test_list_fonts_includes_bundled_fonts() {
    let dir = TempDirGuard::new("kenar-list-fonts");
    let bridge = TestBridge::new(&dir.path);

    let fonts: Vec<FontInfo> = bridge.invoke("list_fonts", json!({})).unwrap();
    let families: Vec<&str> = fonts.iter().map(|f| f.family.as_str()).collect();
    assert!(families.contains(&"Vazirmatn"));
    assert!(families.contains(&"Noto Nastaliq Urdu"));
    assert!(families.contains(&"Noto Sans"));
}

#[test]
fn test_shape_text_shapes_persian_ligatures_and_reverses_rtl_clusters() {
    let dir = TempDirGuard::new("kenar-rtl-shaping");
    let bridge = TestBridge::new(&dir.path);

    let shaped: ShapeTextResponse = bridge
        .invoke(
            "shape_text",
            json!({
                "request": {
                    "text": "سلام",
                    "font_family": "Vazirmatn",
                    "font_size": 16.0,
                    "font_weight": 700,
                    "font_style": FontStyle::Normal,
                    "fallback_families": [],
                    "rtl_override": true,
                    "language": "fa"
                }
            }),
        )
        .expect("shape_text on Persian text should succeed");

    assert_eq!(shaped.runs.len(), 1);
    let run = &shaped.runs[0];
    assert_eq!(run.direction, TextDirection::Rtl);
    assert_eq!(run.script, TextScript::Arabic);
    assert_eq!(run.font_family, "Vazirmatn");
    assert_eq!(run.text_range, (0, "سلام".len()));
    assert!(run.glyphs.len() < "سلام".chars().count());
    assert!(run.glyphs.first().unwrap().cluster > run.glyphs.last().unwrap().cluster);
    assert!(shaped.bounds.width > 0.0);
    assert!(shaped.bounds.ascender > 0.0);
    assert!(shaped.bounds.descender < 0.0);
}

#[test]
fn test_shape_text_splits_mixed_bidi_runs_via_uba() {
    let dir = TempDirGuard::new("kenar-mixed-bidi");
    let bridge = TestBridge::new(&dir.path);

    let mixed = "سلام Hello دنیا";
    let shaped: ShapeTextResponse = bridge
        .invoke(
            "shape_text",
            json!({
                "request": {
                    "text": mixed,
                    "font_family": "Vazirmatn",
                    "font_size": 18.0,
                    "font_weight": 400,
                    "font_style": FontStyle::Normal,
                    "fallback_families": ["Noto Sans"],
                    "rtl_override": true,
                    "language": null
                }
            }),
        )
        .unwrap();

    assert_eq!(shaped.runs.len(), 3);
    assert_eq!(shaped.runs[0].direction, TextDirection::Rtl);
    assert_eq!(shaped.runs[1].direction, TextDirection::Ltr);
    assert_eq!(shaped.runs[2].direction, TextDirection::Rtl);

    let mut ranges: Vec<(usize, usize)> = shaped.runs.iter().map(|r| r.text_range).collect();
    ranges.sort_by_key(|r| r.0);
    assert_eq!(ranges[0].0, 0);
    assert_eq!(ranges.last().unwrap().1, mixed.len());
}

#[test]
fn test_measure_text_returns_proportional_bounds() {
    let dir = TempDirGuard::new("kenar-measure-text");
    let bridge = TestBridge::new(&dir.path);

    let short: MeasureTextResponse = bridge
        .invoke(
            "measure_text",
            json!({
                "request": {
                    "text": "سلام",
                    "font_family": "Vazirmatn",
                    "font_size": 18.0,
                    "font_weight": 400,
                    "font_style": FontStyle::Normal
                }
            }),
        )
        .unwrap();
    let longer: MeasureTextResponse = bridge
        .invoke(
            "measure_text",
            json!({
                "request": {
                    "text": "سلام Hello دنیا",
                    "font_family": "Vazirmatn",
                    "font_size": 18.0,
                    "font_weight": 400,
                    "font_style": FontStyle::Normal
                }
            }),
        )
        .unwrap();

    assert!(longer.width > short.width);
    assert!(longer.height > 0.0);
    assert!(longer.ascender > 0.0);
    assert!(longer.descender < 0.0);
}

#[test]
fn test_resolve_font_fallback_selects_script_compatible_fonts() {
    let dir = TempDirGuard::new("kenar-font-fallback");
    let bridge = TestBridge::new(&dir.path);

    let missing_primary: FontFallbackResponse = bridge
        .invoke(
            "resolve_font_fallback",
            json!({
                "request": {
                    "text": "سلام Hello",
                    "primary_font": "NonExistentFont",
                    "font_size": 16.0,
                    "font_weight": 400
                }
            }),
        )
        .unwrap();
    assert_eq!(missing_primary.runs[0].font_family, "Vazirmatn");
    assert_eq!(missing_primary.runs[1].font_family, "Noto Sans");

    let nastaliq_mixed: FontFallbackResponse = bridge
        .invoke(
            "resolve_font_fallback",
            json!({
                "request": {
                    "text": "سلام Hello",
                    "primary_font": "Noto Nastaliq Urdu",
                    "font_size": 16.0,
                    "font_weight": 400
                }
            }),
        )
        .unwrap();
    assert_eq!(nastaliq_mixed.runs[0].font_family, "Noto Nastaliq Urdu");
    assert_eq!(nastaliq_mixed.runs[1].font_family, "Noto Sans");

    let latin_primary: FontFallbackResponse = bridge
        .invoke(
            "resolve_font_fallback",
            json!({
                "request": {
                    "text": "سلام Hello",
                    "primary_font": "Noto Sans",
                    "font_size": 16.0,
                    "font_weight": 400
                }
            }),
        )
        .unwrap();
    assert_eq!(latin_primary.runs[0].font_family, "Vazirmatn");
    assert_eq!(latin_primary.runs[1].font_family, "Noto Sans");
}

// ===== MarkdownDocument Parsing =====

#[test]
fn test_markdown_document_extracts_frontmatter_headings_blocks_and_gfm() {
    let dir = TempDirGuard::new("kenar-md-parse");
    let bridge = TestBridge::new(&dir.path);

    let markdown = r#"---
title: Test Document
tags:
  - rust
  - persian
rtl: true
---
# Main Heading

## Sub `code` Heading

### عنوان فارسی

Inline math $E = mc^2$ in text.

$$
\int_0^1 x^2 \, dx = \frac{1}{3}
$$

```mermaid
graph TD
  A[Start] --> B[End]
```

> [!NOTE]
> Note callout body

> [!TIP]
> Tip callout body

> [!IMPORTANT]
> Important callout body

> [!WARNING]
> Warning callout body

> [!CAUTION]
> Caution callout body

| Col A | Col B |
| ----- | ----- |
| 1     | 2     |

- [x] Completed task
- [ ] Open task

~~deprecated~~ and [Rust](https://www.rust-lang.org) and bare https://example.com plus ![diagram](img.png) and footnote[^1].

[^1]: Footnote definition text.
"#;

    let parsed: ParseMarkdownResponse = bridge
        .invoke(
            "parse_markdown",
            json!({
                "request": {
                    "content": markdown,
                    "extensions": ["tables", "footnotes", "strikethrough", "tasklist", "math"]
                }
            }),
        )
        .expect("parse_markdown should succeed");

    assert_eq!(parsed.frontmatter["title"], json!("Test Document"));
    assert_eq!(parsed.frontmatter["tags"], json!(["rust", "persian"]));
    assert!(!parsed.html.contains("title: Test Document"));

    assert_eq!(parsed.headings.len(), 3);
    assert_eq!(parsed.headings[1].text, "Sub code Heading");
    assert_eq!(parsed.headings[2].id, "عنوان-فارسی");

    assert_eq!(parsed.math_blocks.len(), 2);
    assert!(!parsed.math_blocks[0].display);
    assert!(parsed.math_blocks[1].display);

    assert_eq!(parsed.mermaid_blocks.len(), 1);
    assert!(parsed.mermaid_blocks[0].code.contains("graph TD"));

    assert_eq!(parsed.callout_blocks.len(), 5);
    assert_eq!(parsed.callout_blocks[0].kind, CalloutKind::Note);
    assert_eq!(parsed.callout_blocks[0].content, "Note callout body");
    assert_eq!(parsed.callout_blocks[4].kind, CalloutKind::Caution);

    assert!(parsed.html.contains("<table>"));
    assert!(parsed.html.contains("<del>deprecated</del>"));
    assert!(parsed.html.contains("checkbox"));
    assert!(parsed.html.contains("Footnote definition text."));
    assert!(parsed.html.contains("markdown-alert-note"));
    assert!(parsed.html.contains(r#"href="https://example.com""#));

    assert_eq!(parsed.ast_metadata.heading_count, 3);
    assert_eq!(parsed.ast_metadata.table_count, 1);
    assert_eq!(parsed.ast_metadata.image_count, 1);
    assert!(parsed.ast_metadata.link_count >= 1);
    assert!(parsed.ast_metadata.code_block_count >= 1);
}

#[test]
fn test_markdown_document_10k_words_completes_under_100ms() {
    let dir = TempDirGuard::new("kenar-md-perf");
    let bridge = TestBridge::new(&dir.path);

    let mut content =
        String::from("---\ntitle: Large Benchmark Note\n---\n\n# Performance Benchmark\n\n");
    let paragraph = "KenarNevis renders Persian متن فارسی and English markdown quickly with bento layout widgets. ";
    for i in 0..800 {
        if i % 100 == 0 {
            content.push_str(&format!("\n## Section {i}\n\n"));
        }
        content.push_str(paragraph);
        if i % 20 == 19 {
            content.push_str("\n\n");
        }
    }

    let start = std::time::Instant::now();
    let parsed: ParseMarkdownResponse = bridge
        .invoke(
            "parse_markdown",
            json!({
                "request": {
                    "content": content,
                    "extensions": ["tables", "footnotes", "strikethrough", "tasklist", "math"]
                }
            }),
        )
        .expect("10k-word parse_markdown should succeed");
    let elapsed = start.elapsed();

    assert!(parsed.ast_metadata.word_count >= 10_000);
    assert!(
        elapsed.as_millis() < 100,
        "10,000-word parse took {}ms (must be < 100ms)",
        elapsed.as_millis()
    );
}

// ===== PersianLocalization & AppSettings =====

#[test]
fn test_format_date_supports_jalali_and_numeral_systems() {
    let dir = TempDirGuard::new("kenar-jalali-date");
    let bridge = TestBridge::new(&dir.path);
    let ts_norooz_1403: i64 = 1_710_892_800; // 2024-03-20T00:00:00Z = 1403-01-01 Jalali

    let greg: FormatDateResponse = bridge
        .invoke(
            "format_date",
            json!({ "request": { "timestamp": ts_norooz_1403, "format": "short" } }),
        )
        .unwrap();
    assert_eq!(greg.formatted, "2024-03-20");

    let updated: LocaleSettingsResponse = bridge
        .invoke(
            "update_locale_settings",
            json!({
                "request": {
                    "settings": {
                        "locale": "fa",
                        "numeral_system": "arabic-indic",
                        "calendar_system": "jalali"
                    }
                }
            }),
        )
        .unwrap();
    assert_eq!(updated.calendar_system, CalendarSystem::Jalali);

    let jalali_short: FormatDateResponse = bridge
        .invoke(
            "format_date",
            json!({ "request": { "timestamp": ts_norooz_1403, "format": "short" } }),
        )
        .unwrap();
    assert_eq!(jalali_short.formatted, "۱۴۰۳-۰۱-۰۱");

    let jalali_long: FormatDateResponse = bridge
        .invoke(
            "format_date",
            json!({ "request": { "timestamp": ts_norooz_1403, "format": "long" } }),
        )
        .unwrap();
    assert!(jalali_long.formatted.contains("فروردین") && jalali_long.formatted.contains("۱۴۰۳"));

    let _: LocaleSettingsResponse = bridge
        .invoke(
            "update_locale_settings",
            json!({
                "request": {
                    "settings": {
                        "locale": "fa",
                        "numeral_system": "latin",
                        "calendar_system": "jalali"
                    }
                }
            }),
        )
        .unwrap();
    let jalali_latin: FormatDateResponse = bridge
        .invoke(
            "format_date",
            json!({ "request": { "timestamp": ts_norooz_1403, "format": "short" } }),
        )
        .unwrap();
    assert_eq!(jalali_latin.formatted, "1403-01-01");
}

#[test]
fn test_translate_looks_up_en_and_fa_fluent_messages() {
    let dir = TempDirGuard::new("kenar-fluent");
    let bridge = TestBridge::new(&dir.path);

    let en_title: TranslateResponse = bridge
        .invoke(
            "translate",
            json!({ "request": { "key": "app-title", "locale": "en", "args": null } }),
        )
        .unwrap();
    assert_eq!(en_title.value, "KenarNevis");

    let fa_title: TranslateResponse = bridge
        .invoke(
            "translate",
            json!({ "request": { "key": "app-title", "locale": "fa", "args": null } }),
        )
        .unwrap();
    assert_eq!(fa_title.value, "کنارنویس");

    let missing: TranslateResponse = bridge
        .invoke(
            "translate",
            json!({ "request": { "key": "nonexistent-key", "locale": "fa", "args": null } }),
        )
        .unwrap();
    assert_eq!(missing.value, "nonexistent-key");
}

#[test]
fn test_app_settings_save_reload_and_reset() {
    let dir = TempDirGuard::new("kenar-settings-save");
    let bridge = TestBridge::new(&dir.path);
    let font_events = bridge.capture_events("font_settings_changed");

    let custom_fonts = FontSettings {
        family: "Noto Nastaliq Urdu".to_string(),
        fallback_family: "Noto Sans".to_string(),
        size: 20.0,
        weight: 600,
        line_height: 1.8,
        letter_spacing: 0.5,
        rtl_override: false,
    };
    let saved: FontSettings = bridge
        .invoke(
            "update_font_settings",
            json!({ "request": { "settings": custom_fonts } }),
        )
        .unwrap();
    assert_eq!(saved, custom_fonts);
    assert_eq!(font_events.lock().unwrap().len(), 1);
    drop(bridge);

    let reloaded = TestBridge::new(&dir.path);
    assert_eq!(
        reloaded
            .invoke::<FontSettings>("get_font_settings", json!({}))
            .unwrap(),
        custom_fonts
    );

    let reset: AppSettings = reloaded.invoke("reset_settings", json!({})).unwrap();
    assert_eq!(reset, AppSettings::default());
    assert_eq!(
        reloaded
            .invoke::<FontSettings>("get_font_settings", json!({}))
            .unwrap()
            .family,
        "Vazirmatn"
    );
}

#[test]
fn test_app_settings_migrates_v0_schema_on_startup() {
    let dir = TempDirGuard::new("kenar-settings-migrate");
    let legacy_settings = json!({
        "schema_version": 0,
        "font_settings": {
            "family": "Vazirmatn",
            "fallback_family": "Noto Sans",
            "size": 19.0,
            "weight": 500,
            "line_height": 1.7,
            "letter_spacing": 0.0,
            "rtl_override": true
        },
        "locale_settings": {
            "locale": "fa",
            "numeral_system": "arabicindic",
            "calendar_system": "jalali"
        },
        "current_breakpoint": {
            "name": "wide",
            "min_width": 1440,
            "column_count": 16
        }
    });
    std::fs::write(
        dir.path.join("settings.json"),
        serde_json::to_string_pretty(&legacy_settings).unwrap(),
    )
    .unwrap();

    let bridge = TestBridge::new(&dir.path);
    let migrated: AppSettings = bridge.invoke("get_settings", json!({})).unwrap();
    assert_eq!(migrated.schema_version, APP_SETTINGS_SCHEMA_VERSION);
    assert_eq!(migrated.locale_settings.locale, Locale::Fa);
    assert_eq!(
        migrated.locale_settings.numeral_system,
        NumeralSystem::ArabicIndic
    );
    assert_eq!(migrated.current_breakpoint.name, "wide");
}

// ===== Path-Confinement Security =====

#[test]
fn test_file_io_reads_writes_and_lists_within_app_data_dir() {
    let dir = TempDirGuard::new("kenar-file-io-ok");
    let bridge = TestBridge::new(&dir.path);

    let nested_file = dir.path.join("nested").join("deep").join("b.txt");
    let sibling_file = dir.path.join("nested").join("deep").join("a.txt");
    let write_res: WriteFileResponse = bridge
        .invoke(
            "write_file",
            json!({
                "request": { "path": nested_file.to_string_lossy(), "contents": "سلام دنیا" }
            }),
        )
        .unwrap();
    assert_eq!(write_res.bytes_written, "سلام دنیا".len());

    let _: WriteFileResponse = bridge
        .invoke(
            "write_file",
            json!({
                "request": { "path": sibling_file.to_string_lossy(), "contents": "alpha" }
            }),
        )
        .unwrap();

    let read_res: ReadFileResponse = bridge
        .invoke(
            "read_file",
            json!({ "request": { "path": nested_file.to_string_lossy() } }),
        )
        .unwrap();
    assert_eq!(read_res.contents, "سلام دنیا");

    let list_res: ListFilesResponse = bridge
        .invoke(
            "list_files",
            json!({ "request": { "path": nested_file.parent().unwrap().to_string_lossy() } }),
        )
        .unwrap();
    let names: Vec<&str> = list_res.entries.iter().map(|e| e.name.as_str()).collect();
    assert_eq!(names, vec!["a.txt", "b.txt"]);
}

#[test]
fn test_file_io_rejects_relative_traversal_and_outside_paths() {
    let outside_dir = TempDirGuard::new("kenar-outside-dir");
    let outside_file = outside_dir.path.join("secret.txt");
    std::fs::write(&outside_file, "top-secret").unwrap();

    let dir = TempDirGuard::new("kenar-path-security");
    let bridge = TestBridge::new(&dir.path);

    for rel in ["relative.txt", "notes/relative.txt", "./local.txt"] {
        let err = bridge
            .invoke::<ReadFileResponse>("read_file", json!({ "request": { "path": rel } }))
            .unwrap_err();
        assert!(err.contains("absolute"));
    }

    let traversal = format!("{}/nested/../../outside.txt", dir.path.display());
    for cmd in ["read_file", "write_file", "list_files"] {
        let payload = if cmd == "write_file" {
            json!({ "request": { "path": traversal, "contents": "x" } })
        } else {
            json!({ "request": { "path": traversal } })
        };
        let err = bridge.invoke::<Value>(cmd, payload).unwrap_err();
        assert!(err.contains(".."));
    }

    for cmd in ["read_file", "write_file", "list_files"] {
        let target = if cmd == "list_files" {
            outside_dir.path.to_string_lossy().to_string()
        } else {
            outside_file.to_string_lossy().to_string()
        };
        let payload = if cmd == "write_file" {
            json!({ "request": { "path": target, "contents": "x" } })
        } else {
            json!({ "request": { "path": target } })
        };
        let err = bridge.invoke::<Value>(cmd, payload).unwrap_err();
        assert!(err.contains("outside the app data directory"));
    }

    #[cfg(unix)]
    {
        let link_path = dir.path.join("escape_link");
        std::os::unix::fs::symlink(&outside_dir.path, &link_path).unwrap();
        let escaped = link_path.join("secret.txt");
        let err = bridge
            .invoke::<ReadFileResponse>(
                "read_file",
                json!({ "request": { "path": escaped.to_string_lossy() } }),
            )
            .unwrap_err();
        assert!(err.contains("outside the app data directory"));
    }
}

// ===== Isolated Runtime Data Directory Seam =====

#[test]
fn test_runtime_data_dir_override_preserves_default_when_unset() {
    let cwd = PathBuf::from("/tmp/kenar-cwd");
    assert_eq!(DATA_DIR_ENV_VAR, "KENAR_NEVIS_DATA_DIR");
    assert_eq!(
        resolve_data_dir_override::<[&str; 0], &str>([], None, Some(&cwd)).unwrap(),
        None,
        "unset CLI and env must preserve default OS directory resolution"
    );
    assert_eq!(
        resolve_data_dir_override::<[&str; 0], &str>([], Some("   "), Some(&cwd)).unwrap(),
        None,
        "whitespace-only env var must not override default OS directory resolution"
    );

    let mut default_ctx: tauri::Context<MockRuntime> = mock_context(noop_assets());
    apply_data_dir_override(&mut default_ctx, None);
    assert!(
        default_ctx.config().app.app_directories_override.is_none(),
        "apply_data_dir_override(None) must leave OS directory resolution intact"
    );
}

#[test]
fn test_runtime_data_dir_override_resolves_env_relative_paths() {
    let cwd = PathBuf::from("/tmp/kenar-cwd");
    assert_eq!(
        resolve_data_dir_override::<[&str; 0], &str>([], Some("isolated-env"), Some(&cwd)).unwrap(),
        Some(cwd.join("isolated-env")),
        "relative KENAR_NEVIS_DATA_DIR path must resolve against cwd"
    );
}

#[test]
fn test_runtime_data_dir_override_prefers_cli_flag_over_env() {
    let cwd = PathBuf::from("/tmp/kenar-cwd");
    assert_eq!(
        resolve_data_dir_override(
            ["--flag", "--data-dir", "/tmp/cli-space"],
            Some("/tmp/env-dir"),
            Some(&cwd),
        )
        .unwrap(),
        Some(PathBuf::from("/tmp/cli-space")),
        "`--data-dir <path>` must take precedence over env var"
    );
    assert_eq!(
        resolve_data_dir_override(
            ["--data-dir=relative-cli"],
            Some("/tmp/env-dir"),
            Some(&cwd),
        )
        .unwrap(),
        Some(cwd.join("relative-cli")),
        "`--data-dir=<path>` must take precedence over env var and anchor to cwd"
    );
}

#[test]
fn test_runtime_data_dir_override_rejects_missing_cli_value() {
    let cwd = PathBuf::from("/tmp/kenar-cwd");
    assert!(
        resolve_data_dir_override(["--data-dir"], None, Some(&cwd)).is_err(),
        "trailing `--data-dir` without a path must return an error"
    );
    assert!(
        resolve_data_dir_override(["--data-dir="], None, Some(&cwd)).is_err(),
        "`--data-dir=` with an empty path must return an error"
    );
}

#[test]
fn test_runtime_data_dir_override_isolates_persistence_and_relaunch_hydration() {
    let dir = TempDirGuard::new("kenar-runtime-override");
    let dir_str = dir.path.to_string_lossy().to_string();

    let resolved = resolve_data_dir_override(["--data-dir", &dir_str], None, None)
        .expect("override resolution succeeds");
    assert_eq!(resolved, Some(dir.path.clone()));

    let note_id = {
        let bridge = TestBridge::from_override(resolved);

        let note = create_test_note(&bridge, "Isolated Note", "# سلام\n\nContent");
        let coords = GridCoordinates::new(1, 1, 2, 4);
        let widget = add_test_widget(&bridge, note.id, "desktop", coords.clone());
        let _: GridLayoutSidecar = bridge
            .invoke(
                "save_grid_layout",
                json!({
                    "request": {
                        "note_id": note.id,
                        "breakpoint": "desktop",
                        "widgets": [{
                            "widget_id": widget.id,
                            "widget_type": "note",
                            "coordinates": coords,
                            "fragment_id": null
                        }]
                    }
                }),
            )
            .unwrap();
        let _: LocaleSettingsResponse = bridge
            .invoke(
                "update_locale_settings",
                json!({
                    "request": {
                        "settings": {
                            "locale": "fa",
                            "numeral_system": "arabic-indic",
                            "calendar_system": "jalali"
                        }
                    }
                }),
            )
            .unwrap();
        let scratch = dir.path.join("scratch.txt");
        let _: WriteFileResponse = bridge
            .invoke(
                "write_file",
                json!({ "request": { "path": scratch.to_string_lossy(), "contents": "ok" } }),
            )
            .unwrap();

        assert!(
            dir.path.join("settings.json").exists(),
            "AppSettings must persist inside isolated override dir"
        );
        assert!(
            dir.path
                .join("notes")
                .join(format!("{}.md", note.id))
                .exists(),
            "Note .md must persist inside isolated override dir"
        );
        assert!(
            dir.path
                .join("grids")
                .join(format!("{}.json", note.id))
                .exists(),
            "GridLayoutSidecar .json must persist inside isolated override dir"
        );
        assert!(
            scratch.exists(),
            "TauriBridge write_file must stay inside isolated override dir"
        );
        note.id
    };

    // Relaunch with the same override directory via env var and verify startup hydration.
    let env_resolved = resolve_data_dir_override::<[&str; 0], &str>([], Some(&dir_str), None)
        .expect("env override resolution succeeds");
    let relaunched = TestBridge::from_override(env_resolved);

    let hydrated_notes: Vec<Note> = relaunched.invoke("list_notes", json!({})).unwrap();
    assert_eq!(hydrated_notes.len(), 1);
    assert_eq!(hydrated_notes[0].id, note_id);

    let hydrated_widgets: Vec<Widget> = relaunched.invoke("list_widgets", json!({})).unwrap();
    assert_eq!(hydrated_widgets.len(), 1);
    assert_eq!(hydrated_widgets[0].note_id, note_id);

    let hydrated_settings: AppSettings = relaunched.invoke("get_settings", json!({})).unwrap();
    assert_eq!(hydrated_settings.locale_settings.locale, Locale::Fa);
}

#[test]
fn test_parse_markdown_empty_yaml_frontmatter_returns_empty_object() {
    let dir = TempDirGuard::new("kenar-md-empty-fm");
    let bridge = TestBridge::new(&dir.path);

    let parsed: ParseMarkdownResponse = bridge
        .invoke(
            "parse_markdown",
            json!({
                "request": {
                    "content": "---\n---\n\n# Body Heading",
                    "extensions": ["tables", "footnotes", "strikethrough", "tasklist", "math"]
                }
            }),
        )
        .expect("parse_markdown should handle empty YAML frontmatter");

    assert_eq!(
        parsed.frontmatter,
        json!({}),
        "empty YAML frontmatter must parse as an empty JSON object"
    );
    assert!(parsed.html.contains("Body Heading"));
}

#[test]
fn test_widgets_on_distinct_notes_do_not_collide_at_same_coordinates() {
    let dir = TempDirGuard::new("kenar-widget-per-note");
    let bridge = TestBridge::new(&dir.path);

    let note_a = create_test_note(&bridge, "Note A", "");
    let note_b = create_test_note(&bridge, "Note B", "");
    let shared_coords = GridCoordinates::new(1, 1, 2, 4);

    let wa = add_test_widget(&bridge, note_a.id, "desktop", shared_coords.clone());
    let wb = add_test_widget(&bridge, note_b.id, "desktop", shared_coords.clone());

    assert_eq!(
        wa.get_coordinates("desktop").unwrap(),
        &shared_coords,
        "note A widget must keep its desktop coordinates"
    );
    assert_eq!(
        wb.get_coordinates("desktop").unwrap(),
        &shared_coords,
        "note B widget must allow identical coordinates on its own BentoGrid"
    );

    let moved_b: Widget = bridge
        .invoke(
            "move_widget",
            json!({
                "request": {
                    "widget_id": wb.id,
                    "breakpoint": "desktop",
                    "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 6 }
                }
            }),
        )
        .expect("moving note B widget must not collide with note A widget");
    assert_eq!(
        moved_b.get_coordinates("desktop").unwrap().col_span,
        6,
        "moved note B widget should widen to 6 columns"
    );
}

#[test]
fn test_save_grid_layout_rejects_missing_note() {
    let dir = TempDirGuard::new("kenar-sidecar-missing-note");
    let bridge = TestBridge::new(&dir.path);
    let missing_note_id = Uuid::new_v4();

    let err = bridge
        .invoke::<GridLayoutSidecar>(
            "save_grid_layout",
            json!({
                "request": {
                    "note_id": missing_note_id,
                    "breakpoint": "desktop",
                    "widgets": [{
                        "widget_id": Uuid::new_v4(),
                        "widget_type": "note",
                        "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 4 },
                        "fragment_id": null
                    }]
                }
            }),
        )
        .unwrap_err();
    assert!(err.contains("Note not found"), "unexpected error: {err}");
    assert!(
        !dir.path
            .join("grids")
            .join(format!("{missing_note_id}.json"))
            .exists(),
        "missing note must not write an orphaned sidecar"
    );
}

#[test]
fn test_save_grid_layout_rejects_out_of_bounds_coordinates() {
    let dir = TempDirGuard::new("kenar-sidecar-oob");
    let bridge = TestBridge::new(&dir.path);
    let note = create_test_note(&bridge, "Validate OOB Sidecar", "");

    let oob_err = bridge
        .invoke::<GridLayoutSidecar>(
            "save_grid_layout",
            json!({
                "request": {
                    "note_id": note.id,
                    "breakpoint": "desktop",
                    "widgets": [{
                        "widget_id": Uuid::new_v4(),
                        "widget_type": "note",
                        "coordinates": { "row_start": 1, "col_start": 10, "row_span": 2, "col_span": 4 },
                        "fragment_id": null
                    }]
                }
            }),
        )
        .unwrap_err();
    assert!(oob_err.contains("exceeds grid columns"), "got: {oob_err}");
    assert!(
        !dir.path
            .join("grids")
            .join(format!("{}.json", note.id))
            .exists(),
        "out-of-bounds sidecar must not be written"
    );
}

#[test]
fn test_save_grid_layout_rejects_overlapping_coordinates() {
    let dir = TempDirGuard::new("kenar-sidecar-overlap");
    let bridge = TestBridge::new(&dir.path);
    let note = create_test_note(&bridge, "Validate Overlap Sidecar", "");

    let overlap_err = bridge
        .invoke::<GridLayoutSidecar>(
            "save_grid_layout",
            json!({
                "request": {
                    "note_id": note.id,
                    "breakpoint": "desktop",
                    "widgets": [
                        {
                            "widget_id": Uuid::new_v4(),
                            "widget_type": "note",
                            "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 4 },
                            "fragment_id": null
                        },
                        {
                            "widget_id": Uuid::new_v4(),
                            "widget_type": "callout",
                            "coordinates": { "row_start": 1, "col_start": 3, "row_span": 2, "col_span": 4 },
                            "fragment_id": null
                        }
                    ]
                }
            }),
        )
        .unwrap_err();
    assert!(overlap_err.contains("overlaps"), "got: {overlap_err}");
    assert!(
        !dir.path
            .join("grids")
            .join(format!("{}.json", note.id))
            .exists(),
        "overlapping sidecar must not be written"
    );
}

#[test]
fn test_remove_widget_prunes_sidecar_across_breakpoints_before_relaunch() {
    let dir = TempDirGuard::new("kenar-widget-remove-sidecar");
    let note_id = {
        let bridge = TestBridge::new(&dir.path);
        let note = create_test_note(&bridge, "Prune Sidecar", "");
        let w1 = add_test_widget(
            &bridge,
            note.id,
            "desktop",
            GridCoordinates::new(1, 1, 2, 4),
        );
        let w2 = add_test_widget(
            &bridge,
            note.id,
            "desktop",
            GridCoordinates::new(1, 5, 2, 4),
        );

        for (bp, coords_w2) in [
            ("desktop", GridCoordinates::new(1, 5, 2, 4)),
            ("mobile", GridCoordinates::new(3, 1, 2, 4)),
        ] {
            let _: GridLayoutSidecar = bridge
                .invoke(
                    "save_grid_layout",
                    json!({
                        "request": {
                            "note_id": note.id,
                            "breakpoint": bp,
                            "widgets": [
                                {
                                    "widget_id": w1.id,
                                    "widget_type": "note",
                                    "coordinates": { "row_start": 1, "col_start": 1, "row_span": 2, "col_span": 4 },
                                    "fragment_id": null
                                },
                                {
                                    "widget_id": w2.id,
                                    "widget_type": "note",
                                    "coordinates": coords_w2,
                                    "fragment_id": null
                                }
                            ]
                        }
                    }),
                )
                .unwrap();
        }

        let _: () = bridge
            .invoke(
                "remove_widget",
                json!({ "request": { "widget_id": w2.id } }),
            )
            .unwrap();
        note.id
    };

    let reloaded = TestBridge::new(&dir.path);
    let widgets: Vec<Widget> = reloaded.invoke("list_widgets", json!({})).unwrap();
    assert_eq!(
        widgets.len(),
        1,
        "deleted widget must stay pruned across breakpoints after relaunch"
    );
    assert_eq!(
        widgets[0].note_id, note_id,
        "surviving widget must belong to note"
    );
}

#[test]
fn test_app_events_serialize_with_snake_case_type_matching_event_name() {
    let dir = TempDirGuard::new("kenar-event-wire");
    let bridge = TestBridge::new(&dir.path);
    let note_events = bridge.capture_events("note_created");
    let widget_events = bridge.capture_events("widget_added");
    let grid_events = bridge.capture_events("grid_layout_changed");

    let note = create_test_note(&bridge, "Wire Event Note", "Body");
    let coords = GridCoordinates::new(1, 1, 2, 4);
    let widget = add_test_widget(&bridge, note.id, "desktop", coords.clone());
    let _: GridLayoutSidecar = bridge
        .invoke(
            "save_grid_layout",
            json!({
                "request": {
                    "note_id": note.id,
                    "breakpoint": "desktop",
                    "widgets": [{
                        "widget_id": widget.id,
                        "widget_type": "note",
                        "coordinates": coords,
                        "fragment_id": null
                    }]
                }
            }),
        )
        .unwrap();

    assert_eq!(
        note_events.lock().unwrap()[0]["type"],
        json!("note_created"),
        "note_created wire type must be snake_case"
    );
    assert_eq!(
        widget_events.lock().unwrap()[0]["type"],
        json!("widget_added"),
        "widget_added wire type must be snake_case"
    );
    assert_eq!(
        grid_events.lock().unwrap()[0]["type"],
        json!("grid_layout_changed"),
        "grid_layout_changed wire type must be snake_case"
    );
    assert!(
        grid_events.lock().unwrap()[0]["payload"]["widgets"].is_array(),
        "grid_layout_changed payload must unwrap to GridLayout"
    );
}

#[test]
fn test_rapid_font_and_locale_updates_preserve_all_settings_on_reload() {
    let dir = TempDirGuard::new("kenar-settings-rapid");
    let custom_fonts = FontSettings {
        family: "Noto Nastaliq Urdu".to_string(),
        fallback_family: "Noto Sans".to_string(),
        size: 20.0,
        weight: 500,
        line_height: 1.9,
        letter_spacing: 0.2,
        rtl_override: false,
    };

    {
        let bridge = TestBridge::new(&dir.path);
        let _: FontSettings = bridge
            .invoke(
                "update_font_settings",
                json!({ "request": { "settings": custom_fonts } }),
            )
            .unwrap();

        for locale_payload in [
            json!({ "locale": "fa", "numeral_system": "latin", "calendar_system": "gregorian" }),
            json!({ "locale": "fa", "numeral_system": "arabic-indic", "calendar_system": "gregorian" }),
            json!({ "locale": "fa", "numeral_system": "arabic-indic", "calendar_system": "jalali" }),
        ] {
            let _: LocaleSettingsResponse = bridge
                .invoke(
                    "update_locale_settings",
                    json!({ "request": { "settings": locale_payload } }),
                )
                .unwrap();
        }
    }

    let reloaded = TestBridge::new(&dir.path);
    let restored: AppSettings = reloaded.invoke("get_settings", json!({})).unwrap();
    assert_eq!(
        restored.font_settings, custom_fonts,
        "font settings must remain intact after rapid locale updates and reload"
    );
    assert_eq!(
        restored.locale_settings,
        LocaleSettings::persian_default(),
        "final locale settings must persist without clobbering across rapid updates"
    );
}
