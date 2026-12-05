import type { Note } from '../../types/ipc';

/**
 * Matches leading YAML frontmatter fences (including empty `---\n---\n`), mirroring
 * Rust `persistence::split_yaml_frontmatter`. Per ADR-0004, YAML parsing always runs
 * in Rust (`parse_markdown`); the frontend only detects fence boundaries and forwards
 * Rust-parsed metadata.
 */
export const FRONTMATTER_REGEX = /^---\r?\n(?:[\s\S]*?\r?\n)?---(?:\r?\n|$)/;
const RESERVED_KEYS = new Set(['id', 'title', 'created_at', 'updated_at']);

export interface NoteSavePayload {
  content: string;
  title?: string;
  frontmatter?: Record<string, unknown>;
}

function formatYamlScalar(value: string): string {
  if (
    value === '' ||
    /[:#[\]{}&*!|>'"%@`\n\r]/.test(value) ||
    /^\s|\s$/.test(value) ||
    /^(true|false|null|~|-?\d+(?:\.\d+)?)$/i.test(value)
  ) {
    return JSON.stringify(value);
  }
  return value;
}

function formatYamlEntry(key: string, value: unknown): string[] {
  if (Array.isArray(value)) {
    if (value.length === 0) return [`${key}: []`];
    const allScalars = value.every(
      (item) => typeof item === 'string' || typeof item === 'number' || typeof item === 'boolean',
    );
    if (allScalars) {
      return [`${key}:`, ...value.map((item) => `  - ${typeof item === 'string' ? formatYamlScalar(item) : String(item)}`)];
    }
    return [`${key}: ${JSON.stringify(value)}`];
  }
  if (typeof value === 'string') {
    return [`${key}: ${formatYamlScalar(value)}`];
  }
  if (typeof value === 'number' || typeof value === 'boolean') {
    return [`${key}: ${String(value)}`];
  }
  if (value === null || value === undefined) {
    return [`${key}: null`];
  }
  return [`${key}: ${JSON.stringify(value)}`];
}

function hasUserFrontmatterKeys(frontmatter: Record<string, unknown> | undefined): boolean {
  if (!frontmatter) return false;
  return Object.keys(frontmatter).some((k) => !RESERVED_KEYS.has(k) && k !== 'font_settings');
}

/**
 * Reconstruct editable YAML frontmatter for `MarkdownEditor` when a persisted `Note`
 * carries non-internal frontmatter keys (since `PersistenceLayer` splits YAML from `note.content`).
 */
export function formatNoteForEditor(
  note: Note | null | undefined,
  fallbackContent: string,
): string {
  if (!note) return fallbackContent;
  if (FRONTMATTER_REGEX.test(note.content)) return note.content;
  if (!hasUserFrontmatterKeys(note.frontmatter)) return note.content;

  const lines: string[] = ['---'];
  if (note.title) {
    lines.push(...formatYamlEntry('title', note.title));
  }
  for (const [key, value] of Object.entries(note.frontmatter)) {
    if (RESERVED_KEYS.has(key) || key === 'font_settings') continue;
    lines.push(...formatYamlEntry(key, value));
  }
  lines.push('---', '');

  return `${lines.join('\n')}${note.content}`;
}

/** Build a `NoteSavePayload` from raw editor text and Rust-parsed frontmatter metadata. */
export function buildNoteUpdateFromEditor(
  rawContent: string,
  parsedFrontmatter: Record<string, unknown> | undefined,
  existingNote: Note | null | undefined,
): NoteSavePayload {
  const match = FRONTMATTER_REGEX.exec(rawContent);
  const existingFontSettings = existingNote?.frontmatter?.font_settings;

  if (!match) {
    if (hasUserFrontmatterKeys(existingNote?.frontmatter)) {
      return {
        content: rawContent,
        frontmatter:
          existingFontSettings !== undefined ? { font_settings: existingFontSettings } : {},
      };
    }
    return { content: rawContent };
  }

  const body = rawContent.slice(match[0].length);
  const fm = parsedFrontmatter ?? {};
  const rawTitle = fm.title;
  const title =
    typeof rawTitle === 'string' && rawTitle.trim().length > 0 ? rawTitle.trim() : undefined;

  const nextFrontmatter: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(fm)) {
    if (RESERVED_KEYS.has(key)) continue;
    nextFrontmatter[key] = value;
  }
  if (existingFontSettings !== undefined && !('font_settings' in nextFrontmatter)) {
    nextFrontmatter.font_settings = existingFontSettings;
  }

  return {
    content: body,
    ...(title !== undefined ? { title } : {}),
    frontmatter: nextFrontmatter,
  };
}

export function buildFrontmatterTemplate(note: Note | null | undefined): string {
  const titleLine = note?.title ? `title: ${formatYamlScalar(note.title)}` : 'title:';
  return `---\n${titleLine}\ntags: []\n---\n\n`;
}
