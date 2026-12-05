import type {
  AppSettings,
  Breakpoint,
  CalloutBlock,
  CalloutKind,
  FontInfo,
  FontSettings,
  GridCoordinates,
  GridLayout,
  GridLayoutSidecar,
  HeadingInfo,
  LocaleSettings,
  LocaleSettingsResponse,
  MathBlock,
  MermaidBlock,
  Note,
  ParseMarkdownResponse,
  Widget,
  WidgetCoordinates,
  WidgetType,
} from '../types/ipc';
import { formatNumerals } from '../i18n/numerals';

type EventHandler = (event: { event: string; payload: unknown }) => void;

export interface TauriBridgeMockSeed {
  notes?: Note[];
  widgets?: Widget[];
  settings?: Partial<AppSettings>;
  fonts?: FontInfo[];
}

const DEFAULT_BREAKPOINTS: Breakpoint[] = [
  { name: 'mobile', min_width: 0, column_count: 4 },
  { name: 'tablet', min_width: 640, column_count: 8 },
  { name: 'desktop', min_width: 1024, column_count: 12 },
  { name: 'wide', min_width: 1440, column_count: 16 },
];

const DEFAULT_FONT_SETTINGS: FontSettings = {
  family: 'Vazirmatn',
  fallback_family: 'Noto Sans Arabic',
  size: 16,
  weight: 400,
  line_height: 1.6,
  letter_spacing: 0,
  rtl_override: true,
};

const DEFAULT_LOCALE_SETTINGS: LocaleSettings = {
  locale: 'en',
  numeral_system: 'latin',
  calendar_system: 'gregorian',
};

const DEFAULT_BUNDLED_FONTS: FontInfo[] = [
  { family: 'Vazirmatn', weight: 400, style: 'normal', path: null },
  { family: 'Noto Nastaliq Urdu', weight: 400, style: 'normal', path: null },
  { family: 'Noto Sans', weight: 400, style: 'normal', path: null },
];

const PERSIAN_MONTHS = [
  'فروردین',
  'اردیبهشت',
  'خرداد',
  'تیر',
  'مرداد',
  'شهریور',
  'مهر',
  'آبان',
  'آذر',
  'دی',
  'بهمن',
  'اسفند',
];

function gregorianToJalali(gy: number, gm: number, gd: number): [number, number, number] {
  const gdm = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
  const gy2 = gm > 2 ? gy + 1 : gy;
  let days =
    355666 +
    365 * gy +
    Math.floor((gy2 + 3) / 4) -
    Math.floor((gy2 + 99) / 100) +
    Math.floor((gy2 + 399) / 400) +
    gd +
    gdm[gm - 1];
  let jy = -1595 + 33 * Math.floor(days / 12053);
  days %= 12053;
  jy += 4 * Math.floor(days / 1461);
  days %= 1461;
  if (days > 365) {
    jy += Math.floor((days - 1) / 365);
    days = (days - 1) % 365;
  }
  const jm = days < 186 ? 1 + Math.floor(days / 31) : 7 + Math.floor((days - 186) / 30);
  const jd = 1 + (days < 186 ? days % 31 : (days - 186) % 30);
  return [jy, jm, jd];
}

function boxesOverlap(a: GridCoordinates, b: GridCoordinates): boolean {
  return (
    a.col_start < b.col_start + b.col_span &&
    a.col_start + a.col_span > b.col_start &&
    a.row_start < b.row_start + b.row_span &&
    a.row_start + a.row_span > b.row_start
  );
}

