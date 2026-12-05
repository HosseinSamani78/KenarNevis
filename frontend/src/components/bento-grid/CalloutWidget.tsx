import type { CalloutBlock, CalloutKind, ParseMarkdownResponse, Widget } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import { resolveIndexedBlock } from './widgetBlockResolver';

interface CalloutWidgetProps {
  widget: Widget;
  typeLabel: string;
  parsedDocument: ParseMarkdownResponse | null;
  onRemoveWidget?: (widgetId: string) => void;
}

const CALLOUT_ICONS: Record<CalloutKind, string> = {
  note: 'ℹ',
  tip: '💡',
  important: '❗',
  warning: '⚠',
  caution: '⛔',
};

function resolveCallout(
  fragmentId: string | null | undefined,
  parsedDocument: ParseMarkdownResponse | null,
): CalloutBlock {
  const blocks = parsedDocument?.callout_blocks ?? [];
  const indexed = resolveIndexedBlock(blocks, fragmentId);
  if (indexed.block) return indexed.block;

  if (fragmentId) {
    const lower = fragmentId.trim().toLowerCase() as CalloutKind;
    const byKind = blocks.find((b) => b.kind === lower);
    if (byKind) return byKind;

    const inlineMatch = fragmentId.match(
      /^>\s*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*(?:\r?\n)?([\s\S]*)$/i,
    );
    if (inlineMatch) {
      return {
        kind: inlineMatch[1].toLowerCase() as CalloutKind,
        title: null,
        content: inlineMatch[2].replace(/^>\s?/gm, '').trim(),
        position: null,
      };
    }
  }

  if (blocks[0]) return blocks[0];

  return {
    kind: 'note',
    title: null,
    content: fragmentId ?? '',
    position: null,
  };
}

/** Callout: GFM admonition renderer supporting note, tip, important, warning, and caution. */
export function CalloutWidget({
  widget,
  typeLabel,
  parsedDocument,
  onRemoveWidget,
}: CalloutWidgetProps) {
  const { t } = useI18n();
  const callout = resolveCallout(widget.fragment_id, parsedDocument);
  const heading = callout.title || callout.kind;

  return (
    <div className="widget-inner">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className="widget-type-badge widget-type-callout">
          {callout.kind}
        </span>
      </div>
      <div className="widget-card-body">
        <div className={`callout-block callout-${callout.kind}`} dir="auto">
          <div className="callout-header">
            <span aria-hidden="true">{CALLOUT_ICONS[callout.kind]}</span>
            <strong className="callout-kind">{heading}</strong>
          </div>
          {callout.content && <p className="callout-body">{callout.content}</p>}
        </div>
      </div>
      <div className="widget-toolbar">
        <button
          type="button"
          onClick={() => onRemoveWidget?.(widget.id)}
          aria-label={t('widget-dismiss-callout')}
          title={t('widget-dismiss-callout')}
        >
          ✕
        </button>
      </div>
    </div>
  );
}
