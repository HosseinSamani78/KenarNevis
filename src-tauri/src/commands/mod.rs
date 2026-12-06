use crate::models::*;
use crate::persistence;
pub use crate::persistence::{read_sidecar, sidecar_path, write_sidecar};
use crate::settings;
use chrono::NaiveDate;
use comrak::{ComrakOptions, markdown_to_html};
use jalali_calendar::JalaliDate;
use pulldown_cmark::{
    BlockQuoteKind, CodeBlockKind, CowStr, Event, Options, Parser, Tag, TagEnd, html,
};
use tauri::{AppHandle, Emitter, Manager, Runtime, State};
use uuid::Uuid;

// ===== Helper Functions =====

fn emit_event<R: Runtime>(app: &AppHandle<R>, event: AppEvent) {
    let _ = app.emit(event.event_name(), &event);
}

fn app_data_root<R: Runtime>(app: &AppHandle<R>) -> Result<std::path::PathBuf, String> {
    let dir = app
        .path()
        .app_data_dir()
        .map_err(|e| format!("app_data_dir: {e}"))?;
    persistence::ensure_dir(&dir)?;
    Ok(dir)
}

/// Directory for per-note grid sidecar JSON files.
fn sidecar_dir<R: Runtime>(app: &AppHandle<R>) -> Result<std::path::PathBuf, String> {
    let dir = persistence::grids_dir(&app_data_root(app)?);
    persistence::ensure_dir(&dir)?;
    Ok(dir)
}

/// Synchronize the standalone `AppState` mirrors with the authoritative `AppSettings`.
pub fn sync_app_settings_mirrors(state: &AppState, settings: &AppSettings) {
    *state.app_settings.write().unwrap() = settings.clone();
    *state.font_settings.write().unwrap() = settings.font_settings.clone();
    *state.locale_settings.write().unwrap() = settings.locale_settings.clone();
    *state.current_breakpoint.write().unwrap() = settings.current_breakpoint.clone();
}

fn commit_and_save_settings_with<R: Runtime>(
    app: &AppHandle<R>,
    state: &AppState,
    mutate: impl FnOnce(&mut AppSettings),
    extra_event: impl FnOnce(&AppSettings) -> Option<AppEvent>,
) -> Result<AppSettings, String> {
    let _commit_guard = state.settings_commit_lock.lock().unwrap();
    let snapshot = {
        let mut app_settings = state.app_settings.write().unwrap();
        mutate(&mut app_settings);
        *state.font_settings.write().unwrap() = app_settings.font_settings.clone();
        *state.locale_settings.write().unwrap() = app_settings.locale_settings.clone();
        *state.current_breakpoint.write().unwrap() = app_settings.current_breakpoint.clone();
        app_settings.clone()
    };
    settings::save(app, &snapshot)?;
    emit_event(app, AppEvent::SettingsChanged(snapshot.clone()));
    if let Some(event) = extra_event(&snapshot) {
        emit_event(app, event);
    }
    Ok(snapshot)
}

fn commit_and_save_settings<R: Runtime>(
    app: &AppHandle<R>,
    state: &AppState,
    mutate: impl FnOnce(&mut AppSettings),
) -> Result<AppSettings, String> {
    commit_and_save_settings_with(app, state, mutate, |_| None)
}

pub fn validate_grid_coordinates(
    coords: &GridCoordinates,
    breakpoint: &Breakpoint,
    existing_widgets: &[Widget],
    exclude_id: Option<Uuid>,
    breakpoint_name: &str,
) -> Result<(), String> {
    if coords.row_start < 1 || coords.col_start < 1 || coords.row_span < 1 || coords.col_span < 1 {
        return Err("GridCoordinates must be 1-based with spans >= 1".to_string());
    }

    let end_col = coords
        .col_start
        .checked_add(coords.col_span)
        .ok_or_else(|| "Widget coordinates overflow grid bounds".to_string())?;
    if end_col > breakpoint.column_count + 1 {
        return Err(format!(
            "Widget exceeds grid columns: {} + {} > {}",
            coords.col_start, coords.col_span, breakpoint.column_count
        ));
    }

    // Check for collisions
    for widget in existing_widgets {
        if exclude_id == Some(widget.id) {
            continue;
        }
        let Some(w_coords) = widget.get_coordinates(breakpoint_name) else {
            continue; // Widget doesn't have coordinates for this breakpoint
        };
        if coords.overlaps(w_coords) {
            return Err("Widget overlaps with existing widget".to_string());
        }
    }
    Ok(())
}

fn sorted_by_created_and_id<T>(
    items: impl Iterator<Item = T>,
    key: impl Fn(&T) -> (chrono::DateTime<chrono::Utc>, Uuid),
) -> Vec<T> {
    let mut list: Vec<T> = items.collect();
    list.sort_by_key(key);
    list
}

fn resolve_breakpoint(state: &AppState, name: &str) -> Result<Breakpoint, String> {
    let current = state.current_breakpoint.read().unwrap().clone();
    if current.name == name {
        return Ok(current);
    }
    Breakpoint::default_breakpoints()
        .into_iter()
        .find(|bp| bp.name == name)
        .ok_or_else(|| format!("Breakpoint not found: {name}"))
}

// ===== Note Commands =====

