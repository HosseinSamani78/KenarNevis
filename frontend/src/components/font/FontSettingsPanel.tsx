import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  getFontSettings,
  updateFontSettings,
  listFonts,
} from '../../api/tauri';
import type { FontSettings, FontInfo } from '../../types/ipc';
interface FontPair {
  persian: string;
  latin: string;
}

const DEFAULT_FONT_PAIRS: FontPair[] = [
  { persian: 'Vazirmatn', latin: 'Noto Sans' },
  { persian: 'Noto Nastaliq Urdu', latin: 'Noto Sans' },
  { persian: 'Vazirmatn', latin: 'Noto Sans Arabic' },
  { persian: 'Noto Sans Arabic', latin: 'Noto Sans' },
];

const DEFAULT_SETTINGS: FontSettings = {
  family: 'Vazirmatn',
  fallback_family: 'Noto Sans Arabic',
  size: 16,
  weight: 400,
  line_height: 1.6,
  letter_spacing: 0,
  rtl_override: true,
};

export default function FontSettingsPanel() {
  const [settings, setSettings] = useState<FontSettings>(DEFAULT_SETTINGS);
  const [fonts, setFonts] = useState<FontInfo[]>([]);
  const [previewText, setPreviewText] = useState<string>('');
  const [previewPersian, setPreviewPersian] = useState<string>('');
  const [isLoading, setIsLoading] = useState(true);
  const previewRef = useRef<HTMLDivElement>(null);

  // Load font settings and available fonts on mount
  useEffect(() => {
    const loadData = async () => {
      try {
        const [_currentSettings, availableFonts] = await Promise.all([
          getFontSettings(),
          listFonts(),
        ]);
        setFonts(availableFonts);
      } catch (err) {
        console.error('Failed to load font settings:', err);
      } finally {
        setIsLoading(false);
      }
    };
    loadData();
  }, []);

  // Generate preview text based on selected font
  useEffect(() => {
    const latinText = 'The quick brown fox jumps over the lazy dog';
    const persianText = 'سریع به ز ب';
    setPreviewText(latinText);
    setPreviewPersian(persianText);
  }, [settings.family]);

  // Handle setting changes
  const handleChange = useCallback(
    (key: keyof FontSettings, value: string | number | boolean) => {
      setSettings(prev => ({ ...prev, [key]: value }));
    },
    []
  );

  // Save settings to backend
  const handleSave = useCallback(async () => {
    try {
      const result = await updateFontSettings({ settings });
      console.log('Font settings saved:', result);
    } catch (err) {
      console.error('Failed to save font settings:', err);
    }
  }, [settings]);

  const availablePersianFonts = useMemo(() => {
    const persianFonts = new Set<string>();
    fonts.forEach(font => {
      if (font.family.toLowerCase().includes('vazirmatn') ||
          font.family.toLowerCase().includes('nastaliq') ||
          font.family.toLowerCase().includes('arabic') ||
          font.family.toLowerCase().includes('persian')) {
        persianFonts.add(font.family);
      }
    });
    // Add defaults if no persian fonts found
    if (persianFonts.size === 0) {
      DEFAULT_FONT_PAIRS.forEach(p => persianFonts.add(p.persian));
    }
    return Array.from(persianFonts);
  }, [fonts]);

  const latinFonts = useMemo(() => {
    const latinSet = new Set<string>();
    fonts.forEach(font => {
      if (!latinSet.has(font.family)) {
        latinSet.add(font.family);
      }
    });
    if (latinSet.size === 0) {
      DEFAULT_FONT_PAIRS.forEach(p => latinSet.add(p.latin));
    }
    return Array.from(latinSet);
  }, [fonts]);

  return (
    <section className="font-settings-panel">
      <h2 className="font-settings-title">Font Settings</h2>

      {/* Font Family Pair */}
      <div className="font-section">
        <label className="font-label">Font Family</label>
        <div className="font-pair-selector">
          <div className="font-pair-column">
            <label className="font-sub-label">Persian Family</label>
            <select
              value={settings.family}
              onChange={e => handleChange('family', e.target.value)}
            >
              {availablePersianFonts.map(font => (
                <option key={font} value={font}>{font}</option>
              ))}
            </select>
          </div>
          <div className="font-pair-column">
            <label className="font-sub-label">Latin Fallback</label>
            <select
              value={settings.fallback_family}
              onChange={e => handleChange('fallback_family', e.target.value)}
            >
              {latinFonts.map(font => (
                <option key={font} value={font}>{font}</option>
              ))}
            </select>
          </div>
        </div>
      </div>

      {/* Font Size */}
      <div className="font-section">
        <label className="font-label">Font Size</label>
        <div className="font-control-row">
          <input
            type="range"
            min="10"
            max="72"
            step="1"
            value={settings.size}
            onChange={e => handleChange('size', parseInt(e.target.value, 10))}
          />
          <span className="font-value">{settings.size}px</span>
        </div>
      </div>

      {/* Font Weight */}
      <div className="font-section">
        <label className="font-label">Font Weight</label>
        <div className="font-control-row">
          <select
            value={String(settings.weight)}
            onChange={e => handleChange('weight', parseInt(e.target.value, 10))}
          >
            {['100', '200', '300', '400', '500', '600', '700', '800', '900'].map(
              w => (
                <option key={w} value={w}>
                  {w}
                </option>
              )
            )}
          </select>
        </div>
      </div>

      {/* Line Height */}
      <div className="font-section">
        <label className="font-label">Line Height</label>
        <div className="font-control-row">
          <input
            type="range"
            min="1"
            max="3"
            step="0.1"
            value={settings.line_height}
            onChange={e => handleChange('line_height', parseFloat(e.target.value))}
          />
          <span className="font-value">{settings.line_height}</span>
        </div>
      </div>

      {/* Letter Spacing */}
      <div className="font-section">
        <label className="font-label">Letter Spacing</label>
        <div className="font-control-row">
          <input
            type="range"
            min="-5"
            max="10"
            step="0.1"
            value={settings.letter_spacing}
            onChange={e => handleChange('letter_spacing', parseFloat(e.target.value))}
          />
          <span className="font-value">{settings.letter_spacing}px</span>
        </div>
      </div>

      {/* RTL Override */}
      <div className="font-section">
        <label className="font-label">RTL Override</label>
        <div className="font-control-row">
          <label className="font-checkbox-label">
            <input
              type="checkbox"
              checked={settings.rtl_override}
              onChange={e => handleChange('rtl_override', e.target.checked)}
            />
            Force RTL shaping for mixed-direction text
          </label>
        </div>
      </div>

      {/* Live Preview */}
      <div className="font-preview-section">
        <h3 className="font-preview-title">Live Preview</h3>
        <div
          ref={previewRef}
          className="font-preview"
          style={{
            fontFamily: `"${settings.family}", "${settings.fallback_family}", system-ui, sans-serif`,
            fontSize: `${settings.size}px`,
            fontWeight: settings.weight as number,
            lineHeight: settings.line_height as number,
            letterSpacing: `${settings.letter_spacing}px`,
            direction: settings.rtl_override ? 'rtl' : 'ltr',
          }}
        >
          <div className="preview-latin">{previewText}</div>
          <div className="preview-persian">{previewPersian}</div>
          <div className="preview-mixed">
            سلام Hello بسرعة Fast
          </div>
        </div>
      </div>

      {/* Action Buttons */}
      <div className="font-actions">
        <button
          className="font-btn font-btn-primary"
          onClick={handleSave}
          disabled={isLoading}
        >
          {isLoading ? 'Saving...' : 'Save Settings'}
        </button>
        <button
          className="font-btn font-btn-secondary"
          onClick={() => setSettings(DEFAULT_SETTINGS)}
        >
          Reset to Defaults
        </button>
      </div>
    </section>
  );
}