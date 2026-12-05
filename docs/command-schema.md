# Tauri Command Schema — KenarNevis

Typed IPC layer between the Rust backend and the web frontend. Every command is a
`#[tauri::command]` invoked via `@tauri-apps/api/core` `invoke`, returning
`Result<T, String>`. Events are emitted via `app.emit` with `AppEvent` payloads
and listened to on the frontend via `@tauri-apps/api/event` `listen`.

All command payload types live in `src-tauri/src/models/ipc.rs` (Rust) and are
manually synced to `frontend/src/types/ipc.ts` (TypeScript).

## Commands

### Notes

| Command | Request | Response | Notes |
|---------|---------|----------|-------|
| `create_note` | `CreateNoteRequest` | `Note` | Emits `note_created` |
| `get_note` | `{ id: Uuid }` | `Option<Note>` | |
| `list_notes` | — | `Vec<Note>` | |
| `update_note` | `UpdateNoteRequest` | `Note` | Emits `note_updated` |
| `delete_note` | `DeleteNoteRequest` | `()` | Emits `note_deleted` |

### Widgets / grid mutations

| Command | Request | Response | Notes |
|---------|---------|----------|-------|
| `add_widget` | `AddWidgetRequest` | `Widget` | Emits `widget_added` |
| `move_widget` | `MoveWidgetRequest` | `Widget` | Emits `widget_moved` |
| `resize_widget` | `ResizeWidgetRequest` | `Widget` | Emits `widget_resized` |
| `remove_widget` | `RemoveWidgetRequest` | `()` | Emits `widget_removed` |
| `list_widgets` | — | `Vec<Widget>` | |
| `get_grid_layout` | — | `GridLayout` | Current breakpoint layout |
| `save_grid_layout` | `SaveGridLayoutRequest` | `GridLayoutSidecar` | Emits `grid_layout_changed` |
| `load_grid_layout` | `LoadGridLayoutRequest` | `Option<Vec<WidgetCoordinates>>` | |
| `recalculate_grid` | `RecalculateGridRequest` | `GridLayout` | Emits `grid_layout_changed` + `breakpoint_changed` |

### File I/O

| Command | Request | Response | Notes |
|---------|---------|----------|-------|
| `read_file` | `ReadFileRequest` | `ReadFileResponse` | Path must be absolute; confined to app data dir |
| `write_file` | `WriteFileRequest` | `WriteFileResponse` | Creates parent dirs; confined to app data dir |
| `list_files` | `ListFilesRequest` | `ListFilesResponse` | Sorted by name |

### Fonts / settings / locale

| Command | Request | Response | Notes |
|---------|---------|----------|-------|
| `get_font_settings` | — | `FontSettings` | |
| `update_font_settings` | `UpdateFontSettingsRequest` | `FontSettings` | Emits `font_settings_changed` |
| `list_fonts` | — | `Vec<FontInfo>` | |
| `shape_text` | `ShapeTextRequest` | `ShapeTextResponse` | |
| `measure_text` | `MeasureTextRequest` | `MeasureTextResponse` | |
| `resolve_font_fallback` | `FontFallbackRequest` | `FontFallbackResponse` | |
| `get_current_breakpoint` | — | `Breakpoint` | |
| `set_breakpoint` | `Breakpoint` | `Breakpoint` | Emits `breakpoint_changed` + `grid_layout_changed` |
| `parse_markdown` | `ParseMarkdownRequest` | `ParseMarkdownResponse` | |
| `get_locale_settings` | — | `LocaleSettingsResponse` | |
| `update_locale_settings` | `UpdateLocaleSettingsRequest` | `LocaleSettingsResponse` | Emits `locale_settings_changed` + `settings_changed` |
| `format_date` | `FormatDateRequest` | `FormatDateResponse` | |
| `translate` | `TranslateRequest` | `TranslateResponse` | Fluent `en`/`fa` lookup |

### Events

| Event | Payload |
|-------|---------|
| `note_created` | `Note` |
| `note_updated` | `Note` |
| `note_deleted` | `string` (UUID) |
| `widget_added` | `Widget` |
| `widget_moved` | `{ widget_id: string; coordinates: GridCoordinates }` |
| `widget_resized` | `{ widget_id: string; coordinates: GridCoordinates }` |
| `widget_removed` | `string` (UUID) |
| `grid_layout_changed` | `GridLayout` |
| `font_settings_changed` | `FontSettings` |
| `breakpoint_changed` | `Breakpoint` |
| `locale_settings_changed` | `LocaleSettings` |
| `markdown_parsed` | `ParseMarkdownResponse` |
| `error` | `{ message: string }` |

## Security

File I/O commands validate the path before touching disk:

1. Path must be absolute.
2. No `..` components allowed.
3. Path must resolve inside the Tauri app data directory (`app_data_dir()`).

The `fs` Tauri plugin capability (`capabilities/default.json`, `core:default`)
gates additional filesystem access beyond these commands.
