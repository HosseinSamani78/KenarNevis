import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useI18n } from './i18n/useI18n';
import MarkdownEditor from './components/editor/MarkdownEditor';
import type { NoteSavePayload } from './components/editor/frontmatterHelpers';
import BentoGrid from './components/bento-grid/BentoGrid';
import AppShell from './components/shell/AppShell';
import {
  addWidget,
  createNote,
  getGridLayout,
  getSettings,
  initializeEventListeners,
  listNotes,
  listen,
  loadGridLayout,
  moveWidget,
  recalculateGrid,
  removeWidget,
  resizeWidget,
  saveGridLayout,
  setBreakpoint,
  updateNote,
} from './api/tauri';
import type {
  AppSettings,
  Breakpoint,
  FontSettings,
  GridCoordinates,
  GridLayout,
  Note,
  Widget,
  WidgetType,
} from './types/ipc';
import { getWidgetCoordinates } from './components/bento-grid/gridHelpers';
import { isValidFontSettings } from './utils/fontSettings';
import { recordRuntimeError } from './utils/runtimeDiagnostics';
import './App.css';

const DEFAULT_FONT_SETTINGS: FontSettings = {
  family: 'Vazirmatn',
  fallback_family: 'Noto Sans Arabic',
  size: 16,
  weight: 400,
  line_height: 1.6,
  letter_spacing: 0,
  rtl_override: true,
};

const DEFAULT_BREAKPOINT: Breakpoint = {
  name: 'desktop',
  min_width: 1024,
  column_count: 12,
};

function upsertById<T extends { id: string }>(items: T[], next: T): T[] {
  const index = items.findIndex((item) => item.id === next.id);
  if (index === -1) return [...items, next];
  const copy = [...items];
  copy[index] = next;
  return copy;
}

function findNextFreeCoordinates(
  widgets: Widget[],
  breakpointName: string,
  columnCount: number,
  rowSpan = 2,
  colSpan = 4,
): GridCoordinates {
  const spanC = Math.min(colSpan, Math.max(1, columnCount));
  const occupied = widgets.map((w) => getWidgetCoordinates(w, breakpointName));

  for (let row = 1; row <= 50; row += 1) {
    for (let col = 1; col <= columnCount - spanC + 1; col += 1) {
      const candidate: GridCoordinates = {
        row_start: row,
        col_start: col,
        row_span: rowSpan,
        col_span: spanC,
      };
      const overlapsExisting = occupied.some(
        (o) =>
          candidate.col_start < o.col_start + o.col_span &&
          candidate.col_start + candidate.col_span > o.col_start &&
          candidate.row_start < o.row_start + o.row_span &&
          candidate.row_start + candidate.row_span > o.row_start,
      );
      if (!overlapsExisting) return candidate;
    }
  }
  return { row_start: 1, col_start: 1, row_span: rowSpan, col_span: spanC };
}

