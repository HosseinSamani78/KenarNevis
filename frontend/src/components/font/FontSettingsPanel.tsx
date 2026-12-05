import { useCallback, useEffect, useId, useMemo, useState } from 'react';
import {
  getFontSettings,
  listFonts,
  updateFontSettings,
  updateNote,
} from '../../api/tauri';
import { useI18n } from '../../i18n/useI18n';
import { formatNumerals } from '../../i18n/numerals';
import { isValidFontSettings } from '../../utils/fontSettings';
import type { FontInfo, FontSettings, Note } from '../../types/ipc';

const BUNDLED_PERSIAN_FONTS = ['Vazirmatn', 'Noto Nastaliq Urdu'];
const BUNDLED_LATIN_FONTS = ['Noto Sans', 'Noto Sans Arabic', 'Vazirmatn'];

const DEFAULT_SETTINGS: FontSettings = {
  family: 'Vazirmatn',
  fallback_family: 'Noto Sans Arabic',
  size: 16,
  weight: 400,
  line_height: 1.6,
  letter_spacing: 0,
  rtl_override: true,
};

function isPersianScriptFont(family: string): boolean {
  const lower = family.toLowerCase();
  return (
    lower.includes('vazirmatn') ||
    lower.includes('nastaliq') ||
    lower.includes('arabic') ||
    lower.includes('persian')
  );
}

export interface FontSettingsPanelProps {
  activeNote?: Note | null;
  globalFontSettings?: FontSettings;
  onGlobalFontSaved?: (settings: FontSettings) => void;
  onNoteFontSaved?: (note: Note) => void;
}

