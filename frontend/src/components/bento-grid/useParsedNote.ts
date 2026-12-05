import { useEffect, useState } from 'react';
import { parseMarkdown } from '../../api/tauri';
import type { Note, ParseMarkdownResponse } from '../../types/ipc';

const DEFAULT_EXTENSIONS = ['tables', 'footnotes', 'strikethrough', 'tasklist', 'math'];
const parseCache = new Map<string, Promise<ParseMarkdownResponse>>();

function getCachedParse(content: string): Promise<ParseMarkdownResponse> {
  const existing = parseCache.get(content);
  if (existing) return existing;

  if (parseCache.size >= 50) {
    const oldestKey = parseCache.keys().next().value;
    if (oldestKey !== undefined) parseCache.delete(oldestKey);
  }

  const promise = parseMarkdown({ content, extensions: DEFAULT_EXTENSIONS }).catch((err) => {
    parseCache.delete(content);
    throw err;
  });
  parseCache.set(content, promise);
  return promise;
}

export function useParsedNote(note: Note | null | undefined): ParseMarkdownResponse | null {
  const content = note?.content ?? null;
  const [result, setResult] = useState<{
    content: string;
    data: ParseMarkdownResponse | null;
  } | null>(null);

  useEffect(() => {
    if (content === null) return;
    let active = true;
    getCachedParse(content)
      .then((res) => {
        if (active) setResult({ content, data: res });
      })
      .catch((err) => {
        console.error('Failed to parse note markdown:', err);
        if (active) setResult({ content, data: null });
      });
    return () => {
      active = false;
    };
  }, [content]);

  if (content === null || result?.content !== content) {
    return null;
  }
  return result.data;
}
