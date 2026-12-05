use crate::models::*;
use crate::settings;
use chrono::NaiveDate;
use comrak::{ComrakOptions, ComrakParseOptions, ComrakRenderOptions, markdown_to_html};
use jalali_calendar::JalaliDate;
use pulldown_cmark::{BlockQuoteKind, CodeBlockKind, Event, Options, Parser, Tag, TagEnd, html};
use tauri::{AppHandle, Emitter, Manager, State};
use uuid::Uuid;

// ===== Helper Functions =====

fn emit_event(app: &AppHandle, event: AppEvent) {
    let _ = app.emit(event.event_name(), &event);
}

/// Directory for per-note grid sidecar JSON files.
fn sidecar_dir(app: &AppHandle) -> Result<std::path::PathBuf, String> {
    let dir = app
        .path()
        .app_data_dir()
        .map_err(|e| format!("app_data_dir: {e}"))?
        .join("grids");
    std::fs::create_dir_all(&dir).map_err(|e| format!("create grids dir: {e}"))?;
    Ok(dir)
}

pub fn sidecar_path(dir: &std::path::Path, note_id: Uuid) -> std::path::PathBuf {
    dir.join(format!("{note_id}.json"))
}

pub fn write_sidecar(dir: &std::path::Path, sidecar: &GridLayoutSidecar) -> Result<(), String> {
    let path = sidecar_path(dir, sidecar.note_id);
    let json =
        serde_json::to_string_pretty(sidecar).map_err(|e| format!("serialize sidecar: {e}"))?;
    std::fs::write(&path, json).map_err(|e| format!("write sidecar: {e}"))?;
    Ok(())
}

pub fn read_sidecar(
    dir: &std::path::Path,
    note_id: Uuid,
) -> Result<Option<GridLayoutSidecar>, String> {
    let path = sidecar_path(dir, note_id);
    match std::fs::read_to_string(&path) {
        Ok(content) => {
            let sidecar: GridLayoutSidecar =
                serde_json::from_str(&content).map_err(|e| format!("parse sidecar: {e}"))?;
            Ok(Some(sidecar))
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("read sidecar: {e}")),
    }
}

pub fn validate_grid_coordinates(
    coords: &GridCoordinates,
    breakpoint: &Breakpoint,
    existing_widgets: &[Widget],
    exclude_id: Option<Uuid>,
    breakpoint_name: &str,
) -> Result<(), String> {
    if coords.col_start + coords.col_span > breakpoint.column_count + 1 {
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
        let row_overlap = coords.row_start < w_coords.row_start + w_coords.row_span
            && coords.row_start + coords.row_span > w_coords.row_start;
        let col_overlap = coords.col_start < w_coords.col_start + w_coords.col_span
            && coords.col_start + coords.col_span > w_coords.col_start;
        if row_overlap && col_overlap {
            return Err("Widget overlaps with existing widget".to_string());
        }
    }
    Ok(())
}

// ===== Note Commands =====

#[tauri::command]
pub async fn create_note(
    app: AppHandle,
    state: State<'_, AppState>,
    request: CreateNoteRequest,
) -> Result<Note, String> {
    let now = chrono::Utc::now();
    let note = Note {
        id: Uuid::new_v4(),
        title: request.title,
        content: request.content,
        frontmatter: request.frontmatter.unwrap_or(serde_json::json!({})),
        created_at: now,
        updated_at: now,
        file_path: None,
    };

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
    Ok(state.notes.read().unwrap().values().cloned().collect())
}

#[tauri::command]
pub async fn update_note(
    app: AppHandle,
    state: State<'_, AppState>,
    request: UpdateNoteRequest,
) -> Result<Note, String> {
    let mut notes = state.notes.write().unwrap();
    let note = notes.get_mut(&request.id).ok_or("Note not found")?;

    if let Some(title) = request.title {
        note.title = title;
    }
    if let Some(content) = request.content {
        note.content = content;
    }
    if let Some(frontmatter) = request.frontmatter {
        note.frontmatter = frontmatter;
    }
    note.updated_at = chrono::Utc::now();

    let updated = note.clone();
    emit_event(&app, AppEvent::NoteUpdated(updated.clone()));
    Ok(updated)
}

