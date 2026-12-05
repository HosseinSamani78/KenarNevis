import { describe, expect, it } from 'vitest'
import type { GridCoordinates } from '../../types/ipc'
import { overlaps } from './BentoGrid'

const coords = (c: Partial<GridCoordinates>) => ({
  row_start: 1,
  col_start: 1,
  row_span: 1,
  col_span: 1,
  ...c,
})

describe('overlaps', () => {
  it('detects same position overlap', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1 }), coords({ row_start: 1, col_start: 1 }))).toBe(true)
  })

  it('detects partial row overlap', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, col_span: 3 }), coords({ row_start: 1, col_start: 3 }))).toBe(true)
  })

  it('detects partial column overlap', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, row_span: 3 }), coords({ row_start: 3, col_start: 1 }))).toBe(true)
  })

  it('reports no overlap for adjacent rows', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, row_span: 2 }), coords({ row_start: 3, col_start: 1 }))).toBe(false)
  })

  it('reports no overlap for adjacent columns', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1, col_span: 2 }), coords({ row_start: 1, col_start: 3 }))).toBe(false)
  })

  it('reports no overlap for diagonal widgets', () => {
    expect(overlaps(coords({ row_start: 1, col_start: 1 }), coords({ row_start: 3, col_start: 3 }))).toBe(false)
  })
})