#[tauri::command]
pub async fn create_note<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: CreateNoteRequest,
) -> Result<Note, String> {
    let data_dir = app_data_root(&app)?;
    let now = chrono::Utc::now();
    let mut note = Note {
        id: Uuid::new_v4(),
        title: request.title,
        content: request.content,
        frontmatter: request.frontmatter.unwrap_or(serde_json::json!({})),
        created_at: now,
        updated_at: now,
        file_path: None,
    };

    let persisted_path = persistence::save_note(&data_dir, &mut note)?;
    persistence::try_commit_changes(
        &data_dir,
        &[persisted_path.as_path()],
        &format!("notes: create {} ({})", note.title, note.id),
    );

    state.notes.write().unwrap().insert(note.id, note.clone());
    emit_event(&app, AppEvent::NoteCreated(note.clone()));
    Ok(note)
}

#[tauri::command]
pub async fn get_note(state: State<'_, AppState>, id: Uuid) -> Result<Option<Note>, String> {
    Ok(state.notes.read().unwrap().get(&id).cloned())
}

#[tauri::command]
pub async fn list_notes(state: State<'_, AppState>) -> Result<Vec<Note>, String> {
    Ok(sorted_by_created_and_id(
        state.notes.read().unwrap().values().cloned(),
        |n| (n.created_at, n.id),
    ))
}

#[tauri::command]
pub async fn update_note<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: UpdateNoteRequest,
) -> Result<Note, String> {
    let data_dir = app_data_root(&app)?;
    let mut updated = {
        let notes = state.notes.read().unwrap();
        notes.get(&request.id).cloned().ok_or("Note not found")?
    };

    if let Some(title) = request.title {
        updated.title = title;
    }
    if let Some(content) = request.content {
        updated.content = content;
    }
    if let Some(frontmatter) = request.frontmatter {
        updated.frontmatter = frontmatter;
    }
    updated.updated_at = chrono::Utc::now();

    let persisted_path = persistence::save_note(&data_dir, &mut updated)?;
    persistence::try_commit_changes(
        &data_dir,
        &[persisted_path.as_path()],
        &format!("notes: update {} ({})", updated.title, updated.id),
    );

    state
        .notes
        .write()
        .unwrap()
        .insert(updated.id, updated.clone());
    emit_event(&app, AppEvent::NoteUpdated(updated.clone()));
    Ok(updated)
}

#[tauri::command]
pub async fn delete_note<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: DeleteNoteRequest,
) -> Result<(), String> {
    let data_dir = app_data_root(&app)?;
    let removed = state.notes.write().unwrap().remove(&request.id);
    if let Some(note) = removed {
        // Also remove associated widgets
        let mut widgets = state.widgets.write().unwrap();
        widgets.retain(|_, w| w.note_id != request.id);
        drop(widgets);

        let removed_paths =
            persistence::delete_note_files(&data_dir, request.id, note.file_path.as_deref())?;
        let removed_refs: Vec<&std::path::Path> =
            removed_paths.iter().map(|p| p.as_path()).collect();
        persistence::try_commit_changes(
            &data_dir,
            &removed_refs,
            &format!("notes: delete {} ({})", note.title, request.id),
        );

        emit_event(&app, AppEvent::NoteDeleted(request.id));
        Ok(())
    } else {
        Err("Note not found".to_string())
    }
}

// ===== Widget Commands =====

#[tauri::command]
pub async fn add_widget<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: AddWidgetRequest,
) -> Result<Widget, String> {
    // Check note exists
    if !state.notes.read().unwrap().contains_key(&request.note_id) {
        return Err("Note not found".to_string());
    }

    let breakpoint = resolve_breakpoint(&state, &request.breakpoint)?;
    let mut widgets = state.widgets.write().unwrap();

    let existing: Vec<Widget> = widgets
        .values()
        .filter(|w| w.note_id == request.note_id)
        .cloned()
        .collect();
    validate_grid_coordinates(
        &request.coordinates,
        &breakpoint,
        &existing,
        None,
        &request.breakpoint,
    )?;

    let now = chrono::Utc::now();
    let mut widget = Widget {
        id: Uuid::new_v4(),
        note_id: request.note_id,
        widget_type: request.widget_type,
        coordinates: std::collections::HashMap::new(),
        fragment_id: request.fragment_id,
        created_at: now,
        updated_at: now,
    };

    widget.set_coordinates(request.breakpoint, request.coordinates);

    widgets.insert(widget.id, widget.clone());
    drop(widgets);
    emit_event(&app, AppEvent::WidgetAdded(widget.clone()));
    Ok(widget)
}

fn update_widget_coordinates<R: Runtime>(
    app: &AppHandle<R>,
    state: &AppState,
    widget_id: Uuid,
    breakpoint_name: &str,
    new_coordinates: GridCoordinates,
    make_event: impl FnOnce(Uuid, GridCoordinates) -> AppEvent,
) -> Result<Widget, String> {
    let breakpoint = resolve_breakpoint(state, breakpoint_name)?;
    let mut widgets = state.widgets.write().unwrap();

    let note_id = widgets
        .get(&widget_id)
        .map(|w| w.note_id)
        .ok_or_else(|| "Widget not found".to_string())?;

    let existing: Vec<Widget> = widgets
        .values()
        .filter(|w| w.note_id == note_id)
        .cloned()
        .collect();
    validate_grid_coordinates(
        &new_coordinates,
        &breakpoint,
        &existing,
        Some(widget_id),
        breakpoint_name,
    )?;

    let widget = widgets.get_mut(&widget_id).ok_or("Widget not found")?;
    widget.set_coordinates(breakpoint_name.to_string(), new_coordinates.clone());
    let updated = widget.clone();
    drop(widgets);

    emit_event(app, make_event(widget_id, new_coordinates));
    Ok(updated)
}

