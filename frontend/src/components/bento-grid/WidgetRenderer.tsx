import type { Widget, WidgetType } from '../../types/ipc';
import { useI18n } from '../../i18n/context';
import { NoteWidget } from './NoteWidget';
import { NoteFragmentWidget } from './NoteFragmentWidget';
import { EmbedWidget } from './EmbedWidget';
import { CalloutWidget } from './CalloutWidget';
import { MermaidWidget } from './MermaidWidget';
import { MathWidget } from './MathWidget';

const TYPE_DISPLAY: Record<WidgetType, string> = {
  note: 'widget-note',
  note_fragment: 'widget-note-fragment',
  embed: 'widget-embed',
  callout: 'widget-callout',
  mermaid: 'widget-mermaid',
  math: 'widget-math',
};

/** Dispatches to the correct per-type renderer. */
export default function WidgetRenderer({ widget }: { widget: Widget }) {
  const { t } = useI18n();
  const typeLabel = t(TYPE_DISPLAY[widget.widget_type]);

  switch (widget.widget_type) {
    case 'note':
      return <NoteWidget widget={widget} typeLabel={typeLabel} />;
    case 'note_fragment':
      return <NoteFragmentWidget widget={widget} typeLabel={typeLabel} />;
    case 'embed':
      return <EmbedWidget widget={widget} typeLabel={typeLabel} />;
    case 'callout':
      return <CalloutWidget widget={widget} typeLabel={typeLabel} />;
    case 'mermaid':
      return <MermaidWidget widget={widget} typeLabel={typeLabel} />;
    case 'math':
      return <MathWidget widget={widget} typeLabel={typeLabel} />;
    default:
      return <EmbedWidget widget={widget} typeLabel={typeLabel} />;
  }
}
