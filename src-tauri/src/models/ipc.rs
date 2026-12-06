use crate::font::registry::FontStyle;
use crate::models::localization::{CalendarSystem, Locale, LocaleSettings, NumeralSystem};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use uuid::Uuid;
// ===== Core Domain Types =====

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct GridCoordinates {
    pub row_start: u32,
    pub col_start: u32,
    pub row_span: u32,
    pub col_span: u32,
}

impl GridCoordinates {
    pub fn new(row_start: u32, col_start: u32, row_span: u32, col_span: u32) -> Self {
        Self {
            row_start,
            col_start,
            row_span,
            col_span,
        }
    }

    /// Check if this coordinate overlaps with another
    pub fn overlaps(&self, other: &GridCoordinates) -> bool {
        let row_overlap = self.row_start < other.row_start + other.row_span
            && self.row_start + self.row_span > other.row_start;
        let col_overlap = self.col_start < other.col_start + other.col_span
            && self.col_start + self.col_span > other.col_start;
        row_overlap && col_overlap
    }

    /// Get the area covered by these coordinates
    pub fn area(&self) -> u32 {
        self.row_span * self.col_span
    }

    /// Get the bottom-right corner (exclusive)
    pub fn end_row(&self) -> u32 {
        self.row_start + self.row_span
    }

