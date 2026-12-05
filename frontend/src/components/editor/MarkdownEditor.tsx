import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { getFontSettings, parseMarkdown } from '../../api/tauri';
import type { FontSettings, Note, ParseMarkdownRequest } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import { applyAutoBidiBlocks } from './bidiHelpers';
import { stripUnsafeTags } from '../../utils/html';

const FRONTMATTER_REGEX = /^---\r?\n[\s\S]*?\r?\n---(?:\r?\n|$)/;
const MARKDOWN_EXTENSIONS = ['tables', 'footnotes', 'strikethrough', 'tasklist', 'math'];

type EditorView = 'split' | 'edit' | 'preview';
type TextDirection = 'ltr' | 'rtl' | 'auto';

const DEFAULT_CONTENT = `# Welcome to KenarNevis

Write markdown here. The preview updates live.
`;

export interface MarkdownEditorProps {
  className?: string;
  note?: Note | null;
  initialContent?: string;
  fontSettings?: FontSettings;
  onSaveContent?: (content: string) => void;
}

export default function MarkdownEditor({
  className,
  note,
  initialContent,
  fontSettings: fontSettingsProp,
  onSaveContent,
}: MarkdownEditorProps = {}) {
  const { t } = useI18n();
  const seedContent = note?.content ?? initialContent ?? DEFAULT_CONTENT;
  const [content, setContent] = useState(seedContent);
  const [previewHtml, setPreviewHtml] = useState('');
  const [loadedFontSettings, setLoadedFontSettings] = useState<FontSettings | null>(null);
  const [isLoading, setIsLoading] = useState(!fontSettingsProp);
  const [view, setView] = useState<EditorView>('split');
  const [dir, setDir] = useState<TextDirection>(() =>
    note?.frontmatter?.rtl === true ? 'rtl' : 'auto',
  );

  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const debounceTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const parseSeqRef = useRef(0);
  const initialContentRef = useRef(seedContent);
  const errorMessage = t('error-generic');
  const errorMessageRef = useRef(errorMessage);
  useEffect(() => {
    errorMessageRef.current = errorMessage;
  }, [errorMessage]);

  const fontSettings = fontSettingsProp ?? loadedFontSettings;
  const hasFrontmatter = useMemo(() => FRONTMATTER_REGEX.test(content), [content]);

  const clearDebounce = useCallback(() => {
    if (debounceTimer.current !== null) {
      clearTimeout(debounceTimer.current);
      debounceTimer.current = null;
    }
  }, []);

  // Load fallback global font settings only when no fontSettings prop was supplied.
  useEffect(() => {
    if (fontSettingsProp) return;
    let mounted = true;
    getFontSettings()
      .then((settings) => {
        if (mounted) {
          setLoadedFontSettings(settings);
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
  }, [fontSettingsProp]);

  const runParse = useCallback(async (value: string) => {
    const seq = ++parseSeqRef.current;
    const request: ParseMarkdownRequest = {
      content: value,
      extensions: MARKDOWN_EXTENSIONS,
    };
    try {
      const response = await parseMarkdown(request);
      if (seq === parseSeqRef.current) {
        setPreviewHtml(stripUnsafeTags(response.html));
      }
    } catch (err) {
      console.error('Failed to parse markdown:', err);
      if (seq === parseSeqRef.current) {
        setPreviewHtml(`<p class="editor-error">${errorMessageRef.current}</p>`);
      }
    }
  }, []);

  // Initial asynchronous parse on mount (edits are parsed via debounced handlers).
  useEffect(() => {
    let active = true;
    const seq = ++parseSeqRef.current;
    parseMarkdown({
      content: initialContentRef.current,
      extensions: MARKDOWN_EXTENSIONS,
    })
      .then((response) => {
        if (active && seq === parseSeqRef.current) {
          setPreviewHtml(stripUnsafeTags(response.html));
        }
      })
      .catch((err) => {
        console.error('Failed to parse initial markdown:', err);
        if (active && seq === parseSeqRef.current) {
          setPreviewHtml(`<p class="editor-error">${errorMessageRef.current}</p>`);
        }
      });
    return () => {
      active = false;
      clearDebounce();
    };
  }, [clearDebounce]);

  const scheduleParseAndSave = useCallback(
    (next: string) => {
      clearDebounce();
      debounceTimer.current = setTimeout(() => {
        runParse(next);
        onSaveContent?.(next);
      }, 150);
    },
    [clearDebounce, runParse, onSaveContent],
  );

  const handleChange = useCallback(
    (e: React.ChangeEvent<HTMLTextAreaElement>) => {
      const next = e.target.value;
      setContent(next);
      scheduleParseAndSave(next);
    },
    [scheduleParseAndSave],
  );

  const handleInsertFrontmatter = useCallback(() => {
    if (hasFrontmatter) return;
    const fm = '---\ntitle:\ntags: []\n---\n\n';
    const next = fm + content;
    setContent(next);
    scheduleParseAndSave(next);
    textareaRef.current?.focus();
  }, [content, hasFrontmatter, scheduleParseAndSave]);

  const typographyStyle = useMemo<React.CSSProperties>(() => {
    if (!fontSettings) return {};
    return {
      fontFamily: `"${fontSettings.family}", "${fontSettings.fallback_family}", system-ui, sans-serif`,
      fontSize: `${fontSettings.size}px`,
      fontWeight: fontSettings.weight,
      lineHeight: fontSettings.line_height,
      letterSpacing: `${fontSettings.letter_spacing}px`,
    };
  }, [fontSettings]);

  const renderedPreviewHtml = useMemo(
    () => (dir === 'auto' ? applyAutoBidiBlocks(previewHtml) : previewHtml),
    [dir, previewHtml],
  );

  return (
    <section className={`editor ${className ?? ''}`}>
      <div className="editor-toolbar">
        <label className="editor-label">{t('editor-title')}</label>
        <div className="editor-actions">
          <button
            type="button"
            className={`editor-btn ${view === 'split' ? 'active' : ''}`}
            onClick={() => setView('split')}
            aria-pressed={view === 'split'}
            title={t('editor-view-split')}
          >
            {t('editor-view-split')}
          </button>
          <button
            type="button"
            className={`editor-btn ${view === 'edit' ? 'active' : ''}`}
            onClick={() => setView('edit')}
            aria-pressed={view === 'edit'}
            title={t('editor-view-edit')}
          >
            {t('editor-view-edit')}
          </button>
          <button
            type="button"
            className={`editor-btn ${view === 'preview' ? 'active' : ''}`}
            onClick={() => setView('preview')}
            aria-pressed={view === 'preview'}
            title={t('editor-view-preview')}
          >
            {t('editor-view-preview')}
          </button>
          <button
            type="button"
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
            onChange={(e) => setDir(e.target.value as TextDirection)}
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
              style={typographyStyle}
              placeholder={t('editor-placeholder')}
            />
          </div>
        )}

        {(view === 'split' || view === 'preview') && (
          <div className="editor-pane editor-pane-preview">
            <div className="editor-pane-header">{t('editor-preview')}</div>
            <div
              className="editor-preview"
              dir={dir}
              style={typographyStyle}
              dangerouslySetInnerHTML={{ __html: renderedPreviewHtml }}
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
