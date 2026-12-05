import type { Widget } from '../../types/ipc';

interface MermaidWidgetProps {
  widget: Widget;
  typeLabel: string;
}

/** Mermaid: diagram placeholder. Renders the diagram source until a Mermaid runtime is wired. */
export function MermaidWidget({ widget, typeLabel }: MermaidWidgetProps) {
  return (
    <div className="widget-card">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className={`widget-type-badge widget-type-mermaid`}>mermaid</span>
      </div>
      <div className="widget-card-body">
        <div className="mermaid-placeholder">
          <span>📈</span>
          <span>Diagram</span>
          <div className="mermaid-source">
            {widget.fragment_id ? widget.fragment_id : 'graph TD; A-->B;'}
          </div>
        </div>
      </div>
      <div className="widget-toolbar">
        <button type="button" aria-label="Edit diagram" title="Edit">
          ↎
        </button>
      </div>
    </div>
  );
}