#[tauri::command]
pub async fn move_widget<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: MoveWidgetRequest,
) -> Result<Widget, String> {
    update_widget_coordinates(
        &app,
        &state,
        request.widget_id,
        &request.breakpoint,
        request.coordinates,
        |widget_id, coordinates| AppEvent::WidgetMoved {
            widget_id,
            coordinates,
        },
    )
}

#[tauri::command]
pub async fn resize_widget<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: ResizeWidgetRequest,
) -> Result<Widget, String> {
    update_widget_coordinates(
        &app,
        &state,
        request.widget_id,
        &request.breakpoint,
        request.coordinates,
        |widget_id, coordinates| AppEvent::WidgetResized {
            widget_id,
            coordinates,
        },
    )
}

#[tauri::command]
pub async fn remove_widget<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: RemoveWidgetRequest,
) -> Result<(), String> {
    let removed = state.widgets.write().unwrap().remove(&request.widget_id);
    if let Some(widget) = removed {
        let data_dir = app_data_root(&app)?;
        let grids_dir = sidecar_dir(&app)?;
        if let Some(mut sidecar) = read_sidecar(&grids_dir, widget.note_id)? {
            let mut modified = false;
            for coords_list in sidecar.layouts.values_mut() {
                let before = coords_list.len();
                coords_list.retain(|wc| wc.widget_id != request.widget_id);
                if coords_list.len() != before {
                    modified = true;
                }
            }
            if modified {
                sidecar.updated_at = chrono::Utc::now();
                write_sidecar(&grids_dir, &sidecar)?;
                let saved_path = sidecar_path(&grids_dir, widget.note_id);
                persistence::try_commit_changes(
                    &data_dir,
                    &[saved_path.as_path()],
                    &format!("grids: prune removed widget {}", request.widget_id),
                );
            }
        }
        emit_event(&app, AppEvent::WidgetRemoved(request.widget_id));
        Ok(())
    } else {
        Err("Widget not found".to_string())
    }
}

#[tauri::command]
pub async fn list_widgets(state: State<'_, AppState>) -> Result<Vec<Widget>, String> {
    Ok(sorted_by_created_and_id(
        state.widgets.read().unwrap().values().cloned(),
        |w| (w.created_at, w.id),
    ))
}

#[tauri::command]
pub async fn get_grid_layout(state: State<'_, AppState>) -> Result<GridLayout, String> {
    let breakpoint = state.current_breakpoint.read().unwrap().clone();
    let widgets = sorted_by_created_and_id(state.widgets.read().unwrap().values().cloned(), |w| {
        (w.created_at, w.id)
    });
    Ok(GridLayout {
        breakpoint,
        widgets,
    })
}

// ===== Grid Persistence Commands =====

#[tauri::command]
pub async fn save_grid_layout<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: SaveGridLayoutRequest,
) -> Result<GridLayoutSidecar, String> {
    if !state.notes.read().unwrap().contains_key(&request.note_id) {
        return Err("Note not found".to_string());
    }
    let breakpoint = resolve_breakpoint(&state, &request.breakpoint)?;
    let now = chrono::Utc::now();
    let mut validated: Vec<Widget> = Vec::with_capacity(request.widgets.len());
    for wc in &request.widgets {
        validate_grid_coordinates(
            &wc.coordinates,
            &breakpoint,
            &validated,
            None,
            &request.breakpoint,
        )?;
        let mut w = Widget {
            id: wc.widget_id,
            note_id: request.note_id,
            widget_type: wc.widget_type.clone(),
            coordinates: std::collections::HashMap::new(),
            fragment_id: wc.fragment_id.clone(),
            created_at: now,
            updated_at: now,
        };
        w.set_coordinates(request.breakpoint.clone(), wc.coordinates.clone());
        validated.push(w);
    }

    let data_dir = app_data_root(&app)?;
    let grids_dir = sidecar_dir(&app)?;
    let mut sidecar = read_sidecar(&grids_dir, request.note_id)?
        .unwrap_or_else(|| GridLayoutSidecar::new(request.note_id));
    sidecar.set_layout(request.breakpoint.clone(), request.widgets.clone());
    write_sidecar(&grids_dir, &sidecar)?;

    let saved_path = sidecar_path(&grids_dir, request.note_id);
    persistence::try_commit_changes(
        &data_dir,
        &[saved_path.as_path()],
        &format!("grids: save {} ({})", request.note_id, request.breakpoint),
    );

    let all_widgets = {
        let mut widgets_lock = state.widgets.write().unwrap();
        for wc in &request.widgets {
            let entry = widgets_lock.entry(wc.widget_id).or_insert_with(|| Widget {
                id: wc.widget_id,
                note_id: request.note_id,
                widget_type: wc.widget_type.clone(),
                coordinates: std::collections::HashMap::new(),
                fragment_id: wc.fragment_id.clone(),
                created_at: now,
                updated_at: now,
            });
            entry.set_coordinates(request.breakpoint.clone(), wc.coordinates.clone());
        }
        sorted_by_created_and_id(widgets_lock.values().cloned(), |w| (w.created_at, w.id))
    };

    let layout = GridLayout {
        breakpoint: state.current_breakpoint.read().unwrap().clone(),
        widgets: all_widgets,
    };
    emit_event(&app, AppEvent::GridLayoutChanged(layout));
    Ok(sidecar)
}

#[tauri::command]
pub async fn load_grid_layout<R: Runtime>(
    app: AppHandle<R>,
    _state: State<'_, AppState>,
    request: LoadGridLayoutRequest,
) -> Result<Option<Vec<WidgetCoordinates>>, String> {
    let grids_dir = sidecar_dir(&app)?;
    let sidecar = match read_sidecar(&grids_dir, request.note_id)? {
        Some(s) => s,
        None => return Ok(None),
    };
    Ok(sidecar.get_layout(&request.breakpoint).cloned())
}

#[tauri::command]
pub async fn recalculate_grid<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: RecalculateGridRequest,
) -> Result<GridLayout, String> {
    // Get widgets for the note
    let widgets: Vec<Widget> = state
        .widgets
        .read()
        .unwrap()
        .values()
        .filter(|w| w.note_id == request.note_id)
        .cloned()
        .collect();

    // Get the target breakpoint
    let target_bp = resolve_breakpoint(&state, &request.to_breakpoint)?;

    // Get source breakpoint layouts
    let source_layouts: Vec<WidgetCoordinates> = widgets
        .iter()
        .filter_map(|w| {
            w.get_coordinates(&request.from_breakpoint)
                .map(|coords| WidgetCoordinates {
                    widget_id: w.id,
                    widget_type: w.widget_type.clone(),
                    coordinates: coords.clone(),
                    fragment_id: w.fragment_id.clone(),
                })
        })
        .collect();

    // Run the responsive recalculation algorithm
    let recalculated = recalculate_layout(source_layouts, &target_bp);

    // Update widget coordinates for the target breakpoint, then drop lock before reading/emitting.
    let all_widgets: Vec<Widget> = {
        let mut widgets_lock = state.widgets.write().unwrap();
        for wc in &recalculated {
            if let Some(widget) = widgets_lock.get_mut(&wc.widget_id) {
                widget.set_coordinates(request.to_breakpoint.clone(), wc.coordinates.clone());
            }
        }
        sorted_by_created_and_id(widgets_lock.values().cloned(), |w| (w.created_at, w.id))
    };

    commit_and_save_settings(&app, &state, |s| {
        s.current_breakpoint = target_bp.clone();
    })?;

    let layout = GridLayout {
        breakpoint: target_bp.clone(),
        widgets: all_widgets,
    };
    emit_event(&app, AppEvent::GridLayoutChanged(layout.clone()));
    emit_event(&app, AppEvent::BreakpointChanged(target_bp));

    Ok(layout)
}

/// Responsive grid recalculation algorithm using skyline bottom-left packing
pub fn recalculate_layout(
    source_widgets: Vec<WidgetCoordinates>,
    target_breakpoint: &Breakpoint,
) -> Vec<WidgetCoordinates> {
    // Sort by row, then column (reading order)
    let mut sorted = source_widgets;
    sorted.sort_by(|a, b| {
        a.coordinates
            .row_start
            .cmp(&b.coordinates.row_start)
            .then(a.coordinates.col_start.cmp(&b.coordinates.col_start))
    });

    let mut placed: Vec<WidgetCoordinates> = Vec::new();
    let column_count = target_breakpoint.column_count.max(1);

    for widget in sorted {
        let mut best_position = None;
        let mut best_row = u32::MAX;

        // Clamp spans to valid 1-based bounds within the target breakpoint's column count
        let clamped_col_span = widget.coordinates.col_span.clamp(1, column_count);
        let row_span = widget.coordinates.row_span.max(1);
        let max_col_start = column_count - clamped_col_span + 1;

        // Try to place at each valid column position, starting from row 1
        for col_start in 1..=max_col_start {
            // Find the lowest row where this widget can fit at this column
            let mut row = 1;
            loop {
                let test_coords = GridCoordinates::new(row, col_start, row_span, clamped_col_span);

                // Check collision with already placed widgets
                let collides = placed.iter().any(|p| test_coords.overlaps(&p.coordinates));

                if !collides {
                    if row < best_row {
                        best_row = row;
                        best_position = Some(test_coords);
                    }
                    break; // Found a valid position at this column
                }
                row += 1;

                // Safety limit
                if row > 1000 {
                    break;
                }
            }
        }

        let final_coords = best_position.unwrap_or_else(|| {
            let next_row = placed
                .iter()
                .map(|p| p.coordinates.end_row())
                .max()
                .unwrap_or(1);
            GridCoordinates::new(next_row, 1, row_span, clamped_col_span)
        });

        placed.push(WidgetCoordinates {
            widget_id: widget.widget_id,
            widget_type: widget.widget_type,
            coordinates: final_coords,
            fragment_id: widget.fragment_id,
        });
    }

    placed
}

