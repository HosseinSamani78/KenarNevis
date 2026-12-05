import type { GridCoordinates, Widget } from '../../types/ipc';

const FALLBACK_COORDS: GridCoordinates = {
  row_start: 1,
  col_start: 1,
  row_span: 2,
  col_span: 4,
};

export interface GridPointerStep {
  box: GridCoordinates;
  dx: number;
  dy: number;
  cellW: number;
  cellH: number;
  colCount: number;
  isRtl?: boolean;
}

/** Resolve a widget's 1-based coordinates for `breakpointName`, falling back to any defined breakpoint. */
export function getWidgetCoordinates(
  widget: Widget,
  breakpointName = 'desktop',
): GridCoordinates {
  const direct = widget.coordinates?.[breakpointName];
  if (direct) return direct;
  const firstAvailable = widget.coordinates ? Object.values(widget.coordinates)[0] : undefined;
  return firstAvailable ?? FALLBACK_COORDS;
}

/** Check whether two 1-based grid coordinate boxes overlap. */
export function overlaps(a: GridCoordinates, b: GridCoordinates): boolean {
  return (
    a.col_start < b.col_start + b.col_span &&
    a.col_start + a.col_span > b.col_start &&
    a.row_start < b.row_start + b.row_span &&
    a.row_start + a.row_span > b.row_start
  );
}

/** Tentative coordinates after dragging by (dx, dy) px, snapped and clamped to grid bounds. */
export function snapDrag({
  box,
  dx,
  dy,
  cellW,
  cellH,
  colCount,
  isRtl = false,
}: GridPointerStep): GridCoordinates {
  const safeCellW = Math.max(1, cellW);
  const safeCellH = Math.max(1, cellH);
  const effectiveDx = isRtl ? -dx : dx;
  const maxColStart = Math.max(1, colCount - box.col_span + 1);
  const newCol = Math.max(
    1,
    Math.min(maxColStart, Math.round(box.col_start - 1 + effectiveDx / safeCellW) + 1),
  );
  const newRow = Math.max(1, Math.round(box.row_start - 1 + dy / safeCellH) + 1);
  return {
    row_start: newRow,
    col_start: newCol,
    row_span: box.row_span,
    col_span: box.col_span,
  };
}

/** Tentative coordinates after resizing by (dx, dy) px, snapped and clamped to grid bounds. */
export function snapResize({
  box,
  dx,
  dy,
  cellW,
  cellH,
  colCount,
  isRtl = false,
}: GridPointerStep): GridCoordinates {
  const safeCellW = Math.max(1, cellW);
  const safeCellH = Math.max(1, cellH);
  const effectiveDx = isRtl ? -dx : dx;
  const maxColSpan = Math.max(1, colCount - box.col_start + 1);
  const newColSpan = Math.max(
    1,
    Math.min(maxColSpan, box.col_span + Math.round(effectiveDx / safeCellW)),
  );
  const newRowSpan = Math.max(1, box.row_span + Math.round(dy / safeCellH));
  return {
    row_start: box.row_start,
    col_start: box.col_start,
    row_span: newRowSpan,
    col_span: newColSpan,
  };
}
