import type { Widget } from '../../types/ipc';

interface NoteFragmentWidgetProps {
  widget: Widget;
  typeLabel: string;
}

/** NoteFragment: linked excerpt of a note. Shows a quoted fragment with a source link. */
export function NoteFragmentWidget({ widget, typeLabel }: NoteFragmentWidgetProps) {
  return (
    <div className="widget-card">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className={`widget-type-badge widget-type-note-fragment`}>fragment</span>
      </div>
      <div className="widget-card-body">
        <div className="widget-content">
          <div className="fragment-excerpt">
            “{widget.fragment_id ?? '…'}”
          </div>
          {widget.note_id && (
            <div className="fragment-source">
              From note {widget.note_id.slice(0, 8)}…
            </div>
          )}
        </div>
      </div>
      <div className="widget-toolbar">
        <button type="button" aria-label="Go to source note" title="Go to source">
          ↗
        </button>
      </div>
    </div>
  );
}
