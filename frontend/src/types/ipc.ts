export interface GridCoordinates {
  row_start: number;
  col_start: number;
  row_span: number;
  col_span: number;
}

export interface Breakpoint {
  name: string;
  min_width: number;
  column_count: number;
}

export type WidgetType = 'note' | 'note_fragment' | 'embed' | 'callout' | 'mermaid' | 'math';

export interface Widget {
  id: string; // UUID
  note_id: string; // UUID
  widget_type: WidgetType;
  coordinates: Record<string, GridCoordinates>;
  fragment_id?: string | null;
  created_at: string; // ISO 8601
  updated_at: string; // ISO 8601
}

export interface Note {
  id: string; // UUID
  title: string;
  content: string;
  frontmatter: Record<string, unknown>;
  created_at: string;
  updated_at: string;
  file_path?: string | null;
}

export interface FontSettings {
  family: string;
  fallback_family: string;
  size: number;
  weight: number;
  line_height: number;
  letter_spacing: number;
  rtl_override: boolean;
}

export interface AppSettings {
  schema_version: number;
  font_settings: FontSettings;
  locale_settings: LocaleSettings;
  current_breakpoint: Breakpoint;
}

export interface GridLayout {
  breakpoint: Breakpoint;
  widgets: Widget[];
}

export interface GridLayoutSidecar {
  note_id: string; // UUID
  schema_version: number;
  layouts: Record<string, WidgetCoordinates[]>;
  updated_at: string; // ISO 8601
}

export interface WidgetCoordinates {
  widget_id: string;
  widget_type: WidgetType;
  coordinates: GridCoordinates;
  fragment_id?: string | null;
}

export type AppEvent =
  | { type: 'note_created'; payload: Note }
  | { type: 'note_updated'; payload: Note }
  | { type: 'note_deleted'; payload: string }
  | { type: 'widget_added'; payload: Widget }
  | { type: 'widget_moved'; payload: { widget_id: string; coordinates: GridCoordinates } }
  | { type: 'widget_resized'; payload: { widget_id: string; coordinates: GridCoordinates } }
  | { type: 'widget_removed'; payload: string }
  | { type: 'grid_layout_changed'; payload: GridLayout }
  | { type: 'font_settings_changed'; payload: FontSettings }
  | { type: 'breakpoint_changed'; payload: Breakpoint }
  | { type: 'locale_settings_changed'; payload: LocaleSettings }
  | { type: 'settings_changed'; payload: AppSettings }
  | { type: 'markdown_parsed'; payload: ParseMarkdownResponse }
  | { type: 'error'; payload: { message: string } };

export type CalloutKind = 'note' | 'tip' | 'important' | 'warning' | 'caution';

export interface SourcePosition {
  start: number;
  end: number;
  line: number;
  column: number;
}

export interface MathBlock {
  display: boolean;
  latex: string;
  position?: SourcePosition | null;
}

export interface MermaidBlock {
  code: string;
  position?: SourcePosition | null;
}

export interface CalloutBlock {
  kind: CalloutKind;
  title?: string | null;
  content: string;
  position?: SourcePosition | null;
}

export interface AstMetadata {
  word_count: number;
  heading_count: number;
  link_count: number;
  image_count: number;
  code_block_count: number;
  table_count: number;
}

export interface ParseMarkdownResponse {
  html: string;
  frontmatter: Record<string, unknown>;
  headings: HeadingInfo[];
  math_blocks: MathBlock[];
  mermaid_blocks: MermaidBlock[];
  callout_blocks: CalloutBlock[];
  ast_metadata: AstMetadata;
}

export interface HeadingInfo {
  level: number;
  text: string;
  id: string;
}

// Command request/response types
export interface CreateNoteRequest {
  title: string;
  content: string;
  frontmatter?: Record<string, unknown> | null;
}

export interface UpdateNoteRequest {
  id: string;
  title?: string | null;
  content?: string | null;
  frontmatter?: Record<string, unknown> | null;
}

export interface DeleteNoteRequest {
  id: string;
}

export interface MoveWidgetRequest {
  widget_id: string;
  breakpoint: string;
  coordinates: GridCoordinates;
}

