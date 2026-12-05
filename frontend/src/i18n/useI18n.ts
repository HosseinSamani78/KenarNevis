import { createContext, useContext } from 'react';
import type { FluentBundle } from '@fluent/bundle';
import type {
  CalendarSystem,
  Locale,
  LocaleSettings,
  NumeralSystem,
} from '../types/ipc';

export interface I18nContextValue {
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

export const I18nContext = createContext<I18nContextValue | null>(null);

export function useI18n(): I18nContextValue {
  const context = useContext(I18nContext);
  if (!context) {
    throw new Error('useI18n must be used within an I18nProvider');
  }
  return context;
}
