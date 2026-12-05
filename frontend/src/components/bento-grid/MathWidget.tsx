import type { Widget } from '../../types/ipc';

interface MathWidgetProps {
  widget: Widget;
  typeLabel: string;
}

/** Math: KaTeX equation placeholder. Renders the equation source until KaTeX is wired. */
export function MathWidget({ widget, typeLabel }: MathWidgetProps) {
  return (
    <div className="widget-card">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className={`widget-type-badge widget-type-math`}>math</span>
      </div>
      <div className="widget-card-body">
        <div className="math-placeholder">
          <span>∑</span>
          <span>Equation</span>
          <div className="math-source">
            {widget.fragment_id ? widget.fragment_id : 'E = mc^2'}
          </div>
        </div>
      </div>
      <div className="widget-toolbar">
        <button type="button" aria-label="Edit equation" title="Edit">
          ↎
        </button>
      </div>
    </div>
  );
}
