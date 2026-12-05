import type { Widget } from '../../types/ipc';

interface EmbedWidgetProps {
  widget: Widget;
  typeLabel: string;
}

/** Embed: image/file/iframe placeholder. Renders a placeholder until a real embed source is wired. */
export function EmbedWidget({ widget, typeLabel }: EmbedWidgetProps) {
  return (
    <div className="widget-card">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className={`widget-type-badge widget-type-embed`}>embed</span>
      </div>
      <div className="widget-card-body">
        <div className="embed-placeholder">
          <span>📎</span>
          <span>Embed</span>
          <div className="widget-content">{widget.note_id ?? 'No source'}</div>
        </div>
      </div>
      <div className="widget-toolbar">
        <button type="button" aria-label="Attach file" title="Attach">
          📎
        </button>
      </div>
    </div>
  );
}
