import { useState, useRef, useCallback, useEffect, useId } from 'react';
import type { Breakpoint, GridCoordinates, Note, Widget, WidgetType } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import { formatNumerals } from '../../i18n/numerals';
import WidgetRenderer from './WidgetRenderer';
import { getWidgetCoordinates, overlaps, snapDrag, snapResize } from './gridHelpers';
import './BentoGrid.css';

const BREAKPOINTS: Breakpoint[] = [
  { name: 'mobile', min_width: 0, column_count: 4 },
  { name: 'tablet', min_width: 640, column_count: 8 },
  { name: 'desktop', min_width: 1024, column_count: 12 },
  { name: 'wide', min_width: 1440, column_count: 16 },
];

const WIDGET_TYPES: WidgetType[] = [
  'note',
  'note_fragment',
  'embed',
  'callout',
  'mermaid',
  'math',
];

interface BentoGridProps {
  widgets: Widget[];
  notes?: Note[];
  activeNote?: Note | null;
  breakpoint?: Breakpoint;
  columns?: number;
  onAdd?: (widgetType: string) => void;
  onRemove?: (widgetId: string) => void;
  onMove?: (widgetId: string, coordinates: GridCoordinates) => void;
  onResize?: (widgetId: string, coordinates: GridCoordinates) => void;
  onBreakpointChange?: (breakpoint: Breakpoint) => void;
  onSelectNote?: (noteId: string) => void;
}

interface InteractionState {
  inputKind: 'pointer' | 'mouse';
  mode: 'move' | 'resize';
  id: string;
  base: GridCoordinates;
  current: GridCoordinates;
  originX: number;
  originY: number;
  cellW: number;
  cellH: number;
}

function coordsChanged(a: GridCoordinates, b: GridCoordinates): boolean {
  return (
    a.row_start !== b.row_start ||
    a.col_start !== b.col_start ||
    a.row_span !== b.row_span ||
    a.col_span !== b.col_span
  );
}