#[tauri::command]
pub async fn delete_note(
    app: AppHandle,
    state: State<'_, AppState>,
    request: DeleteNoteRequest,
) -> Result<(), String> {
    let removed = state.notes.write().unwrap().remove(&request.id);
    if removed.is_some() {
        // Also remove associated widgets
        let mut widgets = state.widgets.write().unwrap();
        widgets.retain(|_, w| w.note_id != request.id);
        emit_event(&app, AppEvent::NoteDeleted(request.id));
        Ok(())
    } else {
        Err("Note not found".to_string())
    }
}

// ===== Widget Commands =====

#[tauri::command]
pub async fn add_widget(
    app: AppHandle,
    state: State<'_, AppState>,
    request: AddWidgetRequest,
) -> Result<Widget, String> {
    let mut widgets = state.widgets.write().unwrap();
    let breakpoint = state.current_breakpoint.read().unwrap().clone();
    let breakpoint_name = &request.breakpoint;

    // Check note exists
    if !state.notes.read().unwrap().contains_key(&request.note_id) {
        return Err("Note not found".to_string());
    }

    let existing: Vec<Widget> = widgets.values().cloned().collect();
    validate_grid_coordinates(
        &request.coordinates,
        &breakpoint,
        &existing,
        None,
        breakpoint_name,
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

    widget.set_coordinates(breakpoint_name.clone(), request.coordinates);

    widgets.insert(widget.id, widget.clone());
    emit_event(&app, AppEvent::WidgetAdded(widget.clone()));
    Ok(widget)
}

#[tauri::command]
pub async fn move_widget(
    app: AppHandle,
    state: State<'_, AppState>,
    request: MoveWidgetRequest,
) -> Result<Widget, String> {
    let new_coordinates = request.coordinates;
    let widget_id = request.widget_id;
    let breakpoint_name = &request.breakpoint;

    let mut widgets = state.widgets.write().unwrap();
    let breakpoint = state.current_breakpoint.read().unwrap().clone();

    // Collect existing widgets before mutable borrow
    let existing: Vec<Widget> = widgets.values().cloned().collect();
    validate_grid_coordinates(
        &new_coordinates,
        &breakpoint,
        &existing,
        Some(widget_id),
        breakpoint_name,
    )?;

    let widget = widgets.get_mut(&widget_id).ok_or("Widget not found")?;

    widget.set_coordinates(breakpoint_name.clone(), new_coordinates.clone());

    let updated = widget.clone();
    emit_event(
        &app,
        AppEvent::WidgetMoved {
            widget_id,
            coordinates: new_coordinates,
        },
    );
    Ok(updated)
}

#[tauri::command]
pub async fn resize_widget(
    app: AppHandle,
    state: State<'_, AppState>,
    request: ResizeWidgetRequest,
) -> Result<Widget, String> {
    let new_coordinates = request.coordinates;
    let widget_id = request.widget_id;
    let breakpoint_name = &request.breakpoint;

    let mut widgets = state.widgets.write().unwrap();
    let breakpoint = state.current_breakpoint.read().unwrap().clone();

    // Collect existing widgets before mutable borrow
    let existing: Vec<Widget> = widgets.values().cloned().collect();
    validate_grid_coordinates(
        &new_coordinates,
        &breakpoint,
        &existing,
        Some(widget_id),
        breakpoint_name,
    )?;

    let widget = widgets.get_mut(&widget_id).ok_or("Widget not found")?;

    widget.set_coordinates(breakpoint_name.clone(), new_coordinates.clone());

    let updated = widget.clone();
    emit_event(
        &app,
        AppEvent::WidgetResized {
            widget_id,
            coordinates: new_coordinates,
        },
    );
    Ok(updated)
}

#[tauri::command]
pub async fn remove_widget(
    app: AppHandle,
    state: State<'_, AppState>,
    request: RemoveWidgetRequest,
) -> Result<(), String> {
    let removed = state.widgets.write().unwrap().remove(&request.widget_id);
    if removed.is_some() {
        emit_event(&app, AppEvent::WidgetRemoved(request.widget_id));
        Ok(())
    } else {
        Err("Widget not found".to_string())
    }
}

#[tauri::command]
pub async fn list_widgets(state: State<'_, AppState>) -> Result<Vec<Widget>, String> {
    Ok(state.widgets.read().unwrap().values().cloned().collect())
}

#[tauri::command]
pub async fn get_grid_layout(state: State<'_, AppState>) -> Result<GridLayout, String> {
    let breakpoint = state.current_breakpoint.read().unwrap().clone();
    let widgets = state.widgets.read().unwrap().values().cloned().collect();
    Ok(GridLayout {
        breakpoint,
        widgets,
    })
}

// ===== Grid Persistence Commands =====

#[tauri::command]
pub async fn save_grid_layout(
    app: AppHandle,
    state: State<'_, AppState>,
    request: SaveGridLayoutRequest,
) -> Result<GridLayoutSidecar, String> {
    let grids_dir = sidecar_dir(&app)?;
    let mut sidecar = GridLayoutSidecar::new(request.note_id);
    sidecar.set_layout(request.breakpoint.clone(), request.widgets.clone());
    write_sidecar(&grids_dir, &sidecar)?;
    emit_event(
        &app,
        AppEvent::GridLayoutChanged(GridLayout {
            breakpoint: state.current_breakpoint.read().unwrap().clone(),
            widgets: state.widgets.read().unwrap().values().cloned().collect(),
        }),
    );
    Ok(sidecar)
}

#[tauri::command]
pub async fn load_grid_layout(
    app: AppHandle,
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
pub async fn recalculate_grid(
    app: AppHandle,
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
    let target_bp = Breakpoint::default_breakpoints()
        .into_iter()
        .find(|bp| bp.name == request.to_breakpoint)
        .ok_or("Target breakpoint not found")?;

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

    // Update widget coordinates for the target breakpoint
    let mut widgets_lock = state.widgets.write().unwrap();
    for wc in &recalculated {
        if let Some(widget) = widgets_lock.get_mut(&wc.widget_id) {
            widget.set_coordinates(request.to_breakpoint.clone(), wc.coordinates.clone());
        }
    }

    // Emit updated layout
    let layout = GridLayout {
        breakpoint: target_bp.clone(),
        widgets: state.widgets.read().unwrap().values().cloned().collect(),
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

    let mut placed = Vec::new();
    let column_count = target_breakpoint.column_count;

    for widget in sorted {
        let mut best_position = None;
        let mut best_row = u32::MAX;

        // Clamp col_span to target breakpoint's column count
        let clamped_col_span = widget.coordinates.col_span.min(column_count);

        // Try to place at each valid column position, starting from row 1
        for col_start in 1..=column_count.saturating_sub(clamped_col_span).max(1) {
            // Find the lowest row where this widget can fit at this column
            let mut row = 1;
            loop {
                let test_coords = GridCoordinates::new(
                    row,
                    col_start,
                    widget.coordinates.row_span,
                    clamped_col_span,
                );

                // Check collision with already placed widgets
                let collides = placed
                    .iter()
                    .any(|p: &WidgetCoordinates| test_coords.overlaps(&p.coordinates));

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
            GridCoordinates::new(
                placed.len() as u32 + 1,
                1,
                widget.coordinates.row_span,
                widget.coordinates.col_span.min(column_count),
            )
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
pub async fn update_font_settings(
    app: AppHandle,
    state: State<'_, AppState>,
    request: UpdateFontSettingsRequest,
) -> Result<FontSettings, String> {
    let mut app_settings = state.app_settings.write().unwrap();
    app_settings.font_settings = request.settings.clone();
    // Keep the legacy standalone field in sync.
    *state.font_settings.write().unwrap() = app_settings.font_settings.clone();
    drop(app_settings);
    settings::save(&app, &state.app_settings.read().unwrap().clone())?;
    emit_event(
        &app,
        AppEvent::SettingsChanged(state.app_settings.read().unwrap().clone()),
    );
    Ok(request.settings)
}
// ===== Settings Commands =====

#[tauri::command]
pub async fn get_settings(state: State<'_, AppState>) -> Result<AppSettings, String> {
    Ok(state.app_settings.read().unwrap().clone())
}

/// Reset settings to defaults and persist.
#[tauri::command]
pub async fn reset_settings(
    app: AppHandle,
    state: State<'_, AppState>,
) -> Result<AppSettings, String> {
    let defaults = AppSettings::default();
    *state.app_settings.write().unwrap() = defaults.clone();
    *state.font_settings.write().unwrap() = defaults.font_settings.clone();
    *state.locale_settings.write().unwrap() = defaults.locale_settings.clone();
    *state.current_breakpoint.write().unwrap() = defaults.current_breakpoint.clone();
    settings::save(&app, &defaults)?;
    emit_event(&app, AppEvent::SettingsChanged(defaults.clone()));
    Ok(defaults)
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
    Ok(crate::font::shaping::measure_text_internal(
        &registry, &request,
    )?)
}

#[tauri::command]
pub async fn resolve_font_fallback(
    state: State<'_, AppState>,
    request: FontFallbackRequest,
) -> Result<crate::font::shaping::FontFallbackResponse, String> {
    let registry = state.font_registry.read().unwrap();
    Ok(crate::font::shaping::resolve_font_fallback_internal(
        &registry, &request,
    )?)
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
pub async fn update_locale_settings(
    app: AppHandle,
    state: State<'_, AppState>,
    request: UpdateLocaleSettingsRequest,
) -> Result<LocaleSettingsResponse, String> {
    let mut app_settings = state.app_settings.write().unwrap();
    app_settings.locale_settings = request.settings.clone();
    // Keep the legacy standalone field in sync.
    *state.locale_settings.write().unwrap() = app_settings.locale_settings.clone();
    drop(app_settings);
    settings::save(&app, &state.app_settings.read().unwrap().clone())?;
    emit_event(
        &app,
        AppEvent::SettingsChanged(state.app_settings.read().unwrap().clone()),
    );
    Ok(LocaleSettingsResponse {
        locale: request.settings.locale,
        numeral_system: request.settings.numeral_system,
        calendar_system: request.settings.calendar_system,
    })
}

#[tauri::command]
pub async fn format_date(
    _app: AppHandle,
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
pub async fn set_breakpoint(
    app: AppHandle,
    state: State<'_, AppState>,
    breakpoint: Breakpoint,
) -> Result<Breakpoint, String> {
    let mut current = state.current_breakpoint.write().unwrap();
    *current = breakpoint.clone();
    drop(current);
    // Persist breakpoint in app settings.
    {
        let mut app_settings = state.app_settings.write().unwrap();
        app_settings.current_breakpoint = breakpoint.clone();
    }
    settings::save(&app, &state.app_settings.read().unwrap().clone())?;
    emit_event(
        &app,
        AppEvent::SettingsChanged(state.app_settings.read().unwrap().clone()),
    );
    emit_event(&app, AppEvent::BreakpointChanged(breakpoint.clone()));

    // Recalculate grid layout for new breakpoint
    let widgets = state.widgets.read().unwrap().values().cloned().collect();
    let layout = GridLayout {
        breakpoint: breakpoint.clone(),
        widgets,
    };
    emit_event(&app, AppEvent::GridLayoutChanged(layout));

    Ok(breakpoint)
}
// ===== Markdown Commands =====

#[tauri::command]
pub async fn parse_markdown(
    _app: AppHandle,
    _state: State<'_, AppState>,
    request: ParseMarkdownRequest,
) -> Result<ParseMarkdownResponse, String> {
    let mut options = Options::empty();
    options.insert(Options::ENABLE_TABLES);
    options.insert(Options::ENABLE_FOOTNOTES);
    options.insert(Options::ENABLE_STRIKETHROUGH);
    options.insert(Options::ENABLE_TASKLISTS);
    options.insert(Options::ENABLE_MATH);
    options.insert(Options::ENABLE_GFM); // Enables blockquote tags (callouts)
    options.insert(Options::ENABLE_DEFINITION_LIST);
    options.insert(Options::ENABLE_HEADING_ATTRIBUTES);

    let parser = Parser::new_ext(&request.content, options);

    // Collect events for AST metadata extraction
    let events: Vec<Event> = parser.collect();

    // Extract math blocks from events
    let math_blocks = extract_math_blocks(&events);

    // Extract mermaid blocks from events (fenced code blocks with language "mermaid")
    let mermaid_blocks = extract_mermaid_blocks(&events, &request.content);

    // Extract callout blocks from events (blockquote tags)
    let callout_blocks = extract_callout_blocks(&events, &request.content);

    // Extract AST metadata
    let ast_metadata = extract_ast_metadata(&events, &request.content);

    // Extract headings from events
    let headings = extract_headings_from_events(&events);

    // Generate HTML using pulldown-cmark
    let mut html_output = String::new();
    html::push_html(&mut html_output, events.into_iter());

    // Also use comrak for GFM features (tables, footnotes, etc.)
    let mut comrak_options = ComrakOptions::default();
    comrak_options.extension.table = true;
    comrak_options.extension.footnotes = true;
    comrak_options.extension.strikethrough = true;
    comrak_options.extension.tasklist = true;
    comrak_options.extension.math_dollars = true;
    comrak_options.extension.math_code = true;
    comrak_options.parse = ComrakParseOptions::default();
    comrak_options.render = ComrakRenderOptions::default();
    let comrak_html = markdown_to_html(&request.content, &comrak_options);

    // Extract frontmatter (simple YAML at start)
    let frontmatter = extract_frontmatter(&request.content);

    Ok(ParseMarkdownResponse {
        html: comrak_html,
        frontmatter,
        headings,
        math_blocks,
        mermaid_blocks,
        callout_blocks,
        ast_metadata,
    })
}

fn extract_math_blocks(events: &[Event]) -> Vec<MathBlock> {
    let mut math_blocks = Vec::new();
    for event in events {
        match event {
            Event::InlineMath(latex) => {
                math_blocks.push(MathBlock {
                    display: false,
                    latex: latex.to_string(),
                    position: None, // pulldown-cmark doesn't provide position in events directly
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

fn extract_mermaid_blocks(events: &[Event], _content: &str) -> Vec<MermaidBlock> {
    let mut mermaid_blocks = Vec::new();
    let mut in_mermaid_block = false;
    let mut mermaid_code = String::new();

    for event in events {
        match event {
            Event::Start(Tag::CodeBlock(CodeBlockKind::Fenced(lang))) => {
                if lang.to_string().to_lowercase() == "mermaid" {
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

fn extract_callout_blocks(events: &[Event], _content: &str) -> Vec<CalloutBlock> {
    let mut callout_blocks = Vec::new();
    let mut in_blockquote = false;
    let mut callout_kind: Option<CalloutKind> = None;
    let mut callout_title: Option<String> = None;
    let mut callout_content = String::new();
    let mut paragraph_depth = 0;

    for event in events {
        match event {
            Event::Start(Tag::BlockQuote(Some(kind))) => {
                in_blockquote = true;
                callout_kind = match kind {
                    BlockQuoteKind::Note => Some(CalloutKind::Note),
                    BlockQuoteKind::Tip => Some(CalloutKind::Tip),
                    BlockQuoteKind::Important => Some(CalloutKind::Important),
                    BlockQuoteKind::Warning => Some(CalloutKind::Warning),
                    BlockQuoteKind::Caution => Some(CalloutKind::Caution),
                };
                callout_content.clear();
                callout_title = None;
                paragraph_depth = 0;
            }
            Event::Start(Tag::Paragraph) if in_blockquote && callout_kind.is_some() => {
                paragraph_depth += 1;
            }
            Event::Text(text) if in_blockquote && callout_kind.is_some() && paragraph_depth > 0 => {
                if paragraph_depth == 1 && callout_title.is_none() && !text.trim().is_empty() {
                    // First paragraph in blockquote might be the title
                    callout_title = Some(text.to_string());
                } else {
                    if !callout_content.is_empty() {
                        callout_content.push('\n');
                    }
                    callout_content.push_str(text);
                }
            }
            Event::End(TagEnd::Paragraph) if in_blockquote && callout_kind.is_some() => {
                paragraph_depth -= 1;
            }
            Event::End(TagEnd::BlockQuote(_)) if in_blockquote => {
                if let Some(kind) = callout_kind.take() {
                    callout_blocks.push(CalloutBlock {
                        kind,
                        title: callout_title.take(),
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
fn extract_ast_metadata(events: &[Event], _content: &str) -> AstMetadata {
    let mut metadata = AstMetadata::default();
    let mut _in_code_block = false;
    let mut _in_table = false;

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
                _in_code_block = true;
                metadata.code_block_count += 1;
            }
            Event::End(TagEnd::CodeBlock) => {
                _in_code_block = false;
            }
            Event::Start(Tag::Table(_)) => {
                _in_table = true;
                metadata.table_count += 1;
            }
            Event::End(TagEnd::Table) => {
                _in_table = false;
            }
            Event::Text(text) => {
                // Rough word count - split by whitespace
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
            Event::Text(text) if in_heading => {
                if let Some((_, _, ref mut heading_text)) = current_heading {
                    heading_text.push_str(text);
                }
            }
            Event::End(TagEnd::Heading(level)) if in_heading => {
                if let Some((heading_level, heading_id, heading_text)) = current_heading.take() {
                    // Generate ID if not present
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

fn extract_frontmatter(content: &str) -> serde_json::Value {
    if content.starts_with("---") {
        if let Some(end) = content[3..].find("---") {
            let yaml_str = &content[3..3 + end];
            if let Ok(value) = serde_yaml::from_str(yaml_str) {
                return value;
            }
        }
    }
    serde_json::json!({})
}
// ===== File I/O Commands =====

/// Validate that `path` is an absolute path and does not escape the app data root
/// via `..` segments. Returns the canonicalized, safe absolute path.
fn validate_file_path(app: &AppHandle, path: &str) -> Result<std::path::PathBuf, String> {
    let path_buf = std::path::PathBuf::from(path);
    if !path_buf.is_absolute() {
        return Err("Path must be absolute".to_string());
    }

    // Reject any `..` component to prevent directory traversal outside the intended root.
    if path_buf.iter().any(|c| c == "..") {
        return Err("Path must not contain '..' segments".to_string());
    }

    let app_data = app
        .path()
        .app_data_dir()
        .map_err(|e| format!("app_data_dir: {e}"))?;
    let canonical_root = app_data
        .canonicalize()
        .or_else(|_| std::fs::create_dir_all(&app_data).map(|_| app_data.clone()))
        .map_err(|e| format!("canonicalize app_data_dir: {e}"))?;

    // canonicalize the target if it exists; otherwise resolve the parent.
    let target = if path_buf.exists() {
        path_buf
            .canonicalize()
            .map_err(|e| format!("canonicalize path: {e}"))?
    } else {
        let parent = path_buf.parent().unwrap_or(path_buf.as_path());
        parent
            .canonicalize()
            .map_err(|e| format!("canonicalize parent: {e}"))?
    };

    if !target.starts_with(&canonical_root) {
        return Err("Path is outside the app data directory".to_string());
    }

    Ok(path_buf)
}

/// Read a text file as UTF-8.
#[tauri::command]
pub async fn read_file(
    app: AppHandle,
    request: ReadFileRequest,
) -> Result<ReadFileResponse, String> {
    let path = validate_file_path(&app, &request.path)?;
    let contents = std::fs::read_to_string(&path).map_err(|e| format!("read file: {e}"))?;
    Ok(ReadFileResponse { contents })
}

/// Write text content to a file, creating parent directories as needed.
#[tauri::command]
pub async fn write_file(
    app: AppHandle,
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
pub async fn list_files(
    app: AppHandle,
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
