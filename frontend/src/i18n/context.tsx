import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { FluentBundle, FluentResource } from '@fluent/bundle';
import { formatNumerals, type NumeralSystem, NUMERAL_SYSTEM_LABELS } from './numerals';

// Tauri window extension
declare global {
  interface Window {
    __TAURI__?: {
      invoke: <T>(command: string, args?: Record<string, unknown>) => Promise<T>;
    };
  }
}

export type Locale = 'en' | 'fa';
export type CalendarSystem = 'gregorian' | 'jalali';

export interface LocaleSettings {
  locale: Locale;
  numeralSystem: NumeralSystem;
  calendarSystem: CalendarSystem;
}

const DEFAULT_SETTINGS: LocaleSettings = {
  locale: 'en',
  numeralSystem: 'latin',
  calendarSystem: 'gregorian',
};

interface I18nContextValue {
  settings: LocaleSettings;
  bundles: Map<Locale, FluentBundle>;
  t: (key: string, args?: Record<string, string | number>) => string;
  formatDate: (timestamp: number, format?: 'short' | 'long' | string) => Promise<string>;
  setLocale: (locale: Locale) => void;
  setNumeralSystem: (system: NumeralSystem) => void;
  setCalendarSystem: (system: CalendarSystem) => void;
  setSettings: (settings: Partial<LocaleSettings>) => void;
  availableLocales: Locale[];
  availableNumeralSystems: NumeralSystem[];
  availableCalendarSystems: CalendarSystem[];
  numeralSystemLabels: Record<NumeralSystem, string>;
}

const I18nContext = createContext<I18nContextValue | null>(null);

export function useI18n(): I18nContextValue {
  const context = useContext(I18nContext);
  if (!context) {
    throw new Error('useI18n must be used within an I18nProvider');
  }
  return context;
}

interface I18nProviderProps {
  children: ReactNode;
  initialSettings?: Partial<LocaleSettings>;
}

export function I18nProvider({ children, initialSettings = {} }: I18nProviderProps) {
  const [settings, setSettingsState] = useState<LocaleSettings>({
    ...DEFAULT_SETTINGS,
    ...initialSettings,
  });
  const [bundles, setBundles] = useState<Map<Locale, FluentBundle>>(new Map());
  const [initialized, setInitialized] = useState(false);

  // Load Fluent bundles
  useEffect(() => {
    async function loadBundles() {
      const newBundles = new Map<Locale, FluentBundle>();
      
      // Load English
      try {
        const enResponse = await fetch('/src/locales/en.ftl');
        const enFtl = await enResponse.text();
        const enResource = new FluentResource(enFtl);
        const enBundle = new FluentBundle(['en-US'], { useIsolating: false });
        enBundle.addResource(enResource);
        newBundles.set('en', enBundle);
      } catch (e) {
        console.error('Failed to load English locale:', e);
      }

      // Load Persian
      try {
        const faResponse = await fetch('/src/locales/fa.ftl');
        const faFtl = await faResponse.text();
        const faResource = new FluentResource(faFtl);
        const faBundle = new FluentBundle(['fa-IR'], { useIsolating: false });
        faBundle.addResource(faResource);
        newBundles.set('fa', faBundle);
      } catch (e) {
        console.error('Failed to load Persian locale:', e);
      }

      setBundles(newBundles);
      setInitialized(true);
    }

    loadBundles();
  }, []);

  // Translation function
  const t = (key: string, args?: Record<string, string | number>): string => {
    const bundle = bundles.get(settings.locale);
    if (!bundle) {
      return key;
    }

    const message = bundle.getMessage(key);
    if (!message || !message.value) {
      return key;
    }

    const fluentArgs: Record<string, any> = {};
    if (args) {
      for (const [k, v] of Object.entries(args)) {
        fluentArgs[k] = v;
      }
    }

    const errors: Error[] = [];
    const formatted = bundle.formatPattern(message.value, fluentArgs, errors);
    
    if (errors.length > 0) {
      console.warn(`Translation errors for key "${key}":`, errors);
    }

    // Apply numeral formatting
    return formatNumerals(formatted, settings.numeralSystem);
  };

  // Format date using backend
  const formatDate = async (timestamp: number, format: 'short' | 'long' | string = 'short'): Promise<string> => {
    try {
      const result = await window.__TAURI__!.invoke<{ formatted: string }>('format_date', {
        request: { timestamp, format }
      });
      return result.formatted;
    } catch (e) {
      console.error('Failed to format date:', e);
      // Fallback to browser Intl
      const date = new Date(timestamp * 1000);
      const options: Intl.DateTimeFormatOptions = format === 'short' 
        ? { dateStyle: 'short' } 
        : { dateStyle: 'long' };
      return formatNumerals(
        new Intl.DateTimeFormat(settings.locale === 'fa' ? 'fa-IR' : 'en-US', options).format(date),
        settings.numeralSystem
      );
    }
  };
  const setLocale = (locale: Locale) => {
    setSettingsState(prev => ({ ...prev, locale }));
    // Update document direction
    document.documentElement.dir = locale === 'fa' ? 'rtl' : 'ltr';
    document.documentElement.lang = locale === 'fa' ? 'fa' : 'en';
  };

  const setNumeralSystem = (numeralSystem: NumeralSystem) => {
    setSettingsState(prev => ({ ...prev, numeralSystem }));
  };

  const setCalendarSystem = (calendarSystem: CalendarSystem) => {
    setSettingsState(prev => ({ ...prev, calendarSystem }));
  };

  const setSettings = (newSettings: Partial<LocaleSettings>) => {
    setSettingsState(prev => {
      const next = { ...prev, ...newSettings };
      if (newSettings.locale) {
        document.documentElement.dir = next.locale === 'fa' ? 'rtl' : 'ltr';
        document.documentElement.lang = next.locale === 'fa' ? 'fa' : 'en';
      }
      return next;
    });
  };

  // Persist settings to Tauri store
  useEffect(() => {
    if (initialized && window.__TAURI__) {
      window.__TAURI__.invoke('update_locale_settings', {
        request: { settings }
      }).catch(console.error);
    }
  }, [settings, initialized]);

  // Load settings from backend on init
  useEffect(() => {
    async function loadSettings() {
      if (window.__TAURI__) {
        try {
          const result = await window.__TAURI__.invoke<{ locale: string; numeral_system: string; calendar_system: string }>('get_locale_settings', {});
          setSettingsState(prev => ({
            ...prev,
            locale: result.locale as Locale,
            numeralSystem: result.numeral_system as NumeralSystem,
            calendarSystem: result.calendar_system as CalendarSystem,
          }));
        } catch (e) {
          console.error('Failed to load locale settings:', e);
        }
      }
    }
    loadSettings();
  }, []);

  const value: I18nContextValue = {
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
  };

  return (
    <I18nContext.Provider value={value}>
      {children}
    </I18nContext.Provider>
  );
}