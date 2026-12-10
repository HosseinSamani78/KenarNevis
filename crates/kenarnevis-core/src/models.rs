use serde::{Deserialize, Serialize};
use std::collections::HashMap;

pub const APP_SETTINGS_SCHEMA_VERSION: u32 = 3;
pub const VAULT_LAYOUT_SCHEMA_VERSION: u32 = 1;
pub const DEFAULT_SIDEBAR_WIDTH: f32 = 300.0;
pub const MIN_SIDEBAR_WIDTH: f32 = 220.0;
pub const MAX_SIDEBAR_WIDTH: f32 = 2000.0;
pub const DEFAULT_OPEN_BAR_VERTICAL_OFFSET: f32 = 0.5;

fn default_open_bar_vertical_offset() -> f32 {
    DEFAULT_OPEN_BAR_VERTICAL_OFFSET
}

fn default_edge_hover_reveal() -> bool {
    true
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum BlockEditMode {
    #[default]
    Rendered,
    MarkdownFormat,
}

impl BlockEditMode {
    pub fn toggled(self) -> Self {
        match self {
            BlockEditMode::Rendered => BlockEditMode::MarkdownFormat,
            BlockEditMode::MarkdownFormat => BlockEditMode::Rendered,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum AccentTint {
    #[default]
    #[serde(alias = "neutral")]
    None,
    #[serde(alias = "sky")]
    Blue,
    #[serde(alias = "rose")]
    Pink,
    #[serde(alias = "sage")]
    Green,
    Yellow,
    #[serde(alias = "violet")]
    Purple,
    #[serde(alias = "amber")]
    Orange,
    Gray,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum WritingDirection {
    #[default]
    Auto,
    RightToLeft,
    LeftToRight,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum EdgeSide {
    #[default]
    Right,
    Left,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum UiLocale {
    #[default]
    Fa,
    En,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum CalendarKind {
    #[default]
    Jalali,
    Gregorian,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum NumeralKind {
    #[default]
    Persian,
    Latin,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct FontPairing {
    pub persian_family: String,
    pub latin_family: String,
    pub font_size: f32,
    pub line_spacing: f32,
    pub writing_direction: WritingDirection,
}

impl Default for FontPairing {
    fn default() -> Self {
        Self {
            persian_family: "Dastkhat".to_string(),
            latin_family: "Dastkhat".to_string(),
            font_size: 14.5,
            line_spacing: 5.5,
            writing_direction: WritingDirection::Auto,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record, Default)]
pub struct BlockFontOverride {
    pub persian_family: Option<String>,
    pub latin_family: Option<String>,
    pub font_size: Option<f32>,
    pub writing_direction: Option<WritingDirection>,
}

impl BlockFontOverride {
    pub fn is_empty(&self) -> bool {
        self.persian_family.is_none()
            && self.latin_family.is_none()
            && self.font_size.is_none()
            && self.writing_direction.is_none()
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct AppSettings {
    pub schema_version: u32,
    pub vault_path: String,
    pub edge_side: EdgeSide,
    pub keep_sidebar_open: bool,
    pub show_open_bar: bool,
    pub sidebar_width: f32,
    #[serde(default)]
    pub sidebar_widths_by_display: HashMap<String, f32>,
    #[serde(default = "default_open_bar_vertical_offset")]
    pub open_bar_vertical_offset: f32,
    #[serde(default = "default_edge_hover_reveal")]
    pub edge_hover_reveal: bool,
    pub global_hotkey: String,
    pub default_edit_mode: BlockEditMode,
    pub ui_locale: UiLocale,
    pub calendar_kind: CalendarKind,
    pub numeral_kind: NumeralKind,
    pub font_pairing: FontPairing,
}

impl AppSettings {
    pub fn with_vault_path(vault_path: String) -> Self {
        Self {
            schema_version: APP_SETTINGS_SCHEMA_VERSION,
            vault_path,
            edge_side: EdgeSide::Right,
            keep_sidebar_open: false,
            show_open_bar: true,
            sidebar_width: DEFAULT_SIDEBAR_WIDTH,
            sidebar_widths_by_display: HashMap::new(),
            open_bar_vertical_offset: DEFAULT_OPEN_BAR_VERTICAL_OFFSET,
            edge_hover_reveal: true,
            global_hotkey: "opt+cmd+n".to_string(),
            default_edit_mode: BlockEditMode::Rendered,
            ui_locale: UiLocale::Fa,
            calendar_kind: CalendarKind::Jalali,
            numeral_kind: NumeralKind::Persian,
            font_pairing: FontPairing::default(),
        }
    }

    pub fn migrate(&mut self) {
        if self.schema_version < 3
            && self.font_pairing.persian_family == "Vazirmatn"
            && self.font_pairing.latin_family == "SF Pro Text"
        {
            self.font_pairing.persian_family = "Dastkhat".to_string();
            self.font_pairing.latin_family = "Dastkhat".to_string();
        }
        if self.schema_version < APP_SETTINGS_SCHEMA_VERSION {
            self.schema_version = APP_SETTINGS_SCHEMA_VERSION;
        }
        if !self.sidebar_width.is_finite() {
            self.sidebar_width = DEFAULT_SIDEBAR_WIDTH;
        }
        self.sidebar_width = self
            .sidebar_width
            .clamp(MIN_SIDEBAR_WIDTH, MAX_SIDEBAR_WIDTH);

        self.sidebar_widths_by_display
            .retain(|key, value| !key.trim().is_empty() && value.is_finite());
        for width in self.sidebar_widths_by_display.values_mut() {
            *width = width.clamp(MIN_SIDEBAR_WIDTH, MAX_SIDEBAR_WIDTH);
        }

        if !self.open_bar_vertical_offset.is_finite() {
            self.open_bar_vertical_offset = DEFAULT_OPEN_BAR_VERTICAL_OFFSET;
        }
        self.open_bar_vertical_offset = self.open_bar_vertical_offset.clamp(0.0, 1.0);

        self.font_pairing.font_size = self.font_pairing.font_size.clamp(10.0, 28.0);
        self.font_pairing.line_spacing = self.font_pairing.line_spacing.clamp(0.0, 20.0);
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum, Default)]
#[serde(rename_all = "snake_case")]
pub enum FolderSortOrder {
    #[default]
    Manual,
    Name,
    Modified,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct FolderSummary {
    pub id: String,
    pub name: String,
    pub order_index: u32,
    pub block_count: u32,
    pub pinned: bool,
    pub modified_at_ms: i64,
    pub folder_path: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct FileShortcut {
    pub id: String,
    pub display_name: String,
    pub original_path: String,
    pub is_image: bool,
    pub bookmark_data: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct NoteBlock {
    pub id: String,
    pub folder_id: String,
    pub title: String,
    pub markdown: String,
    pub plain_text: String,
    pub order_index: u32,
    pub pinned: bool,
    pub tint: AccentTint,
    pub edit_mode: BlockEditMode,
    pub font_override: Option<BlockFontOverride>,
    pub effective_direction: WritingDirection,
    pub created_at_ms: i64,
    pub updated_at_ms: i64,
    pub formatted_date: String,
    pub file_path: String,
    pub file_shortcuts: Vec<FileShortcut>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct LocalizedStrings {
    pub app_name: String,
    pub search_placeholder: String,
    pub new_block_label: String,
    pub new_folder_label: String,
    pub rename_folder_label: String,
    pub delete_folder_label: String,
    pub keep_open_label: String,
    pub auto_hide_label: String,
    pub settings_label: String,
    pub rendered_mode_label: String,
    pub markdown_mode_label: String,
    pub copy_plain_label: String,
    pub copy_markdown_label: String,
    pub pin_label: String,
    pub unpin_label: String,
    pub delete_label: String,
    pub empty_folder_title: String,
    pub empty_folder_hint: String,
    pub empty_search_title: String,
    pub settings_edge_label: String,
    pub settings_edge_right: String,
    pub settings_edge_left: String,
    pub settings_open_bar_label: String,
    pub settings_edge_hover_reveal_label: String,
    pub open_bar_accessibility_label: String,
    pub settings_language_label: String,
    pub settings_calendar_label: String,
    pub settings_numerals_label: String,
    pub settings_persian_font_label: String,
    pub settings_latin_font_label: String,
    pub settings_font_size_label: String,
    pub settings_line_spacing_label: String,
    pub settings_direction_label: String,
    pub settings_vault_label: String,
    pub settings_hotkey_label: String,
    pub search_button_label: String,
    pub clear_search_label: String,
    pub close_label: String,
    pub more_actions_label: String,
    pub reorder_label: String,
    pub menu_show_sidebar: String,
    pub menu_hide_sidebar: String,
    pub menu_pin_sidebar: String,
    pub menu_new_block: String,
    pub menu_quit: String,
    pub empty_folders_title: String,
    pub back_label: String,
    pub reveal_in_finder_label: String,
    pub sort_by_label: String,
    pub sort_manual_label: String,
    pub sort_name_label: String,
    pub sort_modified_label: String,
    pub delete_folder_confirm_title: String,
    pub delete_folder_confirm_message: String,
    pub move_to_trash_label: String,
    pub cancel_label: String,
    pub font_override_label: String,
    pub share_label: String,
    pub tint_label: String,
    pub duplicate_label: String,
    pub move_to_folder_label: String,
    pub new_folder_ellipsis_label: String,
    pub moved_to_prefix: String,
    pub moved_to_trash_toast: String,
    pub undo_label: String,
    pub missing_file_label: String,
    pub open_file_label: String,
    pub drop_here_label: String,
    pub choose_label: String,
    pub finder_label: String,
    pub reset_label: String,
    pub direction_auto_label: String,
    pub direction_rtl_label: String,
    pub direction_ltr_label: String,
    pub global_default_prefix: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct WorkspaceSnapshot {
    pub settings: AppSettings,
    pub folders: Vec<FolderSummary>,
    pub folder_sort_order: FolderSortOrder,
    pub active_folder_id: String,
    pub search_query: String,
    pub blocks: Vec<NoteBlock>,
    pub strings: LocalizedStrings,
    pub can_undo: bool,
}

#[derive(Debug, thiserror::Error, uniffi::Error, PartialEq, Eq)]
pub enum CoreError {
    #[error("Invalid input: {message}")]
    InvalidInput { message: String },
    #[error("Not found: {message}")]
    NotFound { message: String },
    #[error("Vault storage failure: {message}")]
    Storage { message: String },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum)]
pub enum MarkdownLineKind {
    Paragraph,
    Heading { level: u8 },
    Checklist { checked: bool, bullet: String },
    UnorderedList { bullet: String },
    OrderedList { number: u32 },
    Blockquote { depth: u8 },
    CodeFenceDelimiter,
    CodeFenceBody,
    Blank,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Enum)]
pub enum MarkdownInlineKind {
    Bold,
    Italic,
    Code,
    Highlight,
    Strikethrough,
    ColorSwatch { hex: String },
    Link { url: String },
    BareUrl { url: String },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct MarkdownInlineSpan {
    pub kind: MarkdownInlineKind,
    /// Full span in UTF-16 code units relative to document start (including delimiters).
    pub full_start: u32,
    pub full_len: u32,
    /// Visible content span in UTF-16 code units relative to document start (excluding delimiters).
    pub content_start: u32,
    pub content_len: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct MarkdownParsedLine {
    pub line_index: u32,
    pub kind: MarkdownLineKind,
    /// Full line range in UTF-16 code units relative to document start (excluding trailing `\n`).
    pub line_start: u32,
    pub line_len: u32,
    /// Leading indentation in spaces (tabs counted as 2 spaces).
    pub indent_spaces: u32,
    /// Leading block-syntax prefix range in UTF-16 code units (e.g. `- [ ] `, `### `, `> `, `1. `).
    pub prefix_start: u32,
    pub prefix_len: u32,
    /// Visible line content range after the block prefix in UTF-16 code units.
    pub content_start: u32,
    pub content_len: u32,
    /// Detected writing direction of this line (ignoring Markdown prefixes and leading inline code).
    pub detected_direction: WritingDirection,
    /// Inline formatting spans inside this line's content, ordered by `full_start`.
    pub spans: Vec<MarkdownInlineSpan>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, uniffi::Record)]
pub struct MarkdownDocumentSpans {
    pub lines: Vec<MarkdownParsedLine>,
}
