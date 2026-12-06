import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from './context';
import { useI18n } from './useI18n';
import { initializeEventListeners } from '../api/tauri';
import { resetTauriBridgeMock } from '../test/tauriBridgeMock';
import type { LocaleSettings } from '../types/ipc';

function Probe() {
  const { settings, t, formatDate, setLocale, setNumeralSystem, setCalendarSystem } = useI18n();
  return (
    <div>
      <span data-testid="locale">{settings.locale}</span>
      <span data-testid="numerals">{settings.numeral_system}</span>
      <span data-testid="calendar">{settings.calendar_system}</span>
      <span data-testid="title">{t('app-title')}</span>
      <span data-testid="subtitle">{t('app-subtitle')}</span>
      <span data-testid="palette">{t('shell-command-palette')}</span>
      <span data-testid="split">{t('editor-view-split')}</span>
      <span data-testid="bidi-hint">{t('editor-bidi-hint')}</span>
      <span data-testid="numbered">{t('settings-preview', { numbers: '1403' })}</span>
      <button type="button" onClick={() => setLocale('fa')}>
        Switch Persian
      </button>
      <button type="button" onClick={() => setNumeralSystem('arabic-indic')}>
        Switch ArabicIndic
      </button>
      <button type="button" onClick={() => setCalendarSystem('jalali')}>
        Switch Jalali
      </button>
      <button
        type="button"
        onClick={async () => {
          const out = await formatDate(1_710_892_800, 'short');
          const el = document.getElementById('formatted-date');
          if (el) el.textContent = out;
        }}
      >
        Format Norooz
      </button>
      <span id="formatted-date" data-testid="formatted-date" />
    </div>
  );
}

describe('I18nProvider via TauriBridge seam', () => {
  beforeEach(() => {
    document.documentElement.dir = 'ltr';
    document.documentElement.lang = 'en';
    resetTauriBridgeMock();
  });

  it('loads Fluent bundles without fetch and hydrates dir/lang from Rust settings', async () => {
    const fetchSpy = vi.spyOn(globalThis, 'fetch');
    resetTauriBridgeMock({
      settings: {
        locale_settings: {
          locale: 'fa',
          numeral_system: 'arabic-indic',
          calendar_system: 'jalali',
        },
      },
    });

    const dispose = await initializeEventListeners();
    render(
      <I18nProvider>
        <Probe />
      </I18nProvider>,
    );

    await waitFor(() => {
      expect(screen.getByTestId('locale')).toHaveTextContent('fa');
      expect(document.documentElement.dataset.localizationStatus).toBe('ready');
    });

    expect(fetchSpy).not.toHaveBeenCalled();
    expect(document.documentElement.dir).toBe('rtl');
    expect(document.documentElement.lang).toBe('fa');
    expect(screen.getByTestId('title')).toHaveTextContent('کنارنویس');
    expect(screen.getByTestId('numbered')).toHaveTextContent('۱۴۰۳');

    // Verify corrupted translations are cleaned
    const subtitle = screen.getByTestId('subtitle').textContent ?? '';
    const palette = screen.getByTestId('palette').textContent ?? '';
    const split = screen.getByTestId('split').textContent ?? '';
    const bidiHint = screen.getByTestId('bidi-hint').textContent ?? '';
    expect(subtitle).not.toMatch(/ento-grid/i);
    expect(palette).not.toMatch(/팔|orders/i);
    expect(split).not.toBe('شکسته');
    expect(bidiHint).not.toMatch(/مرورniku|textarea|editor/i);

    fetchSpy.mockRestore();
    dispose();
  });

  it('routes locale updates and Jalali date formatting through TauriBridge', async () => {
    const mock = resetTauriBridgeMock();

    render(
      <I18nProvider>
        <Probe />
      </I18nProvider>,
    );

    fireEvent.click(screen.getByRole('button', { name: 'Switch Persian' }));
    fireEvent.click(screen.getByRole('button', { name: 'Switch ArabicIndic' }));
    fireEvent.click(screen.getByRole('button', { name: 'Switch Jalali' }));

    await waitFor(() => {
      expect(document.documentElement.dir).toBe('rtl');
      expect(document.documentElement.lang).toBe('fa');
    });

    fireEvent.click(screen.getByRole('button', { name: 'Format Norooz' }));

    await waitFor(() => {
      expect(screen.getByTestId('formatted-date')).toHaveTextContent('۱۴۰۳-۰۱-۰۱');
    });

    expect(mock.invokeCalls.some((c) => c.cmd === 'update_locale_settings')).toBe(true);
    expect(mock.invokeCalls.some((c) => c.cmd === 'format_date')).toBe(true);
  });

  it('serializes rapid locale updates without reverting to stale intermediate echoes', async () => {
    const mock = resetTauriBridgeMock();
    const originalInvoke = mock.invoke;
    const dispatchedSettings: LocaleSettings[] = [];
    let resolveFirstUpdate!: (value: unknown) => void;
    let updateCallCount = 0;

    mock.invoke = async <T,>(cmd: string, args?: Record<string, unknown>): Promise<T> => {
      if (cmd === 'update_locale_settings') {
        updateCallCount += 1;
        const reqSettings = (args?.request as { settings: LocaleSettings })?.settings;
        dispatchedSettings.push(reqSettings);
        if (updateCallCount === 1) {
          return new Promise<T>((resolve) => {
            resolveFirstUpdate = resolve as (value: unknown) => void;
          });
        }
      }
      return originalInvoke<T>(cmd, args);
    };

    const dispose = await initializeEventListeners();
    render(
      <I18nProvider>
        <Probe />
      </I18nProvider>,
    );

    await waitFor(() => {
      expect(document.documentElement.dataset.localizationStatus).toBe('ready');
    });

    // Rapidly fire three separate locale updates before the first TauriBridge round-trip finishes.
    fireEvent.click(screen.getByRole('button', { name: 'Switch Persian' }));
    fireEvent.click(screen.getByRole('button', { name: 'Switch ArabicIndic' }));
    fireEvent.click(screen.getByRole('button', { name: 'Switch Jalali' }));

    // Only the first update is in flight initially; subsequent updates wait in the queue.
    await waitFor(() => {
      expect(dispatchedSettings).toHaveLength(1);
    });
    expect(dispatchedSettings).toEqual([
      { locale: 'fa', numeral_system: 'latin', calendar_system: 'gregorian' },
    ]);

    // Emitting a stale echo for the first update must NOT clobber the optimistic final state.
    mock.emit('locale_settings_changed', {
      locale: 'fa',
      numeral_system: 'latin',
      calendar_system: 'gregorian',
    });
    expect(screen.getByTestId('numerals')).toHaveTextContent('arabic-indic');
    expect(screen.getByTestId('calendar')).toHaveTextContent('jalali');

    resolveFirstUpdate({
      locale: 'fa',
      numeral_system: 'latin',
      calendar_system: 'gregorian',
    });

    await waitFor(() => {
      expect(dispatchedSettings).toHaveLength(3);
    });
    expect(dispatchedSettings).toEqual([
      { locale: 'fa', numeral_system: 'latin', calendar_system: 'gregorian' },
      { locale: 'fa', numeral_system: 'arabic-indic', calendar_system: 'gregorian' },
      { locale: 'fa', numeral_system: 'arabic-indic', calendar_system: 'jalali' },
    ]);
    expect(screen.getByTestId('locale')).toHaveTextContent('fa');
    expect(screen.getByTestId('numerals')).toHaveTextContent('arabic-indic');
    expect(screen.getByTestId('calendar')).toHaveTextContent('jalali');

    dispose();
  });
});