// ===== Font Settings Commands =====

#[tauri::command]
pub async fn get_font_settings(state: State<'_, AppState>) -> Result<FontSettings, String> {
    Ok(state.font_settings.read().unwrap().clone())
}

#[tauri::command]
pub async fn update_font_settings<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: UpdateFontSettingsRequest,
) -> Result<FontSettings, String> {
    let saved = commit_and_save_settings_with(
        &app,
        &state,
        |s| {
            s.font_settings = request.settings.clone();
        },
        |s| Some(AppEvent::FontSettingsChanged(s.font_settings.clone())),
    )?;
    Ok(saved.font_settings)
}
// ===== Settings Commands =====

#[tauri::command]
pub async fn get_settings(state: State<'_, AppState>) -> Result<AppSettings, String> {
    Ok(state.app_settings.read().unwrap().clone())
}

/// Reset settings to defaults and persist.
#[tauri::command]
pub async fn reset_settings<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
) -> Result<AppSettings, String> {
    let defaults = AppSettings::default();
    commit_and_save_settings(&app, &state, |s| *s = defaults.clone())
}

// ===== Font Shaping Commands =====

#[tauri::command]
pub async fn list_fonts(state: State<'_, AppState>) -> Result<Vec<crate::font::FontInfo>, String> {
    let registry = state.font_registry.read().unwrap();
    Ok(registry.list_fonts())
}

#[tauri::command]
pub async fn shape_text(
    state: State<'_, AppState>,
    request: ShapeTextRequest,
) -> Result<crate::font::shaping::ShapeTextResponse, String> {
    let registry = state.font_registry.read().unwrap();
    crate::font::shaping::shape_text_internal(&registry, &request)
}

#[tauri::command]
pub async fn measure_text(
    state: State<'_, AppState>,
    request: MeasureTextRequest,
) -> Result<crate::font::shaping::MeasureTextResponse, String> {
    let registry = state.font_registry.read().unwrap();
    crate::font::shaping::measure_text_internal(&registry, &request)
}

#[tauri::command]
pub async fn resolve_font_fallback(
    state: State<'_, AppState>,
    request: FontFallbackRequest,
) -> Result<crate::font::shaping::FontFallbackResponse, String> {
    let registry = state.font_registry.read().unwrap();
    crate::font::shaping::resolve_font_fallback_internal(&registry, &request)
}

// ===== Localization Commands =====

#[tauri::command]
pub async fn get_locale_settings(
    state: State<'_, AppState>,
) -> Result<LocaleSettingsResponse, String> {
    let settings = state.locale_settings.read().unwrap();
    Ok(LocaleSettingsResponse {
        locale: settings.locale,
        numeral_system: settings.numeral_system,
        calendar_system: settings.calendar_system,
    })
}

#[tauri::command]
pub async fn update_locale_settings<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    request: UpdateLocaleSettingsRequest,
) -> Result<LocaleSettingsResponse, String> {
    let saved = commit_and_save_settings_with(
        &app,
        &state,
        |s| {
            s.locale_settings = request.settings.clone();
        },
        |s| Some(AppEvent::LocaleSettingsChanged(s.locale_settings.clone())),
    )?;
    Ok(LocaleSettingsResponse {
        locale: saved.locale_settings.locale,
        numeral_system: saved.locale_settings.numeral_system,
        calendar_system: saved.locale_settings.calendar_system,
    })
}

#[tauri::command]
pub async fn translate(
    state: State<'_, AppState>,
    request: TranslateRequest,
) -> Result<TranslateResponse, String> {
    let locale = request
        .locale
        .unwrap_or_else(|| state.locale_settings.read().unwrap().locale);
    let mut fluent_args = fluent_bundle::FluentArgs::new();
    let args_ref = request.args.as_ref().map(|map| {
        for (k, v) in map {
            fluent_args.set(k.as_str(), v.as_str());
        }
        &fluent_args
    });
    let value = state.localization.format(locale, &request.key, args_ref);
    Ok(TranslateResponse { value })
}

#[tauri::command]
pub async fn format_date(
    state: State<'_, AppState>,
    request: FormatDateRequest,
) -> Result<FormatDateResponse, String> {
    let settings = state.locale_settings.read().unwrap();

    let datetime =
        chrono::DateTime::from_timestamp(request.timestamp, 0).ok_or("Invalid timestamp")?;

    let naive_date: NaiveDate = datetime.date_naive();

    let formatted = match settings.calendar_system {
        CalendarSystem::Gregorian => {
            let fmt = request.format.as_deref().unwrap_or("short");
            match fmt {
                "short" => datetime.format("%Y-%m-%d").to_string(),
                "long" => datetime.format("%A, %B %d, %Y").to_string(),
                custom => datetime.format(custom).to_string(),
            }
        }
        CalendarSystem::Jalali => {
            let jalali = JalaliDate::from_naive_date(naive_date)
                .map_err(|e| format!("Jalali conversion error: {}", e))?;
            let fmt = request.format.as_deref().unwrap_or("short");
            match fmt {
                "short" => jalali.format("%Y-%m-%d"),
                "long" => jalali.format("%A, %B %d, %Y"),
                custom => jalali.format(custom),
            }
        }
    };

    // Apply numeral system
    let formatted =
        crate::models::localization::format_numerals(&formatted, settings.numeral_system);

    Ok(FormatDateResponse { formatted })
}