    pub fn end_col(&self) -> u32 {
        self.col_start + self.col_span
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Breakpoint {
    pub name: String,
    pub min_width: u32,
    pub column_count: u32,
}

impl Breakpoint {
    pub const MOBILE: &'static str = "mobile";
    pub const TABLET: &'static str = "tablet";
    pub const DESKTOP: &'static str = "desktop";
    pub const WIDE: &'static str = "wide";

    pub fn default_breakpoints() -> Vec<Breakpoint> {
        vec![
            Breakpoint {
                name: Self::MOBILE.to_string(),
                min_width: 0,
                column_count: 4,
            },
            Breakpoint {
                name: Self::TABLET.to_string(),
                min_width: 640,
                column_count: 8,
            },
            Breakpoint {
                name: Self::DESKTOP.to_string(),
                min_width: 1024,
                column_count: 12,
            },
            Breakpoint {
                name: Self::WIDE.to_string(),
                min_width: 1440,
                column_count: 16,
            },
        ]
    }

    pub fn from_width(width: u32) -> Breakpoint {
        let breakpoints = Self::default_breakpoints();
        breakpoints
            .into_iter()
            .rev()
            .find(|bp| width >= bp.min_width)
            .unwrap_or_else(|| Breakpoint {
                name: Self::MOBILE.to_string(),
                min_width: 0,
                column_count: 4,
            })
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum WidgetType {
    Note,
    NoteFragment,
    Embed,
    Callout,
    Mermaid,
    Math,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Widget {
    pub id: Uuid,
    pub note_id: Uuid,
    pub widget_type: WidgetType,
    // Per-breakpoint coordinates for responsive layout
    #[serde(default)]
    pub coordinates: HashMap<String, GridCoordinates>,
    pub fragment_id: Option<String>, // For NoteFragment type
    pub created_at: chrono::DateTime<chrono::Utc>,
    pub updated_at: chrono::DateTime<chrono::Utc>,
}

impl Widget {
    pub fn get_coordinates(&self, breakpoint_name: &str) -> Option<&GridCoordinates> {
        self.coordinates.get(breakpoint_name)
    }

    pub fn set_coordinates(&mut self, breakpoint_name: String, coords: GridCoordinates) {
        self.coordinates.insert(breakpoint_name, coords);
        self.updated_at = chrono::Utc::now();
    }

    pub fn remove_coordinates(&mut self, breakpoint_name: &str) {
        self.coordinates.remove(breakpoint_name);
        self.updated_at = chrono::Utc::now();
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Note {
    pub id: Uuid,
    pub title: String,
    pub content: String,
    pub frontmatter: serde_json::Value,
    pub created_at: chrono::DateTime<chrono::Utc>,
    pub updated_at: chrono::DateTime<chrono::Utc>,
    pub file_path: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct FontSettings {
    pub family: String,
    pub fallback_family: String,
    pub size: f32,
    pub weight: u16,
    pub line_height: f32,
    pub letter_spacing: f32,
    pub rtl_override: bool,
}

/// Schema version for settings persistence.
/// Bump this when the AppSettings shape or migration logic changes;
/// older on-disk settings are migrated up to this version on load.
pub const APP_SETTINGS_SCHEMA_VERSION: u32 = 1;

/// Global application settings persisted to the app config dir.
/// One file (settings.json) holds font, locale, and breakpoint settings.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct AppSettings {
    pub schema_version: u32,
    pub font_settings: FontSettings,
    pub locale_settings: LocaleSettings,
    pub current_breakpoint: Breakpoint,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            schema_version: APP_SETTINGS_SCHEMA_VERSION,
            font_settings: FontSettings {
                family: "Vazirmatn".to_string(),
                fallback_family: "Noto Sans Arabic".to_string(),
                size: 16.0,
                weight: 400,
                line_height: 1.6,
                letter_spacing: 0.0,
                rtl_override: true,
            },
            locale_settings: LocaleSettings::default(),
            current_breakpoint: Breakpoint {
                name: "desktop".to_string(),
                min_width: 1024,
                column_count: 12,
            },
        }
    }
}

/// Schema version for per-note grid sidecar persistence.
/// Bumped independently of app settings.
pub const GRID_LAYOUT_SCHEMA_VERSION: u32 = 1;

/// Application state managed by Tauri
pub struct AppState {
    pub notes: std::sync::RwLock<std::collections::HashMap<Uuid, Note>>,
    pub widgets: std::sync::RwLock<std::collections::HashMap<Uuid, Widget>>,
    pub font_settings: std::sync::RwLock<FontSettings>,
    pub font_registry: std::sync::RwLock<crate::font::FontRegistry>,
    pub current_breakpoint: std::sync::RwLock<Breakpoint>,
    pub locale_settings: std::sync::RwLock<LocaleSettings>,
    pub app_settings: std::sync::RwLock<AppSettings>,
    pub settings_commit_lock: std::sync::Mutex<()>,
    pub localization: crate::models::localization::LocalizationManager,
}

impl Default for AppState {
    fn default() -> Self {
        let font_registry = crate::font::FontRegistry::new();

        // Load bundled fonts
        load_bundled_fonts(&font_registry);

        Self {
            notes: std::sync::RwLock::new(std::collections::HashMap::new()),
            widgets: std::sync::RwLock::new(std::collections::HashMap::new()),
            font_settings: std::sync::RwLock::new(FontSettings {
                family: "Vazirmatn".to_string(),
                fallback_family: "Noto Sans Arabic".to_string(),
                size: 16.0,
                weight: 400,
                line_height: 1.6,
                letter_spacing: 0.0,
                rtl_override: true,
            }),
            font_registry: std::sync::RwLock::new(font_registry),
            current_breakpoint: std::sync::RwLock::new(Breakpoint {
                name: "desktop".to_string(),
                min_width: 1024,
                column_count: 12,
            }),
            locale_settings: std::sync::RwLock::new(LocaleSettings::default()),
            app_settings: std::sync::RwLock::new(AppSettings::default()),
            settings_commit_lock: std::sync::Mutex::new(()),
            localization: crate::models::localization::LocalizationManager::default(),
        }
    }
}

/// Load bundled SIL OFL-1.1 fonts into the registry.
fn load_bundled_fonts(registry: &crate::font::FontRegistry) {
    let bundled: [(&str, u16, &[u8]); 3] = [
        (
            "Vazirmatn",
            400,
            include_bytes!("../../fonts/Vazirmatn-Variable.ttf"),
        ),
        (
            "Noto Nastaliq Urdu",
            400,
            include_bytes!("../../fonts/NotoNastaliqUrdu-Regular.ttf"),
        ),
        (
            "Noto Sans",
            400,
            include_bytes!("../../fonts/NotoSans-Regular.ttf"),
        ),
    ];

    for (family, weight, bytes) in bundled {
        if let Err(e) = registry.load_font(family, weight, FontStyle::Normal, bytes.to_vec(), None)
        {
            tracing::warn!("failed to load bundled font {family}: {e}");
        }
    }
}

// ===== Grid Layout & Persistence =====

/// Complete grid layout for a specific breakpoint
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GridLayout {
    pub breakpoint: Breakpoint,
    pub widgets: Vec<Widget>,
}

/// Sidecar JSON structure for persisting grid layout per note
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GridLayoutSidecar {
    pub note_id: Uuid,
    /// Schema version of the sidecar format; migrated on read/write.
    #[serde(default)]
    pub schema_version: u32,
    /// Per-breakpoint widget coordinates
    pub layouts: HashMap<String, Vec<WidgetCoordinates>>,
    pub updated_at: chrono::DateTime<chrono::Utc>,
}

impl GridLayoutSidecar {
    pub fn new(note_id: Uuid) -> Self {
        Self {
            note_id,
            schema_version: GRID_LAYOUT_SCHEMA_VERSION,
            layouts: HashMap::new(),
            updated_at: chrono::Utc::now(),
        }
    }
    pub fn set_layout(&mut self, breakpoint_name: String, widgets: Vec<WidgetCoordinates>) {
        self.layouts.insert(breakpoint_name, widgets);
        self.updated_at = chrono::Utc::now();
    }

    pub fn get_layout(&self, breakpoint_name: &str) -> Option<&Vec<WidgetCoordinates>> {
        self.layouts.get(breakpoint_name)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct WidgetCoordinates {
    pub widget_id: Uuid,
    pub widget_type: WidgetType,
    pub coordinates: GridCoordinates,
    pub fragment_id: Option<String>,
}

// ===== Command Payloads =====

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateNoteRequest {
    pub title: String,
    pub content: String,
    pub frontmatter: Option<serde_json::Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateNoteRequest {
    pub id: Uuid,
    pub title: Option<String>,
    pub content: Option<String>,
    pub frontmatter: Option<serde_json::Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeleteNoteRequest {
    pub id: Uuid,
}

// Per-breakpoint widget move/resize requests
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MoveWidgetRequest {
    pub widget_id: Uuid,
    pub breakpoint: String,
    pub coordinates: GridCoordinates,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ResizeWidgetRequest {
    pub widget_id: Uuid,
    pub breakpoint: String,
    pub coordinates: GridCoordinates,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoveWidgetRequest {
    pub widget_id: Uuid,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AddWidgetRequest {
    pub note_id: Uuid,
    pub widget_type: WidgetType,
    pub breakpoint: String,
    pub coordinates: GridCoordinates,
    pub fragment_id: Option<String>,
}

// ===== Grid Persistence Commands =====

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SaveGridLayoutRequest {
    pub note_id: Uuid,
    pub breakpoint: String,
    pub widgets: Vec<WidgetCoordinates>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LoadGridLayoutRequest {
    pub note_id: Uuid,
    pub breakpoint: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RecalculateGridRequest {
    pub note_id: Uuid,
    pub from_breakpoint: String,
    pub to_breakpoint: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateFontSettingsRequest {
    pub settings: FontSettings,
}

// ===== Font Shaping Commands =====

// ===== Font Shaping Commands =====

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ShapeTextRequest {
    pub text: String,
    pub font_family: String,
    pub font_size: f32,
    pub font_weight: u16,
    pub font_style: FontStyle,
    pub fallback_families: Vec<String>,
    pub rtl_override: Option<bool>,
    pub language: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MeasureTextRequest {
    pub text: String,
    pub font_family: String,
    pub font_size: f32,
    pub font_weight: u16,
    pub font_style: FontStyle,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FontFallbackRequest {
    pub text: String,
    pub primary_font: String,
    pub font_size: f32,
    pub font_weight: u16,
}

// ===== Localization Commands =====

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GetLocaleSettingsRequest {}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateLocaleSettingsRequest {
    pub settings: LocaleSettings,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LocaleSettingsResponse {
    pub locale: Locale,
    pub numeral_system: NumeralSystem,
    pub calendar_system: CalendarSystem,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FormatDateRequest {
    pub timestamp: i64,         // Unix timestamp
    pub format: Option<String>, // "short" | "long" | custom
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FormatDateResponse {
    pub formatted: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TranslateRequest {
    pub key: String,
    pub locale: Option<Locale>,
    pub args: Option<HashMap<String, String>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TranslateResponse {
    pub value: String,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ParseMarkdownRequest {
    pub content: String,
    pub extensions: Vec<String>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ParseMarkdownResponse {
    pub html: String,
    pub frontmatter: serde_json::Value,
    pub headings: Vec<HeadingInfo>,
    pub math_blocks: Vec<MathBlock>,
    pub mermaid_blocks: Vec<MermaidBlock>,
    pub callout_blocks: Vec<CalloutBlock>,
    pub ast_metadata: AstMetadata,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MathBlock {
    pub display: bool,
    pub latex: String,
    pub position: Option<SourcePosition>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MermaidBlock {
    pub code: String,
    pub position: Option<SourcePosition>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CalloutBlock {
    pub kind: CalloutKind,
    pub title: Option<String>,
    pub content: String,
    pub position: Option<SourcePosition>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum CalloutKind {
    Note,
    Tip,
    Important,
    Warning,
    Caution,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SourcePosition {
    pub start: usize,
    pub end: usize,
    pub line: usize,
    pub column: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct AstMetadata {
    pub word_count: usize,
    pub heading_count: usize,
    pub link_count: usize,
    pub image_count: usize,
    pub code_block_count: usize,
    pub table_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HeadingInfo {
    pub level: u32,
    pub text: String,
    pub id: String,
}
// ===== File I/O Command Payloads =====

/// Request to read a text file. Path must be an absolute path.
///
/// # Security
/// Paths are validated: absolute paths required, no `..` traversal beyond the
/// app data root. See `fs` plugin capability for directory allowlist behavior.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ReadFileRequest {
    pub path: String,
}

/// Response to read_file: raw file contents as a UTF-8 string.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ReadFileResponse {
    pub contents: String,
}

/// Request to write text content to a file.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WriteFileRequest {
    pub path: String,
    pub contents: String,
}

/// Response to write_file.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WriteFileResponse {
    pub bytes_written: usize,
}

/// Request to list entries in a directory.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ListFilesRequest {
    pub path: String,
}

/// A single directory entry returned by list_files.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileEntry {
    pub name: String,
    pub path: String,
    pub is_dir: bool,
}

/// Response to list_files.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ListFilesResponse {
    pub entries: Vec<FileEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "type", content = "payload", rename_all = "snake_case")]
pub enum AppEvent {
    NoteCreated(Note),
    NoteUpdated(Note),
    NoteDeleted(Uuid),
    WidgetAdded(Widget),
    WidgetMoved {
        widget_id: Uuid,
        coordinates: GridCoordinates,
    },
    WidgetResized {
        widget_id: Uuid,
        coordinates: GridCoordinates,
    },
    WidgetRemoved(Uuid),
    GridLayoutChanged(GridLayout),
    FontSettingsChanged(FontSettings),
    BreakpointChanged(Breakpoint),
    LocaleSettingsChanged(LocaleSettings),
    SettingsChanged(AppSettings),
    MarkdownParsed(ParseMarkdownResponse),
    Error {
        message: String,
    },
}
impl AppEvent {
    pub fn event_name(&self) -> &'static str {
        match self {
            AppEvent::NoteCreated(_) => "note_created",
            AppEvent::NoteUpdated(_) => "note_updated",
            AppEvent::NoteDeleted(_) => "note_deleted",
            AppEvent::WidgetAdded(_) => "widget_added",
            AppEvent::WidgetMoved { .. } => "widget_moved",
            AppEvent::WidgetResized { .. } => "widget_resized",
            AppEvent::WidgetRemoved(_) => "widget_removed",
            AppEvent::GridLayoutChanged(_) => "grid_layout_changed",
            AppEvent::FontSettingsChanged(_) => "font_settings_changed",
            AppEvent::BreakpointChanged(_) => "breakpoint_changed",
            AppEvent::LocaleSettingsChanged(_) => "locale_settings_changed",
            AppEvent::SettingsChanged(_) => "settings_changed",
            AppEvent::MarkdownParsed(_) => "markdown_parsed",
            AppEvent::Error { .. } => "error",
        }
    }
}

// ===== TypeScript generation helper =====

/// This module documents the TypeScript types that should be generated
/// from these Rust types. Use `ts-rs` or manual sync for the frontend.
///
/// ```typescript
/// // frontend/src/types/ipc.ts
/// export interface GridCoordinates {
///   row_start: number;
///   col_start: number;
///   row_span: number;
///   col_span: number;
/// }
///
/// export interface Breakpoint {
///   name: string;
///   min_width: number;
///   column_count: number;
/// }
///
/// export type WidgetType = 'note' | 'note_fragment' | 'embed' | 'callout' | 'mermaid' | 'math';
///
/// export interface GridCoordinates {
///   row_start: number;
///   col_start: number;
///   row_span: number;
///   col_span: number;
/// }
///
/// export interface Breakpoint {
///   name: string;
///   min_width: number;
///   column_count: number;
/// }
///
/// export interface Widget {
///   id: string; // UUID
///   note_id: string; // UUID
///   widget_type: WidgetType;
///   // Per-breakpoint coordinates
///   coordinates: Record<string, GridCoordinates>;
///   fragment_id?: string;
///   created_at: string; // ISO 8601
///   updated_at: string; // ISO 8601
/// }
///
/// export interface Note {
///   id: string; // UUID
///   title: string;
///   content: string;
///   frontmatter: Record<string, unknown>;
///   created_at: string;
///   updated_at: string;
///   file_path?: string;
/// }
///
/// export interface FontSettings {
///   family: string;
///   fallback_family: string;
///   size: number;
///   weight: number;
///   line_height: number;
///   letter_spacing: number;
///   rtl_override: boolean;
/// }
///
/// export interface GridLayout {
///   breakpoint: Breakpoint;
///   widgets: Widget[];
/// }
///
/// export interface GridLayoutSidecar {
///   note_id: string; // UUID
///   layouts: Record<string, WidgetCoordinates[]>;
///   updated_at: string; // ISO 8601
/// }
///
/// export interface WidgetCoordinates {
///   widget_id: string; // UUID
///   widget_type: WidgetType;
///   coordinates: GridCoordinates;
///   fragment_id?: string;
/// }
///
/// export interface Note {
///   id: string; // UUID
///   title: string;
///   content: string;
///   frontmatter: Record<string, unknown>;
///   created_at: string;
///   updated_at: string;
///   file_path?: string;
/// }
///
/// export interface FontSettings {
///   family: string;
///   fallback_family: string;
///   size: number;
///   weight: number;
///   line_height: number;
///   letter_spacing: number;
///   rtl_override: boolean;
/// }
///
/// export interface GridLayout {
///   breakpoint: Breakpoint;
///   widgets: Widget[];
/// }
///
/// export type AppEvent =
///   | { type: 'note_created'; payload: Note }
///   | { type: 'note_updated'; payload: Note }
///   | { type: 'note_deleted'; payload: string }
///   | { type: 'widget_added'; payload: Widget }
///   | { type: 'widget_moved'; payload: { widget_id: string; coordinates: GridCoordinates } }
///   | { type: 'widget_resized'; payload: { widget_id: string; coordinates: GridCoordinates } }
///   | { type: 'widget_removed'; payload: string }
///   | { type: 'grid_layout_changed'; payload: GridLayout }
///   | { type: 'font_settings_changed'; payload: FontSettings }
///   | { type: 'breakpoint_changed'; payload: Breakpoint }
///   | { type: 'markdown_parsed'; payload: ParseMarkdownResponse }
///   | { type: 'error'; payload: { message: string } };
///
/// export interface ParseMarkdownResponse {
///   html: string;
///   frontmatter: Record<string, unknown>;
///   headings: HeadingInfo[];
/// }
///
/// export interface HeadingInfo {
///   level: number;
///   text: string;
///   id: string;
/// }
///
/// ```

#[cfg(doc)]
mod typescript_types {}
