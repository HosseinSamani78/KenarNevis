import { useEffect, useId, useState } from 'react';
import { useI18n } from '../../i18n/useI18n';
import FontSettingsPanel, { type FontSettingsPanelProps } from '../font/FontSettingsPanel';
import type { CalendarSystem, Locale, NumeralSystem } from '../../types/ipc';

const PREVIEW_TIMESTAMP = 1_710_892_800; // 2024-03-20 / 1403-01-01 Jalali

export default function SettingsPanel(props: FontSettingsPanelProps) {
  const { settings, t, formatDate, setLocale, setNumeralSystem, setCalendarSystem } = useI18n();
  const baseId = useId();
  const [datePreview, setDatePreview] = useState('');

  useEffect(() => {
    let active = true;
    formatDate(PREVIEW_TIMESTAMP, 'short').then((formatted) => {
      if (active) setDatePreview(formatted);
    });
    return () => {
      active = false;
    };
  }, [formatDate, settings.locale, settings.numeral_system, settings.calendar_system]);

  const langId = `${baseId}-language`;
  const numeralId = `${baseId}-numerals`;
  const calendarId = `${baseId}-calendar`;

  return (
    <div className="settings-modal-content">
      <section className="settings-panel" aria-label={t('settings-localization')}>
        <h2>{t('settings-localization')}</h2>

        <div className="settings-section">
          <label htmlFor={langId}>
            <h3>{t('settings-language')}</h3>
          </label>
          <select
            id={langId}
            value={settings.locale}
            onChange={(e) => setLocale(e.target.value as Locale)}
          >
            <option value="en">{t('language-english')}</option>
            <option value="fa">{t('language-persian')}</option>
          </select>
        </div>

        <div className="settings-section">
          <label htmlFor={numeralId}>
            <h3>{t('settings-numerals')}</h3>
          </label>
          <select
            id={numeralId}
            value={settings.numeral_system}
            onChange={(e) => setNumeralSystem(e.target.value as NumeralSystem)}
          >
            <option value="latin">{`${t('numerals-latin')} (123)`}</option>
            <option value="arabic-indic">{`${t('numerals-arabic-indic')} (۱۲۳)`}</option>
          </select>
          <p className="settings-preview">
            {t('settings-preview', { numbers: '1234567890' })}
          </p>
        </div>

        <div className="settings-section">
          <label htmlFor={calendarId}>
            <h3>{t('settings-calendar')}</h3>
          </label>
          <select
            id={calendarId}
            value={settings.calendar_system}
            onChange={(e) => setCalendarSystem(e.target.value as CalendarSystem)}
          >
            <option value="gregorian">{t('calendar-gregorian')}</option>
            <option value="jalali">{t('calendar-jalali')}</option>
          </select>
          {datePreview && (
            <p className="settings-preview">
              <strong>{t('settings-current-date')}:</strong> {datePreview}
            </p>
          )}
        </div>
      </section>

      <FontSettingsPanel {...props} />
    </div>
  );
}