// ===== Breakpoint Commands =====
#[tauri::command]
pub async fn get_current_breakpoint(state: State<'_, AppState>) -> Result<Breakpoint, String> {
    Ok(state.current_breakpoint.read().unwrap().clone())
}

#[tauri::command]
pub async fn set_breakpoint<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, AppState>,
    breakpoint: Breakpoint,
) -> Result<Breakpoint, String> {
    commit_and_save_settings(&app, &state, |s| {
        s.current_breakpoint = breakpoint.clone();
    })?;
    emit_event(&app, AppEvent::BreakpointChanged(breakpoint.clone()));

    let widgets = sorted_by_created_and_id(state.widgets.read().unwrap().values().cloned(), |w| {
        (w.created_at, w.id)
    });
    let layout = GridLayout {
        breakpoint: breakpoint.clone(),
        widgets,
    };
    emit_event(&app, AppEvent::GridLayoutChanged(layout));

    Ok(breakpoint)
}
// ===== Markdown Commands =====

/// Empty extension lists default to enabling all standard extensions.
fn extension_enabled(extensions: &[String], names: &[&str]) -> bool {
    extensions.is_empty()
        || extensions
            .iter()
            .any(|ext| names.iter().any(|n| ext.eq_ignore_ascii_case(n)))
}

#[tauri::command]
pub async fn parse_markdown(
    request: ParseMarkdownRequest,
) -> Result<ParseMarkdownResponse, String> {
    let (frontmatter, body) = extract_frontmatter_and_body(&request.content);

    let mut options = Options::empty();
    if extension_enabled(&request.extensions, &["tables"]) {
        options.insert(Options::ENABLE_TABLES);
    }
    if extension_enabled(&request.extensions, &["footnotes"]) {
        options.insert(Options::ENABLE_FOOTNOTES);
    }
    if extension_enabled(&request.extensions, &["strikethrough"]) {
        options.insert(Options::ENABLE_STRIKETHROUGH);
    }
    if extension_enabled(&request.extensions, &["tasklist", "tasklists"]) {
        options.insert(Options::ENABLE_TASKLISTS);
    }
    if extension_enabled(&request.extensions, &["math"]) {
        options.insert(Options::ENABLE_MATH);
    }
    // Always support GFM callout alerts, definition lists, and heading attributes.
    options.insert(Options::ENABLE_GFM);
    options.insert(Options::ENABLE_DEFINITION_LIST);
    options.insert(Options::ENABLE_HEADING_ATTRIBUTES);

    let parser = Parser::new_ext(body, options);
    let events: Vec<Event> = parser.collect();

    let math_blocks = extract_math_blocks(&events);
    let mermaid_blocks = extract_mermaid_blocks(&events);
    let callout_blocks = extract_callout_blocks(&events);
    let ast_metadata = extract_ast_metadata(&events);
    let headings = extract_headings_from_events(&events);

    // Per ADR-0001: pulldown-cmark renders the primary stream; comrak selectively
    // enhances bare GFM autolinks in plain text runs.
    let render_events = apply_comrak_autolinks(events);

    let mut html_output = String::with_capacity(body.len() + 64);
    html::push_html(&mut html_output, render_events.into_iter());

    Ok(ParseMarkdownResponse {
        html: html_output,
        frontmatter,
        headings,
        math_blocks,
        mermaid_blocks,
        callout_blocks,
        ast_metadata,
    })
}

fn contains_bare_url_hint(text: &str) -> bool {
    text.contains("http://") || text.contains("https://") || text.contains("www.")
}

/// Selectively apply comrak's GFM autolink extension to bare URL tokens inside
/// plain text nodes (outside existing links and code blocks).
fn apply_comrak_autolinks<'a>(events: Vec<Event<'a>>) -> Vec<Event<'a>> {
    let mut comrak_options = ComrakOptions::default();
    comrak_options.extension.autolink = true;

    let mut out = Vec::with_capacity(events.len());
    let mut link_depth = 0usize;
    let mut code_depth = 0usize;

    for event in events {
        match event {
            Event::Start(Tag::Link { .. }) => {
                link_depth += 1;
                out.push(event);
            }
            Event::End(TagEnd::Link) => {
                link_depth = link_depth.saturating_sub(1);
                out.push(event);
            }
            Event::Start(Tag::CodeBlock(_)) => {
                code_depth += 1;
                out.push(event);
            }
            Event::End(TagEnd::CodeBlock) => {
                code_depth = code_depth.saturating_sub(1);
                out.push(event);
            }
            Event::Text(text)
                if link_depth == 0 && code_depth == 0 && contains_bare_url_hint(&text) =>
            {
                let mut cursor = 0usize;
                for (idx, ch) in text.char_indices() {
                    if ch.is_whitespace() {
                        if idx > cursor {
                            push_autolinked_token(&text[cursor..idx], &comrak_options, &mut out);
                        }
                        let end = idx + ch.len_utf8();
                        out.push(Event::Text(CowStr::Boxed(text[idx..end].into())));
                        cursor = end;
                    }
                }
                if cursor < text.len() {
                    push_autolinked_token(&text[cursor..], &comrak_options, &mut out);
                }
            }
            other => out.push(other),
        }
    }

    out
}

