import type { Widget } from '../../types/ipc';

interface CalloutWidgetProps {
  widget: Widget;
  typeLabel: string;
}

/** Callout: admonition block. Renders a highlighted callout box. */
export function CalloutWidget({ widget, typeLabel }: CalloutWidgetProps) {
  return (
    <div className="widget-card">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className={`widget-type-badge widget-type-callout`}>callout</span>
      </div>
      <div className="widget-card-body">
        <div className="callout-block">
          {widget.fragment_id ? (
            <>{widget.fragment_id}</>
          ) : (
            <>
              <strong>Note:</strong>
              <span>{widget.note_id.slice(0, 8)}…</span>
            </>
          )}
        </div>
      </div>
      <div className="widget-toolbar">
        <button type="button" aria-label="Dismiss callout" title="Dismiss">
          ✕
        </button>
      </div>
    </div>
  );
}
