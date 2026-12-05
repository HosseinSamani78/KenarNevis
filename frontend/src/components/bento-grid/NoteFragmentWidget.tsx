import type { Note, Widget } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';

interface NoteFragmentWidgetProps {
  widget: Widget;
  typeLabel: string;
  targetNote: Note | null;
  fragmentSelector: string | null;
  onSelectNote?: (noteId: string) => void;
}

function extractExcerpt(note: Note | null, selector: string | null): string {
  if (!note) return selector ?? '…';
  const body = note.content.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '');
  const lines = body.split(/\r?\n/);

  if (selector) {
    const normalized = selector.replace(/^#/, '').trim().toLowerCase();
    const headingIdx = lines.findIndex((line) => {
      const m = line.match(/^(#{1,6})\s+(.+)$/);
      if (!m) return false;
      const text = m[2].trim().toLowerCase();
      const slug = text.replace(/\s+/g, '-');
      return text === normalized || slug === normalized || text.includes(normalized);
    });

    if (headingIdx !== -1) {
      const level = lines[headingIdx].match(/^(#{1,6})/)?.[1].length ?? 1;
      const sectionLines: string[] = [];
      for (let i = headingIdx + 1; i < lines.length; i += 1) {
        const nextHeading = lines[i].match(/^(#{1,6})\s+/);
        if (nextHeading && nextHeading[1].length <= level) break;
        sectionLines.push(lines[i]);
      }
      const section = sectionLines.join('\n').trim();
      if (section) return section;
    }

    const matchingPara = body
      .split(/\n\s*\n/)
      .find((p) => p.toLowerCase().includes(normalized));
    if (matchingPara) return matchingPara.trim();
  }

  const firstParagraph = body
    .split(/\n\s*\n/)
    .map((p) => p.trim())
    .find((p) => p.length > 0 && !p.startsWith('#'));
  return firstParagraph ?? (selector || body.trim() || '…');
}

/** NoteFragment: linked excerpt of a note with source navigation. */
export function NoteFragmentWidget({
  widget,
  typeLabel,
  targetNote,
  fragmentSelector,
  onSelectNote,
}: NoteFragmentWidgetProps) {
  const { t } = useI18n();
  const excerpt = extractExcerpt(targetNote, fragmentSelector);
  const sourceId = targetNote?.id ?? widget.note_id;

  return (
    <div className="widget-inner">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className="widget-type-badge widget-type-note-fragment">{typeLabel}</span>
      </div>
      <div className="widget-card-body">
        <div className="widget-content">
          <blockquote className="fragment-excerpt" dir="auto">
            {excerpt}
          </blockquote>
          <div className="fragment-source">
            {targetNote?.title ?? sourceId}
          </div>
        </div>
      </div>
      <div className="widget-toolbar">
        <button
          type="button"
          onClick={() => onSelectNote?.(sourceId)}
          aria-label={t('widget-goto-source')}
          title={t('widget-goto-source')}
        >
          ↗
        </button>
      </div>
    </div>
  );
}
