import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { parseMarkdown, getFontSettings } from '../../api/tauri';
import type { FontSettings, ParseMarkdownRequest } from '../../types/ipc';
import { useI18n } from '../../i18n/context';

/**
 * Matches a YAML frontmatter block at the very start of the document:
 *   ---\n<yaml>\n---
 */
const FRONTMATTER_REGEX = /^---\s*\n([\s\S]*?)\n---\s*\n/;

type EditorView = 'split' | 'edit' | 'preview';
type TextDirection = 'ltr' | 'rtl' | 'auto';

const DEFAULT_CONTENT = `# Welcome to KenarNevis

Write markdown here. The preview updates live.

Try mixing directions:

- English (LTR) text
- متن فارسی (RTL) text
- Mixed: سلام hello мир

## Frontmatter

Start a document with \`---\` to edit YAML frontmatter:

\`\`\`yaml
---
title: My Note
tags: [draft, persian]
---
\`\`\`

## Math and callouts

Inline math: \\( E = mc^2 \\)

> [!note]
> This is a callout block.
`;

export interface MarkdownEditorProps {
  className?: string;
  initialContent?: string;
}

export default function MarkdownEditor({
  className,
  initialContent,
}: MarkdownEditorProps = {}) {
  const { t } = useI18n();
  const [content, setContent] = useState(initialContent ?? DEFAULT_CONTENT);
  const [preview, setPreview] = useState('');
  const [fontSettings, setFontSettings] = useState<FontSettings | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [view, setView] = useState<EditorView>('split');
  const [dir, setDir] = useState<TextDirection>('ltr');
  const [hasFrontmatter, setHasFrontmatter] = useState(false);
  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const debounceTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const clearDebounce = () => {
    clearTimeout(debounceTimer.current ?? undefined);
    debounceTimer.current = null;
  };

  // Load font settings from the backend and apply them to the editor.
  useEffect(() => {
    let mounted = true;
    getFontSettings()
      .then((settings) => {
        if (mounted) {
          setFontSettings(settings);
          setIsLoading(false);
        }
      })
      .catch((err) => {
        console.error('Failed to load font settings:', err);
        if (mounted) setIsLoading(false);
      });
    return () => {
      mounted = false;
    };
  }, []);

  // Detect frontmatter whenever content changes.
  useEffect(() => {
    setHasFrontmatter(FRONTMATTER_REGEX.test(content));
  }, [content]);

  // Debounced markdown parse -> preview.
  const parse = useCallback(async (value: string) => {
    const request: ParseMarkdownRequest = {
      content: value,
      extensions: ['tables', 'footnotes', 'strikethrough', 'tasklist', 'math'],
    };
    try {
      const response = await parseMarkdown(request);
      setPreview(response.html);
    } catch (err) {
      console.error('Failed to parse markdown:', err);
      setPreview(`<p class="editor-error">${t('error-generic')}</p>`);
    }
  }, [t]);

  const handleChange = useCallback(
    (e: React.ChangeEvent<HTMLTextAreaElement>) => {
      setContent(e.target.value);
      clearDebounce();
      debounceTimer.current = setTimeout(() => parse(e.target.value), 150);
    },
    [parse]
  );

  // Initial parse on mount.
  useEffect(() => {
    parse(content);
  }, [parse, content]);

  // Unmount cleanup.
  useEffect(() => {
    return clearDebounce;
  }, []);

  const editorStyle = useMemo(() => {
    if (!fontSettings) return {};
    return {
      fontFamily: fontSettings.family,
      fontSize: `${fontSettings.size}px`,
      fontWeight: String(fontSettings.weight),
      lineHeight: String(fontSettings.line_height),
      letterSpacing: `${fontSettings.letter_spacing}px`,
    } as React.CSSProperties;
  }, [fontSettings]);

  const previewStyle = useMemo(() => {
    if (!fontSettings) return {};
    return {
      fontFamily: fontSettings.family,
      fontSize: `${fontSettings.size}px`,
      fontWeight: String(fontSettings.weight),
      lineHeight: String(fontSettings.line_height),
      letterSpacing: `${fontSettings.letter_spacing}px`,
    } as React.CSSProperties;
  }, [fontSettings]);

  const handleDirChange = (next: TextDirection) => {
    setDir(next);
    textareaRef.current?.setAttribute('dir', next === 'auto' ? '' : next);
  };

  const handleViewChange = (next: EditorView) => setView(next);

  const handleInsertFrontmatter = useCallback(() => {
    if (hasFrontmatter) return;
    const fm = '---\ntitle:\ntags: []\n---\n\n';
    const next = fm + content;
    setContent(next);
    clearDebounce();
    debounceTimer.current = setTimeout(() => parse(next), 150);
    textareaRef.current?.focus();
  }, [content, hasFrontmatter, parse]);

  const isRtl =
    dir === 'rtl' ||
    (dir === 'auto' && /[\u0600-\u06FF]/.test(content));

  return (
    <section className={`editor ${className ?? ''}`} dir="ltr">
      <div className="editor-toolbar">
        <label className="editor-label">{t('editor-title')}</label>
        <div className="editor-actions">
          <button
            className={`editor-btn ${view === 'split' ? 'active' : ''}`}
            onClick={() => handleViewChange('split')}
            aria-pressed={view === 'split'}
            title={t('editor-view-split')}
          >
            {t('editor-view-split')}
          </button>
          <button
            className={`editor-btn ${view === 'edit' ? 'active' : ''}`}
            onClick={() => handleViewChange('edit')}
            aria-pressed={view === 'edit'}
            title={t('editor-view-edit')}
          >
            {t('editor-view-edit')}
          </button>
          <button
            className={`editor-btn ${view === 'preview' ? 'active' : ''}`}
            onClick={() => handleViewChange('preview')}
            aria-pressed={view === 'preview'}
            title={t('editor-view-preview')}
          >
            {t('editor-view-preview')}
          </button>
          <button
            className="editor-btn"
            onClick={handleInsertFrontmatter}
            disabled={hasFrontmatter}
            title={t('editor-frontmatter')}
          >
            {t('editor-frontmatter')}
          </button>
          <select
            className="editor-select"
            value={dir}
            onChange={(e) => handleDirChange(e.target.value as TextDirection)}
            aria-label={t('editor-direction')}
          >
            <option value="ltr">{t('editor-dir-ltr')}</option>
            <option value="rtl">{t('editor-dir-rtl')}</option>
            <option value="auto">{t('editor-dir-auto')}</option>
          </select>
          {isLoading && (
            <span className="editor-hint">{t('editor-loading-fonts')}</span>
          )}
        </div>
      </div>

      <div className="editor-panes">
        {(view === 'split' || view === 'edit') && (
          <div className="editor-pane editor-pane-edit">
            <div className="editor-pane-header">
              {t('editor-edit')}
              {hasFrontmatter && (
                <span className="editor-badge">{t('editor-frontmatter-present')}</span>
              )}
            </div>
            <textarea
              ref={textareaRef}
              className="editor-textarea"
              dir={dir}
              value={content}
              onChange={handleChange}
              spellCheck={false}
              wrap="soft"
              style={editorStyle}
              placeholder={t('editor-placeholder')}
            />
          </div>
        )}

        {(view === 'split' || view === 'preview') && (
          <div className="editor-pane editor-pane-preview">
            <div className="editor-pane-header">{t('editor-preview')}</div>
            <div
              className="editor-preview"
              dir={isRtl ? 'rtl' : 'ltr'}
              style={previewStyle}
              dangerouslySetInnerHTML={{ __html: preview }}
            />
          </div>
        )}
      </div>

      <div className="editor-footer">
        <span className="editor-hint">{t('editor-bidi-hint')}</span>
      </div>
    </section>
  );
}
