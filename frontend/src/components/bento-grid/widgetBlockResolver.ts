/**
 * Resolve a block from a parsed MarkdownDocument list by numeric index string
 * in `fragment_id`, returning either the matched block or `null` if non-numeric.
 */
export function resolveIndexedBlock<T>(
  blocks: readonly T[],
  fragmentId: string | null | undefined,
): { block: T | null; isNumericIndex: boolean } {
  const trimmed = fragmentId?.trim() ?? '';
  if (trimmed && /^\d+$/.test(trimmed)) {
    const idx = Number(trimmed);
    return { block: blocks[idx] ?? null, isNumericIndex: true };
  }
  return { block: null, isNumericIndex: false };
}
