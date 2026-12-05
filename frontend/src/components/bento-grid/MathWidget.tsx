import { useMemo } from 'react';
import type { MathBlock, ParseMarkdownResponse, Widget } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import { renderLatexToMathML } from './mathRenderer';
import { resolveIndexedBlock } from './widgetBlockResolver';

interface MathWidgetProps {
  widget: Widget;
  typeLabel: string;
  parsedDocument: ParseMarkdownResponse | null;
}

function resolveMathBlock(
  fragmentId: string | null | undefined,
  parsedDocument: ParseMarkdownResponse | null,
): MathBlock | null {
  const blocks = parsedDocument?.math_blocks ?? [];
  const indexed = resolveIndexedBlock(blocks, fragmentId);
  if (indexed.block) return indexed.block;
  if (!indexed.isNumericIndex && fragmentId) {
    return { display: true, latex: fragmentId, position: null };
  }
  return blocks[0] ?? null;
}

/** Math: renders LaTeX equations into KaTeX-compatible MathML. */
export function MathWidget({
  widget,
  typeLabel,
  parsedDocument,
}: MathWidgetProps) {
  const { t } = useI18n();
  const resolved = resolveMathBlock(widget.fragment_id, parsedDocument);
  const mathml = useMemo(
    () => (resolved ? renderLatexToMathML(resolved.latex, resolved.display) : ''),
    [resolved],
  );

  return (
    <div className="widget-inner">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className="widget-type-badge widget-type-math">{typeLabel}</span>
      </div>
      <div className="widget-card-body">
        {mathml ? (
          <div
            className="katex-rendered"
            dir="ltr"
            dangerouslySetInnerHTML={{ __html: mathml }}
          />
        ) : (
          <p className="widget-content">{t('widget-no-math')}</p>
        )}
      </div>
    </div>
  );
}
