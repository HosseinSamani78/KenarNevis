import type { Widget } from '../../types/ipc';

interface NoteWidgetProps {
  widget: Widget;
  typeLabel: string;
}

/** Note: full markdown document. Renders the note content as the widget body. */
export function NoteWidget({ widget, typeLabel }: NoteWidgetProps) {
  return (
    <div className="widget-card">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className={`widget-type-badge widget-type-note`}>note</span>
      </div>
      <div className="widget-card-body">
        <div className="widget-content note-content">
          {widget.note_id && (
            <>
              <p>
                <strong>Note:</strong> {widget.note_id.slice(0, 8)}…
              </p>
              <p>Rendered markdown content appears here.</p>
            </>
          )}
        </div>
      </div>
      <div className="widget-toolbar">
        <button type="button" aria-label="Edit note" title="Edit">
          ↎
        </button>
        <button type="button" aria-label="Open full note" title="Open">
          ↗
        </button>
      </div>
    </div>
  );
}
