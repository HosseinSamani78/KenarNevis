import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { FluentBundle, FluentResource } from '@fluent/bundle';
import enFtl from '../locales/en.ftl?raw';
import faFtl from '../locales/fa.ftl?raw';
import {
  formatDate as bridgeFormatDate,
  getLocaleSettings,
  listen,
  updateLocaleSettings,
} from '../api/tauri';
import type {
  AppSettings,
  CalendarSystem,
  Locale,
  LocaleSettings,
  NumeralSystem,
} from '../types/ipc';
import { formatNumerals, NUMERAL_SYSTEM_LABELS } from './numerals';
import { I18nContext, type I18nContextValue } from './useI18n';

const DEFAULT_SETTINGS: LocaleSettings = {
  locale: 'en',
  numeral_system: 'latin',
  calendar_system: 'gregorian',
};

function normalizeLocaleSettings(raw: LocaleSettings): LocaleSettings {
  return {
    locale: raw.locale,
    numeral_system: raw.numeral_system,
    calendar_system: raw.calendar_system,
  };
}

function buildBundle(langTag: string, ftlSource: string): FluentBundle {
  const bundle = new FluentBundle([langTag], { useIsolating: false });
  bundle.addResource(new FluentResource(ftlSource));
  return bundle;
}

interface I18nProviderProps {
  children: ReactNode;
  initialSettings?: Partial<LocaleSettings>;
}

