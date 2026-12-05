import { describe, expect, it } from 'vitest';
import type { GridCoordinates, Widget } from '../../types/ipc';
import { getWidgetCoordinates, overlaps, snapDrag, snapResize } from './gridHelpers';

const coords = (c: Partial<GridCoordinates>): GridCoordinates => ({
  row_start: 1,
  col_start: 1,
  row_span: 1,
  col_span: 1,
  ...c,
});

describe('overlaps', () => {
  it('detects same position overlap', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1 }), coords({ row_start: 1, col_start: 1 }))).toBe(true);
  });

  it('detects partial row overlap', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, col_span: 3 }), coords({ row_start: 1, col_start: 3 }))).toBe(true);
  });

  it('detects partial column overlap', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, row_span: 3 }), coords({ row_start: 3, col_start: 1 }))).toBe(true);
  });

  it('reports no overlap for adjacent rows', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, row_span: 2 }), coords({ row_start: 3, col_start: 1 }))).toBe(false);
  });

  it('reports no overlap for adjacent columns', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, col_span: 2 }), coords({ row_start: 1, col_start: 3 }))).toBe(false);
  });

  it('reports no overlap for diagonal widgets', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1 }), coords({ row_start: 3, col_start: 3 }))).toBe(false);
  });
});

describe('getWidgetCoordinates', () => {
  it('resolves breakpoint-specific coordinates and falls back cleanly', () => {
    const widget: Widget = {
      id: 'w1',
      note_id: 'n1',
      widget_type: 'note',
      coordinates: {
        desktop: coords({ row_start: 1, col_start: 5, row_span: 2, col_span: 4 }),
        mobile: coords({ row_start: 2, col_start: 1, row_span: 2, col_span: 4 }),
      },
      fragment_id: null,
      created_at: '2026-12-05T00:00:00Z',
      updated_at: '2026-12-05T00:00:00Z',
    };

    expect(getWidgetCoordinates(widget, 'mobile')).toEqual(
      coords({ row_start: 2, col_start: 1, row_span: 2, col_span: 4 }),
    );
    expect(getWidgetCoordinates(widget, 'tablet')).toEqual(
      coords({ row_start: 1, col_start: 5, row_span: 2, col_span: 4 }),
    );
  });
});

describe('snapDrag and snapResize', () => {
  it('snaps drag deltas and clamps to 1-based column bounds', () => {
    expect(
      snapDrag({
        box: coords({ row_start: 1, col_start: 1, row_span: 2, col_span: 4 }),
        dx: 200,
        dy: 100,
        cellW: 100,
        cellH: 50,
        colCount: 12,
      }),
    ).toEqual({
      row_start: 3,
      col_start: 3,
      row_span: 2,
      col_span: 4,
    });
    // Clamps past right edge (max col_start = 12 - 4 + 1 = 9) and past row 1 / col 1
    expect(
      snapDrag({
        box: coords({ row_start: 2, col_start: 7, row_span: 2, col_span: 4 }),
        dx: 1000,
        dy: -500,
        cellW: 100,
        cellH: 50,
        colCount: 12,
      }),
    ).toEqual({
      row_start: 1,
      col_start: 9,
      row_span: 2,
      col_span: 4,
    });
    // RTL flips horizontal drag direction
    expect(
      snapDrag({
        box: coords({ row_start: 1, col_start: 1, row_span: 2, col_span: 4 }),
        dx: -200,
        dy: 0,
        cellW: 100,
        cellH: 50,
        colCount: 12,
        isRtl: true,
      }),
    ).toEqual({
      row_start: 1,
      col_start: 3,
      row_span: 2,
      col_span: 4,
    });
  });

  it('snaps resize deltas and clamps spans to minimum 1 and column limit', () => {
    expect(
      snapResize({
        box: coords({ row_start: 1, col_start: 9, row_span: 2, col_span: 2 }),
        dx: 500,
        dy: 100,
        cellW: 100,
        cellH: 50,
        colCount: 12,
      }),
    ).toEqual({
      row_start: 1,
      col_start: 9,
      row_span: 4,
      col_span: 4,
    });
    expect(
      snapResize({
        box: coords({ row_start: 1, col_start: 1, row_span: 2, col_span: 2 }),
        dx: -500,
        dy: -500,
        cellW: 100,
        cellH: 50,
        colCount: 12,
      }),
    ).toEqual({
      row_start: 1,
      col_start: 1,
      row_span: 1,
      col_span: 1,
    });
  });
});
