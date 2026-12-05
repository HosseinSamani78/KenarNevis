import { useEffect, useState } from 'react';
import { readFile } from '../../api/tauri';
import { useI18n } from '../../i18n/useI18n';
import type { Note, Widget } from '../../types/ipc';

interface EmbedWidgetProps {
  widget: Widget;
  typeLabel: string;
  targetNote: Note | null;
}

function isImageUrl(src: string): boolean {
  return (
    /^data:image\//i.test(src) ||
    /\.(png|jpe?g|gif|svg|webp|bmp|avif)(\?.*)?$/i.test(src)
  );
}

function isWebUrl(src: string): boolean {
  return /^https?:\/\//i.test(src) || /^about:/i.test(src);
}

function isLocalPath(src: string): boolean {
  return src.startsWith('/') || src.startsWith('file://');
}

/** Embed: renders image, local file preview (via TauriBridge), or sandboxed iframe. */
export function EmbedWidget({ widget, typeLabel, targetNote }: EmbedWidgetProps) {
  const { t } = useI18n();
  const source =
    widget.fragment_id ??
    (typeof targetNote?.frontmatter?.embed_url === 'string'
      ? targetNote.frontmatter.embed_url
      : '');

  const [fileResult, setFileResult] = useState<{
    source: string;
    contents: string | null;
    error: string | null;
  } | null>(null);

  useEffect(() => {
    if (!source || isImageUrl(source) || isWebUrl(source) || !isLocalPath(source)) {
      return;
    }
    let active = true;
    const path = source.replace(/^file:\/\//, '');
    readFile({ path })
      .then((res) => {
        if (active) {
          setFileResult({ source, contents: res.contents, error: null });
        }
      })
      .catch((err) => {
        if (active) {
          setFileResult({
            source,
            contents: null,
            error: err instanceof Error ? err.message : String(err),
          });
        }
      });
    return () => {
      active = false;
    };
  }, [source]);

  const fileText = fileResult?.source === source ? fileResult.contents : null;
  const fileError = fileResult?.source === source ? fileResult.error : null;

  return (
    <div className="widget-inner">
      <div className="widget-card-header">
        <span className="widget-card-title">{typeLabel}</span>
        <span className="widget-type-badge widget-type-embed">{typeLabel}</span>
      </div>
      <div className="widget-card-body">
        {!source ? (
          <div className="embed-empty">
            <span>{targetNote?.title || t('widget-no-embed')}</span>
          </div>
        ) : isImageUrl(source) ? (
          <img
            src={source}
            alt={`${typeLabel}: ${targetNote?.title ?? source}`}
            className="embed-image"
          />
        ) : isWebUrl(source) ? (
          <iframe
            src={source}
            title={`${typeLabel}: ${source}`}
            sandbox="allow-scripts allow-same-origin"
            className="embed-frame"
          />
        ) : fileError ? (
          <p className="embed-error">{fileError}</p>
        ) : fileText !== null ? (
          <pre className="embed-file">{fileText}</pre>
        ) : (
          <div className="widget-content">{source}</div>
        )}
      </div>
    </div>
  );
}
