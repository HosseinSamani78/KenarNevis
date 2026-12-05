import { invoke } from '@tauri-apps/api/core';
import { listen as tauriListen } from '@tauri-apps/api/event';
import type {
  Note,
  Widget,
  WidgetCoordinates,
  FontSettings,
  GridLayout,
  Breakpoint,
  AppSettings,
  CreateNoteRequest,
  UpdateNoteRequest,
  DeleteNoteRequest,
  MoveWidgetRequest,
  ResizeWidgetRequest,
  AddWidgetRequest,
  RemoveWidgetRequest,
  SaveGridLayoutRequest,
  LoadGridLayoutRequest,
  RecalculateGridRequest,
  UpdateFontSettingsRequest,
  ParseMarkdownRequest,
  ParseMarkdownResponse,
  AppEvent,
  LocaleSettings,
  LocaleSettingsResponse,
  FormatDateRequest,
  FormatDateResponse,
  TranslateRequest,
  TranslateResponse,
  // File I/O types
  ReadFileRequest,
  ReadFileResponse,
  WriteFileRequest,
  WriteFileResponse,
  ListFilesRequest,
  ListFilesResponse,
  FontInfo,
  ShapeTextRequest,
  ShapeTextResponse,
  MeasureTextRequest,
  MeasureTextResponse,
  FontFallbackRequest,
  FontFallbackResponse,
} from '../types/ipc';

export async function createNote(request: CreateNoteRequest): Promise<Note> {
  return invoke('create_note', { request });
}

export async function getNote(id: string): Promise<Note | null> {
  return invoke('get_note', { id });
}

export async function listNotes(): Promise<Note[]> {
  return invoke('list_notes');
}

export async function updateNote(request: UpdateNoteRequest): Promise<Note> {
  return invoke('update_note', { request });
}

export async function deleteNote(request: DeleteNoteRequest): Promise<void> {
  return invoke('delete_note', { request });
}

// ===== Widgets =====

export async function addWidget(request: AddWidgetRequest): Promise<Widget> {
  return invoke('add_widget', { request });
}

export async function moveWidget(request: MoveWidgetRequest): Promise<Widget> {
  return invoke('move_widget', { request });
}

export async function resizeWidget(request: ResizeWidgetRequest): Promise<Widget> {
  return invoke('resize_widget', { request });
}

export async function removeWidget(request: RemoveWidgetRequest): Promise<void> {
  return invoke('remove_widget', { request });
}

export async function saveGridLayout(request: SaveGridLayoutRequest): Promise<void> {
  return invoke('save_grid_layout', { request });
}

export async function loadGridLayout(request: LoadGridLayoutRequest): Promise<WidgetCoordinates[]> {
  return invoke('load_grid_layout', { request });
}

export async function recalculateGrid(request: RecalculateGridRequest): Promise<GridLayout> {
  return invoke('recalculate_grid', { request });
}

export async function listWidgets(): Promise<Widget[]> {
  return invoke('list_widgets');
}


export async function getGridLayout(): Promise<GridLayout> {
  return invoke('get_grid_layout');
}

// ===== Font Settings =====

export async function getFontSettings(): Promise<FontSettings> {
  return invoke('get_font_settings');
}

export async function updateFontSettings(request: UpdateFontSettingsRequest): Promise<FontSettings> {
  return invoke('update_font_settings', { request });
}
export async function getSettings(): Promise<AppSettings> {
  return invoke('get_settings');
}

export async function resetSettings(): Promise<AppSettings> {
  return invoke('reset_settings');
}

// ===== Font Shaping =====

// ===== Font Shaping =====

export async function listFonts(): Promise<FontInfo[]> {
  return invoke('list_fonts');
}

export async function shapeText(request: ShapeTextRequest): Promise<ShapeTextResponse> {
  return invoke('shape_text', { request });
}

export async function measureText(request: MeasureTextRequest): Promise<MeasureTextResponse> {
  return invoke('measure_text', { request });
}

export async function resolveFontFallback(request: FontFallbackRequest): Promise<FontFallbackResponse> {
  return invoke('resolve_font_fallback', { request });
}

// ===== Breakpoints =====

export async function getCurrentBreakpoint(): Promise<Breakpoint> {
  return invoke('get_current_breakpoint');
}

export async function setBreakpoint(breakpoint: Breakpoint): Promise<Breakpoint> {
  return invoke('set_breakpoint', { breakpoint });
}

// ===== Markdown =====

export async function parseMarkdown(request: ParseMarkdownRequest): Promise<ParseMarkdownResponse> {
  return invoke('parse_markdown', { request });
}

// ===== Localization =====
export async function getLocaleSettings(): Promise<LocaleSettingsResponse> {
  return invoke('get_locale_settings', { request: {} });
}

export async function updateLocaleSettings(request: { settings: LocaleSettings }): Promise<LocaleSettingsResponse> {
  return invoke('update_locale_settings', { request });
}

export async function formatDate(request: FormatDateRequest): Promise<FormatDateResponse> {
  return invoke('format_date', { request });
}

export async function translate(request: TranslateRequest): Promise<TranslateResponse> {
  return invoke('translate', { request });
}
// ===== File I/O =====

export async function readFile(request: ReadFileRequest): Promise<ReadFileResponse> {
  return invoke('read_file', { request });
}

export async function writeFile(request: WriteFileRequest): Promise<WriteFileResponse> {
  return invoke('write_file', { request });
}

export async function listFiles(request: ListFilesRequest): Promise<ListFilesResponse> {
  return invoke('list_files', { request });
}

// ===== Event Listeners =====

type EventCallback<T> = (payload: T) => void;
const eventListeners = new Map<string, Set<EventCallback<unknown>>>();

export function listen<T extends AppEvent['type']>(
  event: T,
  callback: EventCallback<Extract<AppEvent, { type: T }>['payload']>
): () => void {
  const key = event as string;
  if (!eventListeners.has(key)) {
    eventListeners.set(key, new Set());
  }
  eventListeners.get(key)!.add(callback as EventCallback<unknown>);

  // Return unsubscribe function
  return () => {
    eventListeners.get(key)?.delete(callback as EventCallback<unknown>);
  };
}

// Initialize Tauri event listeners
let initialized = false;
export async function initializeEventListeners(): Promise<void> {
  if (initialized) return;
  initialized = true;

  const events: AppEvent['type'][] = [
    'note_created',
    'note_updated',
    'note_deleted',
    'widget_added',
    'widget_moved',
    'widget_resized',
    'widget_removed',
    'grid_layout_changed',
    'font_settings_changed',
    'breakpoint_changed',
    'locale_settings_changed',
    'markdown_parsed',
    'error',
  ];

  for (const event of events) {
    await tauriListen(event, (e) => {
      const listeners = eventListeners.get(event);
      if (listeners) {
        listeners.forEach((callback) => callback(e.payload));
      }
    });
  }
}