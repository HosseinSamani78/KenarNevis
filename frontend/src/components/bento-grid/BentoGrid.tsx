import { useState, useRef, useCallback, useEffect } from 'react'
import type { Widget, GridCoordinates } from '../../types/ipc'
import WidgetRenderer from './WidgetRenderer'
import './BentoGrid.css'

interface BentoGridProps {
  widgets: Widget[]
  columns?: number
  onAdd?: (widgetType: string) => void
  onRemove?: (widgetId: string) => void
  onMove?: (widgetId: string, coordinates: GridCoordinates) => void
  onResize?: (widgetId: string, coordinates: GridCoordinates) => void
}

interface DragState {
  id: string
  col_start: number
  row_start: number
  col_span: number
  row_span: number
  originX: number
  originY: number
  cellW: number
  cellH: number
}

/** Check whether two 1-based grid coordinate boxes overlap. */
export function overlaps(a: GridCoordinates, b: GridCoordinates): boolean {
  return (
    a.col_start < b.col_start + b.col_span &&
    a.col_start + a.col_span > b.col_start &&
    a.row_start < b.row_start + b.row_span &&
    a.row_start + a.row_span > b.row_start
  )
}

/** Tentative coordinates after dragging by (dx, dy) px, snapped to grid cells. */
function snapDrag(
  col_start: number,
  row_start: number,
  col_span: number,
  row_span: number,
  dx: number,
  dy: number,
  cellW: number,
  cellH: number,
  colCount: number,
): GridCoordinates {
  const newCol = Math.max(
    1,
    Math.min(colCount - col_span + 1, Math.round((col_start - 1 + dx / cellW)) + 1),
  )
  const newRow = Math.max(1, Math.round((row_start - 1 + dy / cellH)) + 1)
  return { row_start: newRow, col_start: newCol, row_span, col_span }
}

/** Tentative coordinates after resizing by (dx, dy) px, snapped to grid cells. */
function snapResize(
  col_start: number,
  row_start: number,
  col_span: number,
  row_span: number,
  dx: number,
  dy: number,
  cellW: number,
  cellH: number,
  colCount: number,
): GridCoordinates {
  const newColSpan = Math.max(1, Math.min(colCount - col_start + 1, col_span + Math.round(dx / cellW)))
  const newRowSpan = Math.max(1, row_span + Math.round(dy / cellH))
  return { row_start, col_start, row_span: newRowSpan, col_span: newColSpan }
}

export default function BentoGrid({
  widgets,
  columns: columnsProp = 12,
  onAdd,
  onRemove,
  onMove,
  onResize,
}: BentoGridProps) {
  const gridRef = useRef<HTMLDivElement>(null)
  const [expandedWidget, setExpandedWidget] = useState<string | null>(null)
  const [dragging, setDragging] = useState<DragState | null>(null)
  const [resizing, setResizing] = useState<DragState | null>(null)

  // Inferred column count from the rightmost occupied column; fallback to the prop.
  const columnCount = Math.max(
    columnsProp,
    ...widgets.map(w => w.coordinates.col_start + w.coordinates.col_span - 1),
  )

  // Coordinates used for rendering while a drag/resize is in progress (local, uncommitted).
  const displayCoords = useCallback(
    (widget: Widget): GridCoordinates => {
      const base = widget.coordinates
      if (dragging && dragging.id === widget.id) {
        return {
          row_start: dragging.row_start,
          col_start: dragging.col_start,
          row_span: dragging.row_span,
          col_span: dragging.col_span,
        }
      }
      if (resizing && resizing.id === widget.id) {
        return {
          row_start: resizing.row_start,
          col_start: resizing.col_start,
          row_span: resizing.row_span,
          col_span: resizing.col_span,
        }
      }
      return base
    },
    [dragging, resizing],
  )

  const otherCoords = useCallback(
    (id: string): GridCoordinates[] => widgets.filter(w => w.id !== id).map(w => w.coordinates),
    [widgets],
  )

  const startDrag = useCallback(
    (e: React.PointerEvent, widget: Widget) => {
      if (expandedWidget) return
      e.preventDefault()
      const el = gridRef.current
      if (!el) return
      const rect = el.getBoundingClientRect()
      const cellW = rect.width / columnCount
      const rowsUsed = Math.max(1, ...widgets.map(w => w.coordinates.row_start + w.coordinates.row_span - 1))
      const cellH = rect.height / rowsUsed
      const coords = widget.coordinates
      setDragging({
        id: widget.id,
        col_start: coords.col_start,
        row_start: coords.row_start,
        col_span: coords.col_span,
        row_span: coords.row_span,
        originX: e.clientX,
        originY: e.clientY,
        cellW,
        cellH,
      })
      const target = e.currentTarget as HTMLElement
      target.setPointerCapture(e.pointerId)
    },
    [widgets, columnCount, expandedWidget],
  )

  useEffect(() => {
    const onPointerMove = (e: PointerEvent) => {
      if (!dragging) return
      const dx = e.clientX - dragging.originX
      const dy = e.clientY - dragging.originY
      const tentative = snapDrag(
        dragging.col_start,
        dragging.row_start,
        dragging.col_span,
        dragging.row_span,
        dx,
        dy,
        dragging.cellW,
        dragging.cellH,
        columnCount,
      )
      const collides = otherCoords(dragging.id).some(c => overlaps(tentative, c))
      if (!collides) {
        setDragging(d => (d ? { ...d, col_start: tentative.col_start, row_start: tentative.row_start } : null))
      }
    }
    const onUp = () => {
      if (!dragging) return
      const { id, col_start, row_start, col_span, row_span } = dragging
      setDragging(null)
      onMove?.(id, { row_start, col_start, row_span, col_span })
    }
    window.addEventListener('pointermove', onPointerMove)
    window.addEventListener('pointerup', onUp)
    window.addEventListener('pointercancel', onUp)
    return () => {
      window.removeEventListener('pointermove', onPointerMove)
      window.removeEventListener('pointerup', onUp)
      window.removeEventListener('pointercancel', onUp)
    }
  }, [dragging, otherCoords, columnCount, onMove])

  useEffect(() => {
    const onMove = (e: PointerEvent) => {
      if (!resizing) return
      const dx = e.clientX - resizing.originX
      const dy = e.clientY - resizing.originY
      const tentative = snapResize(
        resizing.col_start,
        resizing.row_start,
        resizing.col_span,
        resizing.row_span,
        dx,
        dy,
        resizing.cellW,
        resizing.cellH,
        columnCount,
      )
      const collides = otherCoords(resizing.id).some(c => overlaps(tentative, c))
      if (!collides) {
        setResizing(d => (d ? { ...d, col_span: tentative.col_span, row_span: tentative.row_span } : null))
      }
    }
    const onUp = () => {
      if (!resizing) return
      const { id, col_start, row_start, col_span, row_span } = resizing
      setResizing(null)
      onResize?.(id, { row_start, col_start, row_span, col_span })
    }
    window.addEventListener('pointermove', onMove)
    window.addEventListener('pointerup', onUp)
    window.addEventListener('pointercancel', onUp)
    return () => {
      window.removeEventListener('pointermove', onMove)
      window.removeEventListener('pointerup', onUp)
      window.removeEventListener('pointercancel', onUp)
    }
  }, [resizing, otherCoords, columnCount, onResize])

  const startResize = useCallback(
    (e: React.PointerEvent, widget: Widget) => {
      if (expandedWidget) return
      e.preventDefault()
      e.stopPropagation()
      const el = gridRef.current
      if (!el) return
      const rect = el.getBoundingClientRect()
      const cellW = rect.width / columnCount
      const rowsUsed = Math.max(1, ...widgets.map(w => w.coordinates.row_start + w.coordinates.row_span - 1))
      const cellH = rect.height / rowsUsed
      const coords = widget.coordinates
      setResizing({
        id: widget.id,
        col_start: coords.col_start,
        row_start: coords.row_start,
        col_span: coords.col_span,
        row_span: coords.row_span,
        originX: e.clientX,
        originY: e.clientY,
        cellW,
        cellH,
      })
      const target = e.currentTarget as HTMLElement
      target.setPointerCapture(e.pointerId)
    },
    [widgets, columnCount, expandedWidget],
  )

  if (widgets.length === 0) {
    return (
      <section className="bento-grid-empty" ref={gridRef}>
        <h2>Bento Grid</h2>
        <p>No widgets yet.</p>
        {onAdd && <button type="button" onClick={() => onAdd('note')}>
          Add Widget
        </button>}
      </section>
    );
  }

  return (
    <section className="bento-grid" ref={gridRef}>
      {widgets.map(widget => {
        const isExpanded = expandedWidget === widget.id
        const { col_start, col_span, row_start, row_span } = displayCoords(widget)

        return (
          <div
            key={widget.id}
            className={`widget-card ${(dragging?.id === widget.id || resizing?.id === widget.id) ? 'is-moving' : ''}`}
            style={{
              gridColumn: isExpanded ? `1 / -1` : `${col_start} / span ${col_span}`,
              gridRow: `${row_start} / span ${row_span}`,
            }}
          >
            <div
              className="widget-drag-handle"
              onPointerDown={e => startDrag(e, widget)}
            >
              <WidgetRenderer widget={widget} />
              {isExpanded ? (
                <button
                  type="button"
                  className="widget-collapse"
                  onClick={() => setExpandedWidget(null)}
                  aria-label="Collapse widget"
                >
                  Collapse
                </button>
              ) : (
                <button
                  type="button"
                  className="widget-expand"
                  onClick={() => setExpandedWidget(widget.id)}
                  aria-label="Expand widget"
                >
                  Expand
                </button>
              )}
            </div>
            {!isExpanded && onRemove && (
              <button
                type="button"
                className="widget-remove"
                onClick={() => onRemove(widget.id)}
                aria-label="Remove widget"
              >
                Remove
              </button>
            )}
            {!isExpanded && onResize && (
              <div
                className="widget-resize-handle"
                onPointerDown={e => startResize(e, widget)}
                aria-label="Resize widget"
              />
            )}
          </div>
        );
      })}
    </section>
  );
}