export interface ResizeWidgetRequest {
  widget_id: string;
  breakpoint: string;
  coordinates: GridCoordinates;
}

export interface AddWidgetRequest {
  note_id: string;
  widget_type: WidgetType;
  breakpoint: string;
  coordinates: GridCoordinates;
  fragment_id?: string | null;
}

export interface RemoveWidgetRequest {
  widget_id: string;
}

export interface SaveGridLayoutRequest {
  note_id: string;
  breakpoint: string;
  widgets: WidgetCoordinates[];
}

export interface LoadGridLayoutRequest {
  note_id: string;
  breakpoint: string;
}

export interface RecalculateGridRequest {
  note_id: string;
  from_breakpoint: string;
  to_breakpoint: string;
}

export interface UpdateFontSettingsRequest {
  settings: FontSettings;
}

// Font shaping types
export type FontStyle = 'normal' | 'italic' | 'oblique';

export interface FontInfo {
  family: string;
  weight: number;
  style: FontStyle;
  path?: string | null;
}

export interface ShapeTextRequest {
  text: string;
  font_family: string;
  font_size: number;
  font_weight: number;
  font_style: FontStyle;
  fallback_families: string[];
  rtl_override?: boolean | null;
  language?: string | null;
}

export interface GlyphInfo {
  glyph_id: number;
  cluster: number;
}

export interface GlyphPosition {
  x_advance: number;
  y_advance: number;
  x_offset: number;
  y_offset: number;
}

export interface GlyphRun {
  glyphs: GlyphInfo[];
  positions: GlyphPosition[];
  text_range: [number, number];
  direction: 'ltr' | 'rtl' | 'ttb' | 'btt';
  script: string;
  font_family: string;
}

export interface TextBounds {
  width: number;
  height: number;
  ascender: number;
  descender: number;
  leading: number;
}

export interface ShapeTextResponse {
  runs: GlyphRun[];
  bounds: TextBounds;
}

export interface MeasureTextRequest {
  text: string;
  font_family: string;
  font_size: number;
  font_weight: number;
  font_style: FontStyle;
}

export interface MeasureTextResponse {
  width: number;
  height: number;
  ascender: number;
  descender: number;
}

export interface FontFallbackRequest {
  text: string;
  primary_font: string;
  font_size: number;
  font_weight: number;
}

export interface FallbackRun {
  text_range: [number, number];
  font_family: string;
  direction: 'ltr' | 'rtl' | 'ttb' | 'btt';
  script: string;
}

export interface FontFallbackResponse {
  runs: FallbackRun[];
}

export interface ParseMarkdownRequest {
  content: string;
  extensions: string[];
}

// Localization types
export type Locale = 'en' | 'fa';
export type NumeralSystem = 'latin' | 'arabic-indic';
export type CalendarSystem = 'gregorian' | 'jalali';

export interface LocaleSettings {
  locale: Locale;
  numeral_system: NumeralSystem;
  calendar_system: CalendarSystem;
}

export type GetLocaleSettingsRequest = Record<string, never>;

export interface UpdateLocaleSettingsRequest {
  settings: LocaleSettings;
}

export interface LocaleSettingsResponse {
  locale: Locale;
  numeral_system: NumeralSystem;
  calendar_system: CalendarSystem;
}

export interface FormatDateRequest {
  timestamp: number;
  format?: string | null;
}

export interface FormatDateResponse {
  formatted: string;
}

export interface TranslateRequest {
  key: string;
  locale?: Locale | null;
  args?: Record<string, string> | null;
}

export interface TranslateResponse {
  value: string;
}

// File I/O command types
export interface ReadFileRequest {
  path: string;
}

export interface ReadFileResponse {
  contents: string;
}

export interface WriteFileRequest {
  path: string;
  contents: string;
}

export interface WriteFileResponse {
  bytes_written: number;
}

export interface ListFilesRequest {
  path: string;
}

export interface FileEntry {
  name: string;
  path: string;
  is_dir: boolean;
}

export interface ListFilesResponse {
  entries: FileEntry[];
}