export default function FontSettingsPanel({
  activeNote,
  globalFontSettings,
  onGlobalFontSaved,
  onNoteFontSaved,
}: FontSettingsPanelProps = {}) {
  const { t, settings: i18nSettings } = useI18n();
  const baseId = useId();
  const [scope, setScope] = useState<'global' | 'note'>('global');
  const [loadedGlobal, setLoadedGlobal] = useState<FontSettings | null>(null);
  const [edits, setEdits] = useState<{ key: string; settings: FontSettings } | null>(null);
  const [fonts, setFonts] = useState<FontInfo[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [isSaving, setIsSaving] = useState(false);

  // Hydrate bundled/system font catalog and authoritative FontSettings once on mount.
  useEffect(() => {
    let active = true;
    Promise.all([getFontSettings(), listFonts()])
      .then(([current, availableFonts]) => {
        if (!active) return;
        setLoadedGlobal(current);
        setFonts(availableFonts);
      })
      .catch((err) => console.error('Failed to load font settings:', err))
      .finally(() => {
        if (active) setIsLoading(false);
      });
    return () => {
      active = false;
    };
  }, []);

  const effectiveScope = activeNote ? scope : 'global';
  const activeNoteId = activeNote?.id ?? null;
  const activeNoteFonts = activeNote?.frontmatter?.font_settings;
  const globalSettings = loadedGlobal ?? globalFontSettings ?? DEFAULT_SETTINGS;

  const baseSettings =
    effectiveScope === 'note' && activeNoteId && isValidFontSettings(activeNoteFonts)
      ? activeNoteFonts
      : globalSettings;

  const draftKey = `${effectiveScope}:${activeNoteId ?? 'global'}`;
  const draft = edits?.key === draftKey ? edits.settings : baseSettings;

  const handleScopeChange = useCallback((nextScope: 'global' | 'note') => {
    setScope(nextScope);
    setEdits(null);
  }, []);

  const handleChange = useCallback(
    (key: keyof FontSettings, value: string | number | boolean) => {
      setEdits({
        key: draftKey,
        settings: { ...draft, [key]: value },
      });
    },
    [draftKey, draft],
  );

  const handleSave = useCallback(async () => {
    setIsSaving(true);
    try {
      if (effectiveScope === 'note' && activeNote) {
        const updated = await updateNote({
          id: activeNote.id,
          frontmatter: {
            ...activeNote.frontmatter,
            font_settings: draft,
          },
        });
        setEdits(null);
        onNoteFontSaved?.(updated);
      } else {
        const saved = await updateFontSettings({ settings: draft });
        setLoadedGlobal(saved);
        setEdits(null);
        onGlobalFontSaved?.(saved);
      }
    } catch (err) {
      console.error('Failed to save font settings:', err);
    } finally {
      setIsSaving(false);
    }
  }, [effectiveScope, activeNote, draft, onNoteFontSaved, onGlobalFontSaved]);

  const handleReset = useCallback(async () => {
    setIsSaving(true);
    try {
      if (effectiveScope === 'note' && activeNote) {
        const nextFrontmatter = { ...activeNote.frontmatter };
        delete nextFrontmatter.font_settings;
        const updated = await updateNote({
          id: activeNote.id,
          frontmatter: nextFrontmatter,
        });
        setEdits(null);
        onNoteFontSaved?.(updated);
      } else {
        const saved = await updateFontSettings({ settings: DEFAULT_SETTINGS });
        setLoadedGlobal(saved);
        setEdits(null);
        onGlobalFontSaved?.(saved);
      }
    } catch (err) {
      console.error('Failed to reset font settings:', err);
    } finally {
      setIsSaving(false);
    }
  }, [effectiveScope, activeNote, onNoteFontSaved, onGlobalFontSaved]);

  const availablePersianFonts = useMemo(() => {
    const set = new Set<string>();
    for (const font of fonts) {
      if (isPersianScriptFont(font.family)) set.add(font.family);
    }
    for (const family of BUNDLED_PERSIAN_FONTS) set.add(family);
    set.add(draft.family);
    return Array.from(set);
  }, [fonts, draft.family]);

  const latinFonts = useMemo(() => {
    const set = new Set<string>();
    for (const font of fonts) set.add(font.family);
    for (const family of BUNDLED_LATIN_FONTS) set.add(family);
    set.add(draft.fallback_family);
    return Array.from(set);
  }, [fonts, draft.fallback_family]);

  const scopeId = `${baseId}-scope`;
  const persianId = `${baseId}-persian`;
  const latinId = `${baseId}-latin`;
  const sizeId = `${baseId}-size`;
  const weightId = `${baseId}-weight`;
  const lineHeightId = `${baseId}-line-height`;
  const letterSpacingId = `${baseId}-letter-spacing`;
  const rtlId = `${baseId}-rtl`;

  return (
    <section className="font-settings-panel" aria-label={t('settings-font')}>
      <h2 className="font-settings-title">{t('settings-font')}</h2>

      {activeNote && (
        <div className="font-section">
          <label className="font-label" htmlFor={scopeId}>
            {t('font-scope')}
          </label>
          <div className="font-control-row">
            <select
              id={scopeId}
              value={effectiveScope}
              onChange={(e) => handleScopeChange(e.target.value as 'global' | 'note')}
            >
              <option value="global">{t('font-scope-global')}</option>
              <option value="note">
                {t('font-scope-note')} ({activeNote.title || t('shell-untitled')})
              </option>
            </select>
          </div>
        </div>
      )}

      {/* Font Family Pair */}
      <div className="font-section">
        <span className="font-label">{t('font-family')}</span>
        <div className="font-pair-selector">
          <div className="font-pair-column">
            <label className="font-sub-label" htmlFor={persianId}>
              {t('font-persian-family')}
            </label>
            <select
              id={persianId}
              value={draft.family}
              onChange={(e) => handleChange('family', e.target.value)}
            >
              {availablePersianFonts.map((font) => (
                <option key={font} value={font}>
                  {font}
                </option>
              ))}
            </select>
          </div>
          <div className="font-pair-column">
            <label className="font-sub-label" htmlFor={latinId}>
              {t('font-latin-fallback')}
            </label>
            <select
              id={latinId}
              value={draft.fallback_family}
              onChange={(e) => handleChange('fallback_family', e.target.value)}
            >
              {latinFonts.map((font) => (
                <option key={font} value={font}>
                  {font}
                </option>
              ))}
            </select>
          </div>
        </div>
      </div>

      {/* Font Size */}
      <div className="font-section">
        <label className="font-label" htmlFor={sizeId}>
          {t('font-size')}
        </label>
        <div className="font-control-row">
          <input
            id={sizeId}
            type="range"
            min="10"
            max="72"
            step="1"
            value={draft.size}
            onChange={(e) => handleChange('size', parseInt(e.target.value, 10))}
          />
          <span className="font-value">
            {formatNumerals(`${draft.size}`, i18nSettings.numeral_system)}px
          </span>
        </div>
      </div>

      {/* Font Weight */}
      <div className="font-section">
        <label className="font-label" htmlFor={weightId}>
          {t('font-weight')}
        </label>
        <div className="font-control-row">
          <select
            id={weightId}
            value={String(draft.weight)}
            onChange={(e) => handleChange('weight', parseInt(e.target.value, 10))}
          >
            {['100', '200', '300', '400', '500', '600', '700', '800', '900'].map((w) => (
              <option key={w} value={w}>
                {formatNumerals(w, i18nSettings.numeral_system)}
              </option>
            ))}
          </select>
        </div>
      </div>

      {/* Line Height */}
      <div className="font-section">
        <label className="font-label" htmlFor={lineHeightId}>
          {t('font-line-height')}
        </label>
        <div className="font-control-row">
          <input
            id={lineHeightId}
            type="range"
            min="1"
            max="3"
            step="0.1"
            value={draft.line_height}
            onChange={(e) => handleChange('line_height', parseFloat(e.target.value))}
          />
          <span className="font-value">
            {formatNumerals(`${draft.line_height}`, i18nSettings.numeral_system)}
          </span>
        </div>
      </div>

      {/* Letter Spacing */}
      <div className="font-section">
        <label className="font-label" htmlFor={letterSpacingId}>
          {t('font-letter-spacing')}
        </label>
        <div className="font-control-row">
          <input
            id={letterSpacingId}
            type="range"
            min="-5"
            max="10"
            step="0.1"
            value={draft.letter_spacing}
            onChange={(e) => handleChange('letter_spacing', parseFloat(e.target.value))}
          />
          <span className="font-value">
            {formatNumerals(`${draft.letter_spacing}`, i18nSettings.numeral_system)}px
          </span>
        </div>
      </div>

      {/* RTL Override */}
      <div className="font-section">
        <span className="font-label">{t('font-rtl-override')}</span>
        <div className="font-control-row">
          <label className="font-checkbox-label" htmlFor={rtlId}>
            <input
              id={rtlId}
              type="checkbox"
              checked={draft.rtl_override}
              onChange={(e) => handleChange('rtl_override', e.target.checked)}
            />
            {t('font-rtl-force')}
          </label>
        </div>
      </div>

      {/* Live Preview */}
      <div className="font-preview-section">
        <h3 className="font-preview-title">{t('font-preview-title')}</h3>
        <div
          className="font-preview"
          style={{
            fontFamily: `"${draft.family}", "${draft.fallback_family}", system-ui, sans-serif`,
            fontSize: `${draft.size}px`,
            fontWeight: draft.weight,
            lineHeight: draft.line_height,
            letterSpacing: `${draft.letter_spacing}px`,
            direction: draft.rtl_override ? 'rtl' : 'ltr',
          }}
        >
          <div className="preview-latin" dir="ltr">
            {t('font-preview-latin')}
          </div>
          <div className="preview-persian" dir="rtl">
            {t('font-preview-persian')}
          </div>
          <div className="preview-mixed">{t('font-preview-mixed')}</div>
        </div>
      </div>

      {/* Action Buttons */}
      <div className="font-actions">
        <button
          type="button"
          className="font-btn font-btn-primary"
          onClick={handleSave}
          disabled={isLoading || isSaving}
        >
          {isLoading ? t('font-loading') : t('font-save')}
        </button>
        <button
          type="button"
          className="font-btn font-btn-secondary"
          onClick={handleReset}
          disabled={isLoading || isSaving}
        >
          {effectiveScope === 'note' ? t('font-scope-inherit') : t('settings-reset')}
        </button>
      </div>
    </section>
  );
}