export default function BentoGrid({
  widgets,
  notes = [],
  activeNote = null,
  breakpoint,
  columns: columnsProp = 12,
  onAdd,
  onRemove,
  onMove,
  onResize,
  onBreakpointChange,
  onSelectNote,
}: BentoGridProps) {
  const { t, settings: i18nSettings } = useI18n();
  const bpId = useId();
  const typeId = useId();
  const gridRef = useRef<HTMLDivElement>(null);
  const [expandedWidget, setExpandedWidget] = useState<string | null>(null);
  const [selectedType, setSelectedType] = useState<WidgetType>('note');
  const [interaction, setInteraction] = useState<InteractionState | null>(null);
  const interactionRef = useRef<InteractionState | null>(null);

  const breakpointName = breakpoint?.name ?? 'desktop';
  const baseColumns = breakpoint?.column_count ?? columnsProp;
  const columnCount = Math.max(
    baseColumns,
    ...widgets.map((w) => {
      const c = getWidgetCoordinates(w, breakpointName);
      return c.col_start + c.col_span - 1;
    }),
  );

  const displayCoords = useCallback(
    (widget: Widget): GridCoordinates => {
      if (interaction && interaction.id === widget.id) {
        return interaction.current;
      }
      return getWidgetCoordinates(widget, breakpointName);
    },
    [breakpointName, interaction],
  );

  const otherCoords = useCallback(
    (id: string): GridCoordinates[] =>
      widgets
        .filter((w) => w.id !== id)
        .map((w) => getWidgetCoordinates(w, breakpointName)),
    [widgets, breakpointName],
  );

  const startInteraction = useCallback(
    (
      inputKind: 'pointer' | 'mouse',
      mode: 'move' | 'resize',
      e: React.PointerEvent | React.MouseEvent,
      widget: Widget,
    ) => {
      if (expandedWidget) return;
      if (interactionRef.current) return;
      if ('button' in e && e.button !== 0) return;

      if (mode === 'move') {
        const targetEl = e.target as HTMLElement | null;
        if (targetEl?.closest('button, input, textarea, select, a')) return;
      } else {
        e.stopPropagation();
      }

      const el = gridRef.current;
      if (!el) return;
      const rect = el.getBoundingClientRect();
      const cellW = Math.max(1, rect.width / columnCount);
      const rowsUsed = Math.max(
        1,
        ...widgets.map((w) => {
          const c = getWidgetCoordinates(w, breakpointName);
          return c.row_start + c.row_span - 1;
        }),
      );
      const cellH = Math.max(1, rect.height / rowsUsed);

      e.preventDefault();
      const coords = getWidgetCoordinates(widget, breakpointName);
      const next: InteractionState = {
        inputKind,
        mode,
        id: widget.id,
        base: coords,
        current: coords,
        originX: e.clientX,
        originY: e.clientY,
        cellW,
        cellH,
      };
      interactionRef.current = next;
      setInteraction(next);
      if (inputKind === 'pointer' && 'pointerId' in e) {
        (e.currentTarget as HTMLElement).setPointerCapture?.(e.pointerId);
      }
    },
    [expandedWidget, columnCount, widgets, breakpointName],
  );

  useEffect(() => {
    const updateMove = (inputKind: 'pointer' | 'mouse', clientX: number, clientY: number) => {
      const active = interactionRef.current;
      if (!active || active.inputKind !== inputKind) return;
      const snap = active.mode === 'move' ? snapDrag : snapResize;
      const tentative = snap({
        box: active.base,
        dx: clientX - active.originX,
        dy: clientY - active.originY,
        cellW: active.cellW,
        cellH: active.cellH,
        colCount: columnCount,
        isRtl: document.documentElement.dir === 'rtl',
      });
      if (!otherCoords(active.id).some((c) => overlaps(tentative, c))) {
        const updated: InteractionState = { ...active, current: tentative };
        interactionRef.current = updated;
        setInteraction(updated);
      }
    };

    const finishInteraction = (inputKind: 'pointer' | 'mouse') => {
      const active = interactionRef.current;
      if (!active || active.inputKind !== inputKind) return;
      interactionRef.current = null;
      setInteraction(null);
      if (!coordsChanged(active.base, active.current)) return;
      if (active.mode === 'move') {
        onMove?.(active.id, active.current);
      } else {
        onResize?.(active.id, active.current);
      }
    };

    const onPointerMove = (e: PointerEvent) => updateMove('pointer', e.clientX, e.clientY);
    const onPointerUp = () => finishInteraction('pointer');
    const onMouseMove = (e: MouseEvent) => updateMove('mouse', e.clientX, e.clientY);
    const onMouseUp = () => finishInteraction('mouse');

    window.addEventListener('pointermove', onPointerMove);
    window.addEventListener('pointerup', onPointerUp);
    window.addEventListener('pointercancel', onPointerUp);
    window.addEventListener('mousemove', onMouseMove);
    window.addEventListener('mouseup', onMouseUp);
    return () => {
      window.removeEventListener('pointermove', onPointerMove);
      window.removeEventListener('pointerup', onPointerUp);
      window.removeEventListener('pointercancel', onPointerUp);
      window.removeEventListener('mousemove', onMouseMove);
      window.removeEventListener('mouseup', onMouseUp);
    };
  }, [otherCoords, columnCount, onMove, onResize]);

  return (
    <div className="bento-grid-wrapper">
      <div className="add-widget-bar">
        {onBreakpointChange && (
          <div className="bento-breakpoint-control">
            <label htmlFor={bpId}>{t('grid-breakpoint')}</label>
            <select
              id={bpId}
              value={breakpointName}
              onChange={(e) => {
                const chosen = BREAKPOINTS.find((b) => b.name === e.target.value);
                if (chosen) onBreakpointChange(chosen);
              }}
            >
              {BREAKPOINTS.map((bp) => (
                <option key={bp.name} value={bp.name}>
                  {t(`breakpoint-${bp.name}`)} (
                  {formatNumerals(String(bp.column_count), i18nSettings.numeral_system)})
                </option>
              ))}
            </select>
          </div>
        )}

        {onAdd && (
          <div className="bento-add-control">
            <label htmlFor={typeId} className="sr-only">
              {t('grid-add-widget')}
            </label>
            <select
              id={typeId}
              aria-label={t('grid-add-widget')}
              value={selectedType}
              onChange={(e) => setSelectedType(e.target.value as WidgetType)}
            >
              {WIDGET_TYPES.map((wt) => (
                <option key={wt} value={wt}>
                  {t(`widget-${wt === 'note_fragment' ? 'note-fragment' : wt}`)}
                </option>
              ))}
            </select>
            <button type="button" onClick={() => onAdd(selectedType)}>
              {t('grid-add-widget')}
            </button>
          </div>
        )}
      </div>

      {widgets.length === 0 ? (
        <section
          className="bento-grid-empty"
          ref={gridRef}
          aria-label={t('grid-title')}
        >
          <h2>{t('grid-title')}</h2>
          <p>{t('grid-empty')}</p>
        </section>
      ) : (
        <section
          className="bento-grid"
          ref={gridRef}
          aria-label={t('grid-title')}
          style={{ gridTemplateColumns: `repeat(${columnCount}, 1fr)` }}
        >
          {widgets.map((widget) => {
            const isExpanded = expandedWidget === widget.id;
            const { col_start, col_span, row_start, row_span } = displayCoords(widget);

            return (
              <div
                key={widget.id}
                data-widget-id={widget.id}
                className={`widget-card ${interaction?.id === widget.id ? 'is-moving' : ''}`}
                style={{
                  gridColumn: isExpanded ? '1 / -1' : `${col_start} / span ${col_span}`,
                  gridRow: `${row_start} / span ${row_span}`,
                }}
              >
                <div
                  className="widget-drag-handle"
                  onPointerDown={(e) => startInteraction('pointer', 'move', e, widget)}
                  onMouseDown={(e) => startInteraction('mouse', 'move', e, widget)}
                >
                  <WidgetRenderer
                    widget={widget}
                    notes={notes}
                    activeNote={activeNote}
                    onSelectNote={onSelectNote}
                    onRemoveWidget={onRemove}
                  />
                  {isExpanded ? (
                    <button
                      type="button"
                      className="widget-collapse"
                      onClick={() => setExpandedWidget(null)}
                      aria-label={t('grid-collapse-widget')}
                    >
                      {t('grid-collapse-widget')}
                    </button>
                  ) : (
                    <button
                      type="button"
                      className="widget-expand"
                      onClick={() => setExpandedWidget(widget.id)}
                      aria-label={t('grid-expand-widget')}
                    >
                      {t('grid-expand-widget')}
                    </button>
                  )}
                </div>
                {!isExpanded && onRemove && (
                  <button
                    type="button"
                    className="widget-remove"
                    onClick={() => onRemove(widget.id)}
                    aria-label={t('grid-remove-widget')}
                  >
                    {t('grid-remove-widget')}
                  </button>
                )}
                {!isExpanded && onResize && (
                  <div
                    className="widget-resize-handle"
                    onPointerDown={(e) => startInteraction('pointer', 'resize', e, widget)}
                    onMouseDown={(e) => startInteraction('mouse', 'resize', e, widget)}
                    aria-label={t('grid-resize-widget')}
                  />
                )}
              </div>
            );
          })}
        </section>
      )}
    </div>
  );
}
