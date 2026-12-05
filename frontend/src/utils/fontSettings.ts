import type { FontSettings } from '../types/ipc';

/** Type guard verifying a frontmatter `font_settings` payload matches `FontSettings`. */
export function isValidFontSettings(value: unknown): value is FontSettings {
  if (!value || typeof value !== 'object') return false;
  const v = value as Record<string, unknown>;
  return (
    typeof v.family === 'string' &&
    typeof v.fallback_family === 'string' &&
    typeof v.size === 'number' &&
    typeof v.weight === 'number' &&
    typeof v.line_height === 'number' &&
    typeof v.letter_spacing === 'number' &&
    typeof v.rtl_override === 'boolean'
  );
}
