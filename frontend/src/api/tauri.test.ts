import { beforeEach, describe, expect, it } from 'vitest';
import {
  getLocaleSettings,
  initializeEventListeners,
  listen,
  parseMarkdown,
  saveGridLayout,
  updateLocaleSettings,
} from './tauri';
import { resetTauriBridgeMock } from '../test/tauriBridgeMock';
import type { AppSettings } from '../types/ipc';

describe('TauriBridge contract', () => {
  beforeEach(() => {
    resetTauriBridgeMock();
  });

  it('unwraps Rust tagged AppEvent payloads including settings_changed across re-initializations', async () => {
    const dispose1 = await initializeEventListeners();
    const received1: AppSettings[] = [];
    const unsub1 = listen('settings_changed', (payload) => {
      received1.push(payload);
    });

    const mock1 = resetTauriBridgeMock();
    // Re-initializing after cleanup/reset must attach to fresh event listeners.
    if (typeof dispose1 === 'function') dispose1();
    const dispose2 = await initializeEventListeners();

    const updated: AppSettings = {
      schema_version: 1,
      font_settings: {
        family: 'Noto Nastaliq Urdu',
        fallback_family: 'Noto Sans',
        size: 18,
        weight: 500,
        line_height: 1.7,
        letter_spacing: 0.2,
        rtl_override: true,
      },
      locale_settings: {
        locale: 'fa',
        numeral_system: 'arabic-indic',
        calendar_system: 'jalali',
      },
      current_breakpoint: { name: 'desktop', min_width: 1024, column_count: 12 },
    };
    mock1.emit('settings_changed', updated);

    expect(received1).toHaveLength(1);
    expect(received1[0].locale_settings.numeral_system).toBe('arabic-indic');

    unsub1();
    if (typeof dispose2 === 'function') dispose2();
  });

  it('sends and receives snake_case LocaleSettings fields', async () => {
    const mock = resetTauriBridgeMock();
    const updated = await updateLocaleSettings({
      settings: {
        locale: 'fa',
        numeral_system: 'arabic-indic',
        calendar_system: 'jalali',
      },
    });
    expect(updated).toEqual({
      locale: 'fa',
      numeral_system: 'arabic-indic',
      calendar_system: 'jalali',
    });

    const fetched = await getLocaleSettings();
    expect(fetched.numeral_system).toBe('arabic-indic');
    expect(fetched.calendar_system).toBe('jalali');

    const getCall = mock.invokeCalls.find((c) => c.cmd === 'get_locale_settings');
    expect(getCall?.args).toBeUndefined();
  });

  it('returns ParseMarkdownResponse blocks and ast_metadata plus GridLayoutSidecar on save', async () => {
    const parsed = await parseMarkdown({
      content: 'Inline $x^2$\n\n```mermaid\ngraph TD\nA-->B\n```\n\n> [!NOTE]\n> Hello',
      extensions: ['tables', 'footnotes', 'strikethrough', 'tasklist', 'math'],
    });
    expect(parsed.math_blocks).toHaveLength(1);
    expect(parsed.mermaid_blocks).toHaveLength(1);
    expect(parsed.callout_blocks).toHaveLength(1);
    expect(parsed.ast_metadata.code_block_count).toBe(1);

    const sidecar = await saveGridLayout({
      note_id: '11111111-1111-4111-8111-000000000001',
      breakpoint: 'desktop',
      widgets: [],
    });
    expect(sidecar).toMatchObject({
      note_id: '11111111-1111-4111-8111-000000000001',
      schema_version: 1,
    });
  });
});