function App() {
  const { t } = useI18n();
  const [notes, setNotes] = useState<Note[]>([]);
  const [selectedNoteId, setSelectedNoteId] = useState<string | null>(null);
  const [widgets, setWidgets] = useState<Widget[]>([]);
  const [breakpoint, setBreakpointState] = useState<Breakpoint>(DEFAULT_BREAKPOINT);
  const [globalFontSettings, setGlobalFontSettings] =
    useState<FontSettings>(DEFAULT_FONT_SETTINGS);
  const [workspaceStatus, setWorkspaceStatus] = useState<'hydrating' | 'ready' | 'error'>(
    'hydrating',
  );

  const selectedNoteIdRef = useRef<string | null>(selectedNoteId);
  const breakpointRef = useRef<Breakpoint>(breakpoint);
  const widgetsRef = useRef<Widget[]>(widgets);

  useEffect(() => {
    selectedNoteIdRef.current = selectedNoteId;
  }, [selectedNoteId]);

  useEffect(() => {
    breakpointRef.current = breakpoint;
  }, [breakpoint]);

  useEffect(() => {
    widgetsRef.current = widgets;
  }, [widgets]);

  useEffect(() => {
    let mounted = true;
    let disposeBridge: (() => void) | null = null;
    const unsubs: Array<() => void> = [];

    async function bootstrap() {
      try {
        disposeBridge = await initializeEventListeners();
        if (!mounted) {
          disposeBridge();
          return;
        }

        const handleWidgetCoordEvent = (payload: {
          widget_id: string;
          coordinates: GridCoordinates;
        }) => {
          if (!mounted) return;
          const bpName = breakpointRef.current.name;
          setWidgets((prev) =>
            prev.map((w) =>
              w.id === payload.widget_id
                ? {
                    ...w,
                    coordinates: { ...w.coordinates, [bpName]: payload.coordinates },
                  }
                : w,
            ),
          );
        };

        unsubs.push(
          listen('note_created', (note: Note) => {
            if (mounted) setNotes((prev) => upsertById(prev, note));
          }),
          listen('note_updated', (note: Note) => {
            if (mounted) setNotes((prev) => upsertById(prev, note));
          }),
          listen('note_deleted', (id: string) => {
            if (!mounted) return;
            setNotes((prev) => {
              const remaining = prev.filter((n) => n.id !== id);
              if (selectedNoteIdRef.current === id) {
                setSelectedNoteId(remaining[0]?.id ?? null);
              }
              return remaining;
            });
            setWidgets((prev) => prev.filter((w) => w.note_id !== id));
          }),
          listen('widget_added', (widget: Widget) => {
            if (mounted) setWidgets((prev) => upsertById(prev, widget));
          }),
          listen('widget_moved', handleWidgetCoordEvent),
          listen('widget_resized', handleWidgetCoordEvent),
          listen('widget_removed', (id: string) => {
            if (mounted) setWidgets((prev) => prev.filter((w) => w.id !== id));
          }),
          listen('grid_layout_changed', (layout: GridLayout) => {
            if (!mounted) return;
            setBreakpointState(layout.breakpoint);
            setWidgets(layout.widgets);
          }),
          listen('breakpoint_changed', (bp: Breakpoint) => {
            if (mounted) setBreakpointState(bp);
          }),
          listen('font_settings_changed', (fontSettings: FontSettings) => {
            if (mounted) setGlobalFontSettings(fontSettings);
          }),
          listen('settings_changed', (appSettings: AppSettings) => {
            if (!mounted) return;
            setGlobalFontSettings(appSettings.font_settings);
            setBreakpointState(appSettings.current_breakpoint);
          }),
          listen('error', (err) => {
            recordRuntimeError('tauri-bridge', err);
          }),
        );

        const [initialNotes, layout, appSettings] = await Promise.all([
          listNotes(),
          getGridLayout(),
          getSettings(),
        ]);
        if (!mounted) return;

        setNotes(initialNotes);
        setWidgets(layout.widgets);
        setBreakpointState(appSettings.current_breakpoint ?? layout.breakpoint);
        setGlobalFontSettings(appSettings.font_settings);

        const firstNote = initialNotes[0];
        if (firstNote) {
          setSelectedNoteId(firstNote.id);
          const bpName = (appSettings.current_breakpoint ?? layout.breakpoint).name;
          const sidecar = await loadGridLayout({ note_id: firstNote.id, breakpoint: bpName });
          if (mounted && sidecar && sidecar.length > 0 && layout.widgets.length === 0) {
            const now = new Date().toISOString();
            setWidgets(
              sidecar.map((wc) => ({
                id: wc.widget_id,
                note_id: firstNote.id,
                widget_type: wc.widget_type,
                coordinates: { [bpName]: wc.coordinates },
                fragment_id: wc.fragment_id ?? null,
                created_at: now,
                updated_at: now,
              })),
            );
          }
        }
        if (mounted) {
          setWorkspaceStatus('ready');
        }
      } catch (err) {
        console.error('Failed to hydrate workspace:', err);
        recordRuntimeError('tauri-bridge', err);
        if (mounted) {
          setWorkspaceStatus('error');
        }
      }
    }

    bootstrap();

    return () => {
      mounted = false;
      unsubs.forEach((u) => u());
      disposeBridge?.();
    };
  }, []);

  const selectedNote = useMemo(
    () => notes.find((n) => n.id === selectedNoteId) ?? null,
    [notes, selectedNoteId],
  );

  const activeWidgets = useMemo(() => {
    if (!selectedNoteId) return [];
    return widgets.filter((w) => w.note_id === selectedNoteId);
  }, [widgets, selectedNoteId]);

  const effectiveFontSettings = useMemo(() => {
    const noteOverride = selectedNote?.frontmatter?.font_settings;
    return isValidFontSettings(noteOverride) ? noteOverride : globalFontSettings;
  }, [selectedNote, globalFontSettings]);

  const handleSelectNote = useCallback(async (noteId: string) => {
    setSelectedNoteId(noteId);
    const bpName = breakpointRef.current.name;
    try {
      const sidecar = await loadGridLayout({ note_id: noteId, breakpoint: bpName });
      if (sidecar && sidecar.length > 0) {
        const now = new Date().toISOString();
        setWidgets((prev) => {
          let next = [...prev];
          for (const wc of sidecar) {
            const existing = next.find((w) => w.id === wc.widget_id);
            if (existing) {
              next = upsertById(next, {
                ...existing,
                coordinates: { ...existing.coordinates, [bpName]: wc.coordinates },
              });
            } else {
              next.push({
                id: wc.widget_id,
                note_id: noteId,
                widget_type: wc.widget_type,
                coordinates: { [bpName]: wc.coordinates },
                fragment_id: wc.fragment_id ?? null,
                created_at: now,
                updated_at: now,
              });
            }
          }
          return next;
        });
      }
    } catch (err) {
      console.error('Failed to load grid layout:', err);
    }
  }, []);

  const handleNewNote = useCallback(async () => {
    try {
      const title = t('shell-untitled');
      const created = await createNote({
        title,
        content: `# ${title}\n`,
        frontmatter: {},
      });
      setNotes((prev) => upsertById(prev, created));
      setSelectedNoteId(created.id);
    } catch (err) {
      console.error('Failed to create note:', err);
    }
  }, [t]);

  const handleSaveNote = useCallback(
    async (noteId: string, payload: NoteSavePayload) => {
      try {
        const updated = await updateNote({
          id: noteId,
          content: payload.content,
          ...(payload.title !== undefined ? { title: payload.title } : {}),
          ...(payload.frontmatter !== undefined ? { frontmatter: payload.frontmatter } : {}),
        });
        setNotes((prev) => upsertById(prev, updated));
      } catch (err) {
        console.error('Failed to update note:', err);
      }
    },
    [],
  );

  const persistActiveGrid = useCallback(
    async (noteId: string, bpName: string, noteWidgets: Widget[]) => {
      try {
        await saveGridLayout({
          note_id: noteId,
          breakpoint: bpName,
          widgets: noteWidgets.map((w) => ({
            widget_id: w.id,
            widget_type: w.widget_type,
            coordinates: getWidgetCoordinates(w, bpName),
            fragment_id: w.fragment_id ?? null,
          })),
        });
      } catch (err) {
        console.error('save grid failed', err);
      }
    },
    [],
  );

  const handleAddWidget = useCallback(
    async (widgetType: WidgetType = 'note', fragmentId?: string | null) => {
      if (!selectedNoteId) return;
      const bpName = breakpoint.name;
      const currentForNote = widgetsRef.current.filter((w) => w.note_id === selectedNoteId);
      const coords = findNextFreeCoordinates(
        currentForNote,
        bpName,
        breakpoint.column_count,
      );
      try {
        const created = await addWidget({
          note_id: selectedNoteId,
          widget_type: widgetType,
          breakpoint: bpName,
          coordinates: coords,
          fragment_id: fragmentId ?? null,
        });
        const latestForNote = widgetsRef.current.filter((w) => w.note_id === selectedNoteId);
        const nextForNote = upsertById(latestForNote, created);
        setWidgets((prev) => upsertById(prev, created));
        await persistActiveGrid(selectedNoteId, bpName, nextForNote);
      } catch (err) {
        console.error('add widget failed', err);
      }
    },
    [selectedNoteId, breakpoint, persistActiveGrid],
  );

  const handleRemoveWidget = useCallback(
    async (widgetId: string) => {
      try {
        await removeWidget({ widget_id: widgetId });
        const remainingAll = widgetsRef.current.filter((w) => w.id !== widgetId);
        setWidgets(remainingAll);
        if (selectedNoteIdRef.current) {
          await persistActiveGrid(
            selectedNoteIdRef.current,
            breakpointRef.current.name,
            remainingAll.filter((w) => w.note_id === selectedNoteIdRef.current),
          );
        }
      } catch (err) {
        console.error('remove widget failed', err);
      }
    },
    [persistActiveGrid],
  );

  const updateWidgetPlacement = useCallback(
    async (mode: 'move' | 'resize', widgetId: string, coordinates: GridCoordinates) => {
      const bpName = breakpointRef.current.name;
      try {
        const mutate = mode === 'move' ? moveWidget : resizeWidget;
        const updated = await mutate({ widget_id: widgetId, breakpoint: bpName, coordinates });
        const nextAll = upsertById(widgetsRef.current, updated);
        setWidgets(nextAll);
        if (selectedNoteIdRef.current) {
          await persistActiveGrid(
            selectedNoteIdRef.current,
            bpName,
            nextAll.filter((w) => w.note_id === selectedNoteIdRef.current),
          );
        }
      } catch (err) {
        console.error(`${mode} widget failed`, err);
      }
    },
    [persistActiveGrid],
  );

  const handleMoveWidget = useCallback(
    (widgetId: string, coordinates: GridCoordinates) =>
      updateWidgetPlacement('move', widgetId, coordinates),
    [updateWidgetPlacement],
  );

  const handleResizeWidget = useCallback(
    (widgetId: string, coordinates: GridCoordinates) =>
      updateWidgetPlacement('resize', widgetId, coordinates),
    [updateWidgetPlacement],
  );

  const handleBreakpointChange = useCallback(
    async (nextBp: Breakpoint) => {
      const prevBpName = breakpointRef.current.name;
      setBreakpointState(nextBp);
      try {
        if (selectedNoteIdRef.current) {
          const layout = await recalculateGrid({
            note_id: selectedNoteIdRef.current,
            from_breakpoint: prevBpName,
            to_breakpoint: nextBp.name,
          });
          setBreakpointState(layout.breakpoint);
          setWidgets(layout.widgets);
        } else {
          await setBreakpoint(nextBp);
        }
      } catch (err) {
        console.error('Failed to change breakpoint:', err);
      }
    },
    [],
  );

  return (
    <AppShell
      notes={notes}
      selectedNoteId={selectedNoteId}
      selectedNote={selectedNote}
      onSelectNote={handleSelectNote}
      onNewNote={handleNewNote}
      globalFontSettings={globalFontSettings}
      onGlobalFontSaved={setGlobalFontSettings}
      onNoteFontSaved={(updatedNote) => {
        setNotes((prev) => upsertById(prev, updatedNote));
      }}
    >
      <div className="app-main" data-workspace-status={workspaceStatus}>
        {selectedNote ? (
          <>
            <BentoGrid
              widgets={activeWidgets}
              notes={notes}
              activeNote={selectedNote}
              breakpoint={breakpoint}
              columns={breakpoint.column_count}
              onAdd={(wt) => handleAddWidget(wt as WidgetType)}
              onRemove={handleRemoveWidget}
              onMove={handleMoveWidget}
              onResize={handleResizeWidget}
              onBreakpointChange={handleBreakpointChange}
              onSelectNote={handleSelectNote}
            />
            <MarkdownEditor
              key={selectedNote.id}
              note={selectedNote}
              initialContent={selectedNote.content}
              fontSettings={effectiveFontSettings}
              onSaveNote={(payload) => handleSaveNote(selectedNote.id, payload)}
            />
          </>
        ) : (
          <section className="note-view empty">
            <p>{t('note-select-or-create')}</p>
            <button
              type="button"
              className="note-view-new"
              onClick={handleNewNote}
            >
              + {t('shell-new-note')}
            </button>
          </section>
        )}
      </div>
    </AppShell>
  );
}

export default App;