function parseSimpleYamlFrontmatter(content: string): {
  frontmatter: Record<string, unknown>;
  body: string;
} {
  const match = content.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n?([\s\S]*)$/);
  if (!match) {
    return { frontmatter: {}, body: content };
  }
  const rawYaml = match[1];
  const body = match[2];
  const fm: Record<string, unknown> = {};
  let currentArrayKey: string | null = null;

  for (const line of rawYaml.split(/\r?\n/)) {
    const listItem = line.match(/^\s*-\s+(.+)$/);
    if (listItem && currentArrayKey) {
      const existing = fm[currentArrayKey];
      if (Array.isArray(existing)) {
        existing.push(listItem[1].trim());
      }
      continue;
    }
    currentArrayKey = null;
    const kv = line.match(/^([A-Za-z0-9_-]+):\s*(.*)$/);
    if (!kv) continue;
    const [, key, rawVal] = kv;
    const val = rawVal.trim();
    if (val === '') {
      fm[key] = [];
      currentArrayKey = key;
    } else if (val.startsWith('[') && val.endsWith(']')) {
      fm[key] = val
        .slice(1, -1)
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean);
    } else if (val === 'true') {
      fm[key] = true;
    } else if (val === 'false') {
      fm[key] = false;
    } else {
      fm[key] = val.replace(/^["']|["']$/g, '');
    }
  }

  return { frontmatter: fm, body };
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function parseMarkdownDocument(content: string): ParseMarkdownResponse {
  const { frontmatter, body } = parseSimpleYamlFrontmatter(content);
  const headings: HeadingInfo[] = [];
  const math_blocks: MathBlock[] = [];
  const mermaid_blocks: MermaidBlock[] = [];
  const callout_blocks: CalloutBlock[] = [];

  let link_count = 0;
  let image_count = 0;
  let code_block_count = 0;
  let table_count = 0;

  const lines = body.split(/\r?\n/);
  const htmlParts: string[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];

    // Display math $$ ... $$
    if (line.trim() === '$$') {
      const mathLines: string[] = [];
      i += 1;
      while (i < lines.length && lines[i].trim() !== '$$') {
        mathLines.push(lines[i]);
        i += 1;
      }
      const latex = mathLines.join('\n').trim();
      math_blocks.push({ display: true, latex, position: null });
      htmlParts.push(`<div class="math-display">${escapeHtml(latex)}</div>`);
      i += 1;
      continue;
    }

    // Fenced code blocks (including mermaid)
    const fenceMatch = line.match(/^```([A-Za-z0-9_-]*)\s*$/);
    if (fenceMatch) {
      const lang = fenceMatch[1].toLowerCase();
      code_block_count += 1;
      const codeLines: string[] = [];
      i += 1;
      while (i < lines.length && !lines[i].startsWith('```')) {
        codeLines.push(lines[i]);
        i += 1;
      }
      const code = codeLines.join('\n').trim();
      if (lang === 'mermaid') {
        mermaid_blocks.push({ code, position: null });
      }
      htmlParts.push(`<pre><code class="language-${escapeHtml(lang)}">${escapeHtml(code)}</code></pre>`);
      i += 1;
      continue;
    }

    // GFM callouts > [!KIND]
    const calloutStart = line.match(/^>\s*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*(.*)$/i);
    if (calloutStart) {
      const kind = calloutStart[1].toLowerCase() as CalloutKind;
      const title = calloutStart[2].trim() || null;
      const bodyLines: string[] = [];
      i += 1;
      while (i < lines.length && lines[i].startsWith('>')) {
        bodyLines.push(lines[i].replace(/^>\s?/, ''));
        i += 1;
      }
      const calloutContent = bodyLines.join('\n').trim();
      callout_blocks.push({ kind, title, content: calloutContent, position: null });
      htmlParts.push(
        `<div class="markdown-alert markdown-alert-${kind}"><p class="markdown-alert-title">${escapeHtml(
          title ?? kind.toUpperCase(),
        )}</p><p>${escapeHtml(calloutContent)}</p></div>`,
      );
      continue;
    }

    // Headings
    const headingMatch = line.match(/^(#{1,6})\s+(.+)$/);
    if (headingMatch) {
      const level = headingMatch[1].length;
      const text = headingMatch[2].replace(/`/g, '').trim();
      const id = text
        .toLowerCase()
        .replace(/\s+/g, '-')
        .replace(/[^\p{L}\p{N}-]/gu, '');
      headings.push({ level, text, id });
      htmlParts.push(`<h${level} id="${escapeHtml(id)}">${escapeHtml(text)}</h${level}>`);
      i += 1;
      continue;
    }

    // Tables
    if (line.includes('|') && i + 1 < lines.length && /^\s*\|?[\s:-]+\|/.test(lines[i + 1])) {
      table_count += 1;
      const headerCells = line.split('|').map((s) => s.trim()).filter(Boolean);
      htmlParts.push(`<table><thead><tr>${headerCells.map((c) => `<th>${escapeHtml(c)}</th>`).join('')}</tr></thead></table>`);
      i += 2;
      while (i < lines.length && lines[i].includes('|')) {
        i += 1;
      }
      continue;
    }

    // Inline math $...$ or \(...\)
    const inlineDollar = [...line.matchAll(/\$([^$\n]+)\$/g)];
    for (const m of inlineDollar) {
      math_blocks.push({ display: false, latex: m[1].trim(), position: null });
    }
    const inlineParen = [...line.matchAll(/\\\((.+?)\\\)/g)];
    for (const m of inlineParen) {
      math_blocks.push({ display: false, latex: m[1].trim(), position: null });
    }

    const images = line.match(/!\[[^\]]*\]\([^)]+\)/g);
    if (images) image_count += images.length;
    const links = line.match(/\[[^\]]+\]\([^)]+\)/g);
    if (links) link_count += links.length;

    if (line.trim() !== '') {
      let rendered = escapeHtml(line);
      rendered = rendered.replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>');
      rendered = rendered.replace(/`([^`]+)`/g, '<code>$1</code>');
      rendered = rendered.replace(/\[([^\]]+)\]\(([^)]+)\)/g, '<a href="$2">$1</a>');
      htmlParts.push(`<p>${rendered}</p>`);
    }

    i += 1;
  }

  const word_count = body.trim() ? body.trim().split(/\s+/).length : 0;

  return {
    html: htmlParts.join('\n'),
    frontmatter,
    headings,
    math_blocks,
    mermaid_blocks,
    callout_blocks,
    ast_metadata: {
      word_count,
      heading_count: headings.length,
      link_count,
      image_count,
      code_block_count,
      table_count,
    },
  };
}

export class TauriBridgeMock {
  private notes = new Map<string, Note>();
  private widgets = new Map<string, Widget>();
  private sidecars = new Map<string, GridLayoutSidecar>();
  private files = new Map<string, string>();
  private listeners = new Map<string, Set<EventHandler>>();
  private fonts: FontInfo[] = [...DEFAULT_BUNDLED_FONTS];
  private settings: AppSettings = {
    schema_version: 1,
    font_settings: { ...DEFAULT_FONT_SETTINGS },
    locale_settings: { ...DEFAULT_LOCALE_SETTINGS },
    current_breakpoint: { ...DEFAULT_BREAKPOINTS[2] },
  };
  private uuidCounter = 0;

  public invokeCalls: Array<{ cmd: string; args?: Record<string, unknown> }> = [];

  constructor(seed?: TauriBridgeMockSeed) {
    this.reset(seed);
  }

  private nextUuid(prefix = '00000000-0000-4000-8000'): string {
    this.uuidCounter += 1;
    return `${prefix}-${String(this.uuidCounter).padStart(12, '0')}`;
  }

  reset(seed?: TauriBridgeMockSeed): void {
    this.notes.clear();
    this.widgets.clear();
    this.sidecars.clear();
    this.files.clear();
    this.listeners.clear();
    this.invokeCalls = [];
    this.uuidCounter = 0;

    this.fonts = seed?.fonts ? [...seed.fonts] : [...DEFAULT_BUNDLED_FONTS];
    this.settings = {
      schema_version: 1,
      font_settings: { ...DEFAULT_FONT_SETTINGS, ...seed?.settings?.font_settings },
      locale_settings: { ...DEFAULT_LOCALE_SETTINGS, ...seed?.settings?.locale_settings },
      current_breakpoint: {
        ...DEFAULT_BREAKPOINTS[2],
        ...seed?.settings?.current_breakpoint,
      },
    };

    for (const note of seed?.notes ?? []) {
      this.notes.set(note.id, structuredClone(note));
    }
    for (const widget of seed?.widgets ?? []) {
      this.widgets.set(widget.id, structuredClone(widget));
    }
  }

  seedFile(path: string, contents: string): void {
    this.files.set(path, contents);
  }

  emit(eventName: string, innerPayload: unknown): void {
    const handlers = this.listeners.get(eventName);
    if (!handlers) return;
    // Match Rust `app.emit(event.event_name(), &event)` where AppEvent uses #[serde(tag = "type", content = "payload")]
    const wirePayload = { type: eventName, payload: innerPayload };
    for (const handler of handlers) {
      handler({ event: eventName, payload: wirePayload });
    }
  }

  listen = async (eventName: string, handler: EventHandler): Promise<() => void> => {
    if (!this.listeners.has(eventName)) {
      this.listeners.set(eventName, new Set());
    }
    this.listeners.get(eventName)!.add(handler);
    return () => {
      this.listeners.get(eventName)?.delete(handler);
    };
  };

  private resolveBreakpoint(name: string): Breakpoint {
    if (this.settings.current_breakpoint.name === name) {
      return this.settings.current_breakpoint;
    }
    const found = DEFAULT_BREAKPOINTS.find((b) => b.name === name);
    if (!found) throw new Error(`Breakpoint not found: ${name}`);
    return found;
  }

  private validateBox(
    coords: GridCoordinates,
    breakpoint: Breakpoint,
    occupiedBoxes: Iterable<GridCoordinates>,
  ): void {
    if (
      coords.row_start < 1 ||
      coords.col_start < 1 ||
      coords.row_span < 1 ||
      coords.col_span < 1
    ) {
      throw new Error('GridCoordinates must be 1-based with spans >= 1');
    }
    if (coords.col_start + coords.col_span > breakpoint.column_count + 1) {
      throw new Error(
        `Widget exceeds grid columns: ${coords.col_start} + ${coords.col_span} > ${breakpoint.column_count}`,
      );
    }
    for (const existing of occupiedBoxes) {
      if (boxesOverlap(coords, existing)) {
        throw new Error('Widget overlaps with existing widget');
      }
    }
  }

  private validateCoordinates(
    coords: GridCoordinates,
    breakpoint: Breakpoint,
    noteId: string,
    excludeId?: string,
  ): void {
    const occupied: GridCoordinates[] = [];
    for (const widget of this.widgets.values()) {
      if (widget.note_id !== noteId || widget.id === excludeId) continue;
      const existing = widget.coordinates[breakpoint.name];
      if (existing) occupied.push(existing);
    }
    this.validateBox(coords, breakpoint, occupied);
  }

  invoke = async <T>(cmd: string, args?: Record<string, unknown>): Promise<T> => {
    this.invokeCalls.push({ cmd, args });
    const req = (args?.request ?? {}) as Record<string, unknown>;

    switch (cmd) {
      case 'create_note': {
        const now = new Date().toISOString();
        const id = this.nextUuid('11111111-1111-4111-8111');
        const note: Note = {
          id,
          title: String(req.title ?? ''),
          content: String(req.content ?? ''),
          frontmatter: (req.frontmatter as Record<string, unknown> | undefined) ?? {},
          created_at: now,
          updated_at: now,
          file_path: `/tmp/kenarnevis/notes/${id}.md`,
        };
        this.notes.set(note.id, note);
        this.emit('note_created', note);
        return structuredClone(note) as T;
      }

      case 'get_note': {
        const id = String(args?.id ?? '');
        return (this.notes.has(id) ? structuredClone(this.notes.get(id)!) : null) as T;
      }

      case 'list_notes': {
        return Array.from(this.notes.values()).map((n) => structuredClone(n)) as T;
      }

      case 'update_note': {
        const id = String(req.id ?? '');
        const existing = this.notes.get(id);
        if (!existing) throw new Error('Note not found');
        const updated: Note = {
          ...existing,
          title: req.title !== undefined && req.title !== null ? String(req.title) : existing.title,
          content:
            req.content !== undefined && req.content !== null
              ? String(req.content)
              : existing.content,
          frontmatter:
            req.frontmatter !== undefined && req.frontmatter !== null
              ? (req.frontmatter as Record<string, unknown>)
              : existing.frontmatter,
          updated_at: new Date().toISOString(),
        };
        this.notes.set(id, updated);
        this.emit('note_updated', updated);
        return structuredClone(updated) as T;
      }

      case 'delete_note': {
        const id = String(req.id ?? '');
        if (!this.notes.has(id)) throw new Error('Note not found');
        this.notes.delete(id);
        for (const [wid, w] of this.widgets.entries()) {
          if (w.note_id === id) this.widgets.delete(wid);
        }
        this.sidecars.delete(id);
        this.emit('note_deleted', id);
        return undefined as T;
      }

      case 'add_widget': {
        const noteId = String(req.note_id ?? '');
        if (!this.notes.has(noteId)) throw new Error('Note not found');
        const bpName = String(req.breakpoint ?? 'desktop');
        const bp = this.resolveBreakpoint(bpName);
        const coords = req.coordinates as GridCoordinates;
        this.validateCoordinates(coords, bp, noteId);
        const now = new Date().toISOString();
        const widget: Widget = {
          id: this.nextUuid('22222222-2222-4222-8222'),
          note_id: noteId,
          widget_type: req.widget_type as WidgetType,
          coordinates: { [bpName]: { ...coords } },
          fragment_id: (req.fragment_id as string | null | undefined) ?? null,
          created_at: now,
          updated_at: now,
        };
        this.widgets.set(widget.id, widget);
        this.emit('widget_added', widget);
        return structuredClone(widget) as T;
      }

      case 'move_widget':
      case 'resize_widget': {
        const widgetId = String(req.widget_id ?? '');
        const widget = this.widgets.get(widgetId);
        if (!widget) throw new Error('Widget not found');
        const bpName = String(req.breakpoint ?? 'desktop');
        const bp = this.resolveBreakpoint(bpName);
        const coords = req.coordinates as GridCoordinates;
        this.validateCoordinates(coords, bp, widget.note_id, widgetId);
        const updated: Widget = {
          ...widget,
          coordinates: { ...widget.coordinates, [bpName]: { ...coords } },
          updated_at: new Date().toISOString(),
        };
        this.widgets.set(widgetId, updated);
        const eventName = cmd === 'move_widget' ? 'widget_moved' : 'widget_resized';
        this.emit(eventName, { widget_id: widgetId, coordinates: coords });
        return structuredClone(updated) as T;
      }

      case 'remove_widget': {
        const widgetId = String(req.widget_id ?? '');
        const existing = this.widgets.get(widgetId);
        if (!existing) throw new Error('Widget not found');
        this.widgets.delete(widgetId);
        const sidecar = this.sidecars.get(existing.note_id);
        if (sidecar) {
          for (const bp of Object.keys(sidecar.layouts)) {
            sidecar.layouts[bp] = sidecar.layouts[bp].filter((wc) => wc.widget_id !== widgetId);
          }
        }
        this.emit('widget_removed', widgetId);
        return undefined as T;
      }

      case 'list_widgets': {
        return Array.from(this.widgets.values()).map((w) => structuredClone(w)) as T;
      }

      case 'get_grid_layout': {
        const layout: GridLayout = {
          breakpoint: structuredClone(this.settings.current_breakpoint),
          widgets: Array.from(this.widgets.values()).map((w) => structuredClone(w)),
        };
        return layout as T;
      }

      case 'save_grid_layout': {
        const noteId = String(req.note_id ?? '');
        const bpName = String(req.breakpoint ?? 'desktop');
        const bp = this.resolveBreakpoint(bpName);
        const items = (req.widgets as WidgetCoordinates[]) ?? [];
        const checked: GridCoordinates[] = [];
        for (const wc of items) {
          this.validateBox(wc.coordinates, bp, checked);
          checked.push(wc.coordinates);
        }
        const existingSidecar = this.sidecars.get(noteId) ?? {
          note_id: noteId,
          schema_version: 1,
          layouts: {},
          updated_at: new Date().toISOString(),
        };
        existingSidecar.layouts[bpName] = structuredClone(items);
        existingSidecar.updated_at = new Date().toISOString();
        this.sidecars.set(noteId, existingSidecar);

        const now = new Date().toISOString();
        for (const wc of items) {
          const w = this.widgets.get(wc.widget_id) ?? {
            id: wc.widget_id,
            note_id: noteId,
            widget_type: wc.widget_type,
            coordinates: {},
            fragment_id: wc.fragment_id ?? null,
            created_at: now,
            updated_at: now,
          };
          w.coordinates[bpName] = { ...wc.coordinates };
          w.updated_at = now;
          this.widgets.set(w.id, w);
        }

        const layout: GridLayout = {
          breakpoint: structuredClone(this.settings.current_breakpoint),
          widgets: Array.from(this.widgets.values()).map((w) => structuredClone(w)),
        };
        this.emit('grid_layout_changed', layout);
        return structuredClone(existingSidecar) as T;
      }

      case 'load_grid_layout': {
        const noteId = String(req.note_id ?? '');
        const bpName = String(req.breakpoint ?? 'desktop');
        const sidecar = this.sidecars.get(noteId);
        return (sidecar?.layouts[bpName] ? structuredClone(sidecar.layouts[bpName]) : null) as T;
      }

      case 'recalculate_grid': {
        const noteId = String(req.note_id ?? '');
        const fromBp = String(req.from_breakpoint ?? 'desktop');
        const toBp = String(req.to_breakpoint ?? 'desktop');
        const targetBp = this.resolveBreakpoint(toBp);
        const noteWidgets = Array.from(this.widgets.values())
          .filter((w) => w.note_id === noteId)
          .sort((a, b) => {
            const ca = a.coordinates[fromBp] ?? a.coordinates[toBp] ?? { row_start: 1, col_start: 1 };
            const cb = b.coordinates[fromBp] ?? b.coordinates[toBp] ?? { row_start: 1, col_start: 1 };
            return ca.row_start - cb.row_start || ca.col_start - cb.col_start;
          });

        const placed: GridCoordinates[] = [];
        for (const w of noteWidgets) {
          const src = w.coordinates[fromBp] ??
            Object.values(w.coordinates)[0] ?? {
              row_start: 1,
              col_start: 1,
              row_span: 2,
              col_span: 4,
            };
          const colSpan = Math.max(1, Math.min(targetBp.column_count, src.col_span));
          const rowSpan = Math.max(1, src.row_span);
          const maxColStart = targetBp.column_count - colSpan + 1;
          let best: GridCoordinates | null = null;
          let bestRow = Number.MAX_SAFE_INTEGER;
          for (let c = 1; c <= maxColStart; c += 1) {
            let r = 1;
            while (r <= 1000) {
              const cand = { row_start: r, col_start: c, row_span: rowSpan, col_span: colSpan };
              if (!placed.some((p) => boxesOverlap(cand, p))) {
                if (r < bestRow) {
                  bestRow = r;
                  best = cand;
                }
                break;
              }
              r += 1;
            }
          }
          const finalCoords = best ?? { row_start: 1, col_start: 1, row_span: rowSpan, col_span: colSpan };
          placed.push(finalCoords);
          w.coordinates[toBp] = finalCoords;
        }

        this.settings.current_breakpoint = { ...targetBp };
        this.emit('settings_changed', structuredClone(this.settings));
        const layout: GridLayout = {
          breakpoint: { ...targetBp },
          widgets: Array.from(this.widgets.values()).map((w) => structuredClone(w)),
        };
        this.emit('grid_layout_changed', layout);
        this.emit('breakpoint_changed', { ...targetBp });
        return layout as T;
      }

      case 'get_font_settings': {
        return structuredClone(this.settings.font_settings) as T;
      }

      case 'update_font_settings': {
        const next = req.settings as FontSettings;
        this.settings.font_settings = { ...next };
        this.emit('settings_changed', structuredClone(this.settings));
        this.emit('font_settings_changed', structuredClone(next));
        return structuredClone(next) as T;
      }

      case 'get_settings': {
        return structuredClone(this.settings) as T;
      }

      case 'reset_settings': {
        this.settings = {
          schema_version: 1,
          font_settings: { ...DEFAULT_FONT_SETTINGS },
          locale_settings: { ...DEFAULT_LOCALE_SETTINGS },
          current_breakpoint: { ...DEFAULT_BREAKPOINTS[2] },
        };
        this.emit('settings_changed', structuredClone(this.settings));
        return structuredClone(this.settings) as T;
      }

      case 'list_fonts': {
        return structuredClone(this.fonts) as T;
      }

      case 'shape_text': {
        const text = String(req.text ?? '');
        const family = String(req.font_family ?? 'Vazirmatn');
        return {
          runs: text
            ? [
                {
                  glyphs: [...text].map((_, idx) => ({ glyph_id: idx + 1, cluster: idx })),
                  positions: [...text].map(() => ({
                    x_advance: 500,
                    y_advance: 0,
                    x_offset: 0,
                    y_offset: 0,
                  })),
                  text_range: [0, text.length],
                  direction: /[\u0600-\u06FF]/.test(text) ? 'rtl' : 'ltr',
                  script: /[\u0600-\u06FF]/.test(text) ? 'Arabic' : 'Latin',
                  font_family: family,
                },
              ]
            : [],
          bounds: {
            width: text.length * 8,
            height: 20,
            ascender: 16,
            descender: -4,
            leading: 2,
          },
        } as T;
      }

      case 'measure_text': {
        const text = String(req.text ?? '');
        return { width: text.length * 8, height: 20, ascender: 16, descender: -4 } as T;
      }

      case 'resolve_font_fallback': {
        const text = String(req.text ?? '');
        const primary = String(req.primary_font ?? 'Vazirmatn');
        return {
          runs: [
            {
              text_range: [0, text.length],
              font_family: primary,
              direction: /[\u0600-\u06FF]/.test(text) ? 'rtl' : 'ltr',
              script: /[\u0600-\u06FF]/.test(text) ? 'Arabic' : 'Latin',
            },
          ],
        } as T;
      }

      case 'get_current_breakpoint': {
        return structuredClone(this.settings.current_breakpoint) as T;
      }

      case 'set_breakpoint': {
        const bp = args?.breakpoint as Breakpoint;
        this.settings.current_breakpoint = { ...bp };
        this.emit('settings_changed', structuredClone(this.settings));
        this.emit('breakpoint_changed', { ...bp });
        this.emit('grid_layout_changed', {
          breakpoint: { ...bp },
          widgets: Array.from(this.widgets.values()).map((w) => structuredClone(w)),
        });
        return structuredClone(bp) as T;
      }

      case 'parse_markdown': {
        return parseMarkdownDocument(String(req.content ?? '')) as T;
      }

      case 'get_locale_settings': {
        const res: LocaleSettingsResponse = {
          locale: this.settings.locale_settings.locale,
          numeral_system: this.settings.locale_settings.numeral_system,
          calendar_system: this.settings.locale_settings.calendar_system,
        };
        return res as T;
      }

      case 'update_locale_settings': {
        const next = req.settings as LocaleSettings;
        if (
          !next ||
          typeof next.locale !== 'string' ||
          typeof next.numeral_system !== 'string' ||
          typeof next.calendar_system !== 'string'
        ) {
          throw new Error('Invalid LocaleSettings payload: expected snake_case fields');
        }
        this.settings.locale_settings = { ...next };
        this.emit('settings_changed', structuredClone(this.settings));
        this.emit('locale_settings_changed', structuredClone(next));
        return structuredClone(next) as T;
      }

      case 'format_date': {
        const ts = Number(req.timestamp ?? 0);
        const fmt = String(req.format ?? 'short');
        const date = new Date(ts * 1000);
        const gy = date.getUTCFullYear();
        const gm = date.getUTCMonth() + 1;
        const gd = date.getUTCDate();

        let formatted: string;
        if (this.settings.locale_settings.calendar_system === 'jalali') {
          const [jy, jm, jd] = gregorianToJalali(gy, gm, gd);
          const pad = (n: number) => String(n).padStart(2, '0');
          formatted =
            fmt === 'long'
              ? `${pad(jd)} ${PERSIAN_MONTHS[jm - 1]} ${jy}`
              : `${jy}-${pad(jm)}-${pad(jd)}`;
        } else {
          const pad = (n: number) => String(n).padStart(2, '0');
          formatted =
            fmt === 'long'
              ? date.toLocaleDateString('en-US', {
                  weekday: 'long',
                  year: 'numeric',
                  month: 'long',
                  day: 'numeric',
                  timeZone: 'UTC',
                })
              : `${gy}-${pad(gm)}-${pad(gd)}`;
        }
        formatted = formatNumerals(formatted, this.settings.locale_settings.numeral_system);
        return { formatted } as T;
      }

      case 'translate': {
        return { value: String(req.key ?? '') } as T;
      }

      case 'read_file': {
        const path = String(req.path ?? '');
        if (!this.files.has(path)) throw new Error(`read file: not found ${path}`);
        return { contents: this.files.get(path)! } as T;
      }

      case 'write_file': {
        const path = String(req.path ?? '');
        const contents = String(req.contents ?? '');
        this.files.set(path, contents);
        return { bytes_written: new TextEncoder().encode(contents).length } as T;
      }

      case 'list_files': {
        const dir = String(req.path ?? '');
        const prefix = dir.endsWith('/') ? dir : `${dir}/`;
        const entries = Array.from(this.files.keys())
          .filter((p) => p.startsWith(prefix))
          .map((p) => ({
            name: p.slice(prefix.length).split('/')[0],
            path: p,
            is_dir: false,
          }));
        return { entries } as T;
      }

      default:
        throw new Error(`Unhandled Tauri command in mock: ${cmd}`);
    }
  };
}

const activeMock = new TauriBridgeMock();

export function getTauriBridgeMock(): TauriBridgeMock {
  return activeMock;
}

export function resetTauriBridgeMock(seed?: TauriBridgeMockSeed): TauriBridgeMock {
  activeMock.reset(seed);
  return activeMock;
}