export function I18nProvider({ children, initialSettings }: I18nProviderProps) {
  const hasExplicitInitial =
    initialSettings !== undefined && Object.keys(initialSettings).length > 0;

  const [settings, setSettingsState] = useState<LocaleSettings>(() => ({
    ...DEFAULT_SETTINGS,
    ...initialSettings,
  }));

  const settingsRef = useRef<LocaleSettings>(settings);
  const mutationVersionRef = useRef(0);
  const inFlightUpdatesRef = useRef(0);
  const mountedRef = useRef(true);
  const pendingUpdateRef = useRef<Promise<unknown>>(Promise.resolve());

  const applyLocaleSettings = useCallback((raw: LocaleSettings) => {
    const normalized = normalizeLocaleSettings(raw);
    settingsRef.current = normalized;
    setSettingsState(normalized);
  }, []);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
    };
  }, []);

  useEffect(() => {
    settingsRef.current = settings;
  }, [settings]);

  const bundles = useMemo(() => {
    const map = new Map<Locale, FluentBundle>();
    map.set('en', buildBundle('en-US', enFtl));
    map.set('fa', buildBundle('fa-IR', faFtl));
    return map;
  }, []);

  // Sync root document dir and lang with authoritative locale state (ADR-0003).
  useEffect(() => {
    document.documentElement.dir = settings.locale === 'fa' ? 'rtl' : 'ltr';
    document.documentElement.lang = settings.locale;
  }, [settings.locale]);

  // Hydrate locale settings from Rust backend and subscribe to backend settings updates.
  useEffect(() => {
    let active = true;
    const versionAtMount = mutationVersionRef.current;

    if (!hasExplicitInitial) {
      document.documentElement.dataset.localizationStatus = 'pending';
      getLocaleSettings()
        .then((remote) => {
          if (!active || mutationVersionRef.current !== versionAtMount) return;
          applyLocaleSettings(remote);
          document.documentElement.dataset.localizationStatus = 'ready';
        })
        .catch((err) => {
          console.error('Failed to load locale settings:', err);
          if (active) {
            document.documentElement.dataset.localizationStatus = 'error';
          }
        });
    } else {
      document.documentElement.dataset.localizationStatus = 'ready';
    }

    const unsubLocale = listen('locale_settings_changed', (remote: LocaleSettings) => {
      if (!active || inFlightUpdatesRef.current > 0) return;
      mutationVersionRef.current += 1;
      applyLocaleSettings(remote);
    });

    const unsubSettings = listen('settings_changed', (appSettings: AppSettings) => {
      if (!active || inFlightUpdatesRef.current > 0) return;
      mutationVersionRef.current += 1;
      applyLocaleSettings(appSettings.locale_settings);
    });

    return () => {
      active = false;
      unsubLocale();
      unsubSettings();
    };
  }, [hasExplicitInitial, applyLocaleSettings]);

  const t = useCallback(
    (key: string, args?: Record<string, string | number>): string => {
      const bundle = bundles.get(settings.locale);
      if (!bundle) return key;

      const message = bundle.getMessage(key);
      if (!message || !message.value) return key;

      const errors: Error[] = [];
      const formatted = bundle.formatPattern(message.value, args, errors);
      if (errors.length > 0) {
        console.warn(`Translation errors for key "${key}":`, errors);
      }
      return formatNumerals(formatted, settings.numeral_system);
    },
    [bundles, settings.locale, settings.numeral_system],
  );

  const formatDate = useCallback(
    async (timestamp: number, format: 'short' | 'long' | string = 'short'): Promise<string> => {
      try {
        await pendingUpdateRef.current;
        const result = await bridgeFormatDate({ timestamp, format });
        return formatNumerals(result.formatted, settingsRef.current.numeral_system);
      } catch (e) {
        console.error('Failed to format date via TauriBridge:', e);
        const date = new Date(timestamp * 1000);
        const options: Intl.DateTimeFormatOptions =
          format === 'short' ? { dateStyle: 'short' } : { dateStyle: 'long' };
        return formatNumerals(
          new Intl.DateTimeFormat(
            settingsRef.current.locale === 'fa' ? 'fa-IR' : 'en-US',
            options,
          ).format(date),
          settingsRef.current.numeral_system,
        );
      }
    },
    [],
  );

  const commitSettings = useCallback(
    (patch: Partial<LocaleSettings>) => {
      const version = ++mutationVersionRef.current;
      const next: LocaleSettings = { ...settingsRef.current, ...patch };
      settingsRef.current = next;
      setSettingsState(next);
      inFlightUpdatesRef.current += 1;
      pendingUpdateRef.current = pendingUpdateRef.current
        .then(async () => {
          const saved = await updateLocaleSettings({ settings: next });
          if (mountedRef.current && version === mutationVersionRef.current) {
            applyLocaleSettings(saved);
          }
        })
        .catch((err) => {
          console.error('Failed to persist locale settings:', err);
        })
        .finally(() => {
          inFlightUpdatesRef.current = Math.max(0, inFlightUpdatesRef.current - 1);
        });
    },
    [applyLocaleSettings],
  );

  const setLocale = useCallback(
    (locale: Locale) => {
      commitSettings({ locale });
    },
    [commitSettings],
  );

  const setNumeralSystem = useCallback(
    (numeral_system: NumeralSystem) => {
      commitSettings({ numeral_system });
    },
    [commitSettings],
  );

  const setCalendarSystem = useCallback(
    (calendar_system: CalendarSystem) => {
      commitSettings({ calendar_system });
    },
    [commitSettings],
  );

  const setSettings = useCallback(
    (patch: Partial<LocaleSettings>) => {
      commitSettings(patch);
    },
    [commitSettings],
  );

  const value = useMemo<I18nContextValue>(
    () => ({
      settings,
      bundles,
      t,
      formatDate,
      setLocale,
      setNumeralSystem,
      setCalendarSystem,
      setSettings,
      availableLocales: ['en', 'fa'],
      availableNumeralSystems: ['latin', 'arabic-indic'],
      availableCalendarSystems: ['gregorian', 'jalali'],
      numeralSystemLabels: NUMERAL_SYSTEM_LABELS,
    }),
    [
      settings,
      bundles,
      t,
      formatDate,
      setLocale,
      setNumeralSystem,
      setCalendarSystem,
      setSettings,
    ],
  );

  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>;
}