fn push_autolinked_token<'a>(
    token: &str,
    comrak_options: &ComrakOptions<'_>,
    out: &mut Vec<Event<'a>>,
) {
    if contains_bare_url_hint(token) {
        let rendered = markdown_to_html(token, comrak_options);
        let stripped = rendered
            .trim()
            .strip_prefix("<p>")
            .and_then(|s| s.strip_suffix("</p>"));
        if let Some(inner) = stripped
            && inner.contains("<a href=")
        {
            out.push(Event::InlineHtml(CowStr::Boxed(inner.into())));
            return;
        }
    }
    out.push(Event::Text(CowStr::Boxed(token.into())));
}

fn extract_math_blocks(events: &[Event]) -> Vec<MathBlock> {
    let mut math_blocks = Vec::new();
    for event in events {
        match event {
            Event::InlineMath(latex) => {
                math_blocks.push(MathBlock {
                    display: false,
                    latex: latex.to_string(),
                    position: None,
                });
            }
            Event::DisplayMath(latex) => {
                math_blocks.push(MathBlock {
                    display: true,
                    latex: latex.to_string(),
                    position: None,
                });
            }
            _ => {}
        }
    }
    math_blocks
}

fn extract_mermaid_blocks(events: &[Event]) -> Vec<MermaidBlock> {
    let mut mermaid_blocks = Vec::new();
    let mut in_mermaid_block = false;
    let mut mermaid_code = String::new();

    for event in events {
        match event {
            Event::Start(Tag::CodeBlock(CodeBlockKind::Fenced(lang))) => {
                if lang.eq_ignore_ascii_case("mermaid") {
                    in_mermaid_block = true;
                    mermaid_code.clear();
                }
            }
            Event::Text(text) if in_mermaid_block => {
                mermaid_code.push_str(text);
            }
            Event::End(TagEnd::CodeBlock) if in_mermaid_block => {
                mermaid_blocks.push(MermaidBlock {
                    code: mermaid_code.trim().to_string(),
                    position: None,
                });
                in_mermaid_block = false;
            }
            _ => {}
        }
    }
    mermaid_blocks
}

fn extract_callout_blocks(events: &[Event]) -> Vec<CalloutBlock> {
    let mut callout_blocks = Vec::new();
    let mut in_blockquote = false;
    let mut callout_kind: Option<CalloutKind> = None;
    let mut callout_content = String::new();
    let mut has_paragraph = false;

    for event in events {
        match event {
            Event::Start(Tag::BlockQuote(Some(kind))) => {
                in_blockquote = true;
                callout_kind = Some(match kind {
                    BlockQuoteKind::Note => CalloutKind::Note,
                    BlockQuoteKind::Tip => CalloutKind::Tip,
                    BlockQuoteKind::Important => CalloutKind::Important,
                    BlockQuoteKind::Warning => CalloutKind::Warning,
                    BlockQuoteKind::Caution => CalloutKind::Caution,
                });
                callout_content.clear();
                has_paragraph = false;
            }
            Event::Start(Tag::Paragraph) if in_blockquote && callout_kind.is_some() => {
                if has_paragraph && !callout_content.is_empty() {
                    callout_content.push('\n');
                }
                has_paragraph = true;
            }
            Event::Text(text) | Event::Code(text) if in_blockquote && callout_kind.is_some() => {
                callout_content.push_str(text);
            }
            Event::SoftBreak | Event::HardBreak if in_blockquote && callout_kind.is_some() => {
                callout_content.push('\n');
            }
            Event::End(TagEnd::BlockQuote(_)) if in_blockquote => {
                if let Some(kind) = callout_kind.take() {
                    callout_blocks.push(CalloutBlock {
                        kind,
                        title: None,
                        content: callout_content.trim().to_string(),
                        position: None,
                    });
                }
                in_blockquote = false;
            }
            _ => {}
        }
    }
    callout_blocks
}

fn extract_ast_metadata(events: &[Event]) -> AstMetadata {
    let mut metadata = AstMetadata::default();

    for event in events {
        match event {
            Event::Start(Tag::Heading { .. }) => {
                metadata.heading_count += 1;
            }
            Event::Start(Tag::Link { .. }) => {
                metadata.link_count += 1;
            }
            Event::Start(Tag::Image { .. }) => {
                metadata.image_count += 1;
            }
            Event::Start(Tag::CodeBlock(_)) => {
                metadata.code_block_count += 1;
            }
            Event::Start(Tag::Table(_)) => {
                metadata.table_count += 1;
            }
            Event::Text(text) | Event::Code(text) => {
                metadata.word_count += text.split_whitespace().count();
            }
            _ => {}
        }
    }
    metadata
}

fn extract_headings_from_events(events: &[Event]) -> Vec<HeadingInfo> {
    let mut headings = Vec::new();
    let mut current_heading: Option<(u32, String, String)> = None;
    let mut in_heading = false;

    for event in events {
        match event {
            Event::Start(Tag::Heading { level, id, .. }) => {
                in_heading = true;
                current_heading = Some((
                    *level as u32,
                    id.as_ref().map(|s| s.to_string()).unwrap_or_default(),
                    String::new(),
                ));
            }
            Event::Text(text) | Event::Code(text) if in_heading => {
                if let Some((_, _, ref mut heading_text)) = current_heading {
                    heading_text.push_str(text);
                }
            }
            Event::End(TagEnd::Heading(_)) if in_heading => {
                if let Some((heading_level, heading_id, heading_text)) = current_heading.take() {
                    let id = if heading_id.is_empty() {
                        heading_text
                            .to_lowercase()
                            .replace(' ', "-")
                            .replace(|c: char| !c.is_alphanumeric() && c != '-', "")
                    } else {
                        heading_id
                    };
                    headings.push(HeadingInfo {
                        level: heading_level,
                        text: heading_text,
                        id,
                    });
                }
                in_heading = false;
            }
            _ => {}
        }
    }
    headings
}

fn extract_frontmatter_and_body(content: &str) -> (serde_json::Value, &str) {
    let (yaml_opt, body) = persistence::split_yaml_frontmatter(content);
    let frontmatter = yaml_opt
        .and_then(|yaml| serde_yaml::from_str::<serde_yaml::Value>(yaml).ok())
        .and_then(|val| match val {
            serde_yaml::Value::Mapping(map) => {
                serde_json::to_value(serde_yaml::Value::Mapping(map)).ok()
            }
            _ => None,
        })
        .unwrap_or_else(|| serde_json::json!({}));
    (frontmatter, body)
}
// ===== File I/O Commands =====

/// Validate that `path` is an absolute path and does not escape the app data root
/// via `..` segments. Returns the canonicalized, safe absolute path.
fn validate_file_path<R: Runtime>(
    app: &AppHandle<R>,
    path: &str,
) -> Result<std::path::PathBuf, String> {
    let path_buf = std::path::PathBuf::from(path);
    if !path_buf.is_absolute() {
        return Err("Path must be absolute".to_string());
    }

    // Reject any `..` component to prevent directory traversal outside the intended root.
    if path_buf
        .components()
        .any(|c| matches!(c, std::path::Component::ParentDir))
    {
        return Err("Path must not contain '..' segments".to_string());
    }

    let app_data = app_data_root(app)?;
    let canonical_root = app_data
        .canonicalize()
        .map_err(|e| format!("canonicalize app_data_dir: {e}"))?;

    // Resolve the deepest existing ancestor (catching symlink targets including dangling symlinks).
    let mut ancestor = Some(path_buf.as_path());
    let existing = loop {
        match ancestor {
            Some(p) if std::fs::symlink_metadata(p).is_ok() => break p,
            Some(p) => ancestor = p.parent(),
            None => return Err("Path is outside the app data directory".to_string()),
        }
    };

    let target = existing
        .canonicalize()
        .map_err(|_| "Path is outside the app data directory".to_string())?;

    if !target.starts_with(&canonical_root) {
        return Err("Path is outside the app data directory".to_string());
    }

    Ok(path_buf)
}

/// Read a text file as UTF-8.
#[tauri::command]
pub async fn read_file<R: Runtime>(
    app: AppHandle<R>,
    request: ReadFileRequest,
) -> Result<ReadFileResponse, String> {
    let path = validate_file_path(&app, &request.path)?;
    let contents = std::fs::read_to_string(&path).map_err(|e| format!("read file: {e}"))?;
    Ok(ReadFileResponse { contents })
}

/// Write text content to a file, creating parent directories as needed.
#[tauri::command]
pub async fn write_file<R: Runtime>(
    app: AppHandle<R>,
    request: WriteFileRequest,
) -> Result<WriteFileResponse, String> {
    let path = validate_file_path(&app, &request.path)?;
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| format!("create parent dirs: {e}"))?;
    }
    let bytes = request.contents.as_bytes();
    std::fs::write(&path, bytes).map_err(|e| format!("write file: {e}"))?;
    Ok(WriteFileResponse {
        bytes_written: bytes.len(),
    })
}

/// List entries in a directory.
#[tauri::command]
pub async fn list_files<R: Runtime>(
    app: AppHandle<R>,
    request: ListFilesRequest,
) -> Result<ListFilesResponse, String> {
    let path = validate_file_path(&app, &request.path)?;
    let metadata = std::fs::metadata(&path).map_err(|e| format!("metadata: {e}"))?;
    if !metadata.is_dir() {
        return Err("Path is not a directory".to_string());
    }

    let mut entries: Vec<FileEntry> = std::fs::read_dir(&path)
        .map_err(|e| format!("read dir: {e}"))?
        .filter_map(|entry| entry.ok())
        .map(|entry| {
            let file_name = entry.file_name();
            let name = file_name.to_string_lossy().to_string();
            let path = entry.path().to_string_lossy().to_string();
            let is_dir = entry.file_type().map(|ft| ft.is_dir()).unwrap_or(false);
            FileEntry { name, path, is_dir }
        })
        .collect();

    entries.sort_by(|a, b| a.name.cmp(&b.name));
    Ok(ListFilesResponse { entries })
}
