import type { Note, ParseMarkdownResponse, Widget } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import { stripUnsafeTags } from '../../utils/html';

interface NoteWidgetProps {
  widget: Widget;
  typeLabel: string;
  targetNote: Note | null;
  parsedDocument: ParseMarkdownResponse | null;
  onSelectNote?: (noteId: string) => void;
}

/** Note: renders the target note's title and parsed MarkdownDocument HTML. */
export function NoteWidget({
  widget,
  typeLabel,
  targetNote,
  parsedDocument,
  onSelectNote,
}: NoteWidgetProps) {
  const { t } = useI18n();
  const html = parsedDocument?.html ? stripUnsafeTags(parsedDocument.html) : '';

  return (
    <div className="widget-inner">
      <div className="widget-card-header">
        <span className="widget-card-title">
          {targetNote?.title || typeLabel}
        </span>
        <span className="widget-type-badge widget-type-note">{typeLabel}</span>
      </div>
      <div className="widget-card-body">
        {html ? (
          <div
            className="widget-content note-content"
            dangerouslySetInnerHTML={{ __html: html }}
          />
        ) : targetNote ? (
          <div className="widget-content note-content">
            <p>{targetNote.content}</p>
          </div>
        ) : (
          <div className="widget-content note-content">
            <p>{widget.note_id}</p>
          </div>
        )}
      </div>
      <div className="widget-toolbar">
        <button
          type="button"
          onClick={() => onSelectNote?.(widget.note_id)}
          aria-label={t('widget-edit-note')}
          title={t('action-edit')}
        >
          ↎
        </button>
        <button
          type="button"
          onClick={() => onSelectNote?.(widget.note_id)}
          aria-label={t('widget-open-note')}
          title={t('action-open')}
        >
          ↗
        </button>
      </div>
    </div>
  );
}
