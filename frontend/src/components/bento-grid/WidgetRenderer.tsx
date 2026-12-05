import type { Note, Widget, WidgetType } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import { useParsedNote } from './useParsedNote';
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

const PARSED_WIDGET_TYPES = new Set<WidgetType>(['note', 'callout', 'mermaid', 'math']);

export interface WidgetRendererProps {
  widget: Widget;
  notes?: Note[];
  activeNote?: Note | null;
  onSelectNote?: (noteId: string) => void;
  onRemoveWidget?: (widgetId: string) => void;
}

/** Dispatches to the correct live per-type renderer. */
export default function WidgetRenderer({
  widget,
  notes = [],
  activeNote = null,
  onSelectNote,
  onRemoveWidget,
}: WidgetRendererProps) {
  const { t } = useI18n();
  const typeLabel = t(TYPE_DISPLAY[widget.widget_type]);

  let targetNote = notes.find((n) => n.id === widget.note_id) ?? activeNote;
  let fragmentSelector: string | null = widget.fragment_id ?? null;

  if (widget.widget_type === 'note_fragment' && widget.fragment_id?.includes('#')) {
    const [prefix, selector] = widget.fragment_id.split('#', 2);
    const linked = notes.find((n) => n.id === prefix);
    if (linked) {
      targetNote = linked;
      fragmentSelector = selector ?? null;
    }
  }

  const parsedDocument = useParsedNote(
    PARSED_WIDGET_TYPES.has(widget.widget_type) ? targetNote : null,
  );

  switch (widget.widget_type) {
    case 'note':
      return (
        <NoteWidget
          widget={widget}
          typeLabel={typeLabel}
          targetNote={targetNote}
          parsedDocument={parsedDocument}
          onSelectNote={onSelectNote}
        />
      );
    case 'note_fragment':
      return (
        <NoteFragmentWidget
          widget={widget}
          typeLabel={typeLabel}
          targetNote={targetNote}
          fragmentSelector={fragmentSelector}
          onSelectNote={onSelectNote}
        />
      );
    case 'embed':
      return (
        <EmbedWidget
          widget={widget}
          typeLabel={typeLabel}
          targetNote={targetNote}
        />
      );
    case 'callout':
      return (
        <CalloutWidget
          widget={widget}
          typeLabel={typeLabel}
          parsedDocument={parsedDocument}
          onRemoveWidget={onRemoveWidget}
        />
      );
    case 'mermaid':
      return (
        <MermaidWidget
          widget={widget}
          typeLabel={typeLabel}
          parsedDocument={parsedDocument}
        />
      );
    case 'math':
      return (
        <MathWidget
          widget={widget}
          typeLabel={typeLabel}
          parsedDocument={parsedDocument}
        />
      );
    default:
      return (
        <EmbedWidget
          widget={widget}
          typeLabel={typeLabel}
          targetNote={targetNote}
        />
      );
  }
}
