import { act, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import App from './App';
import { I18nProvider } from './i18n/context';
import { resetTauriBridgeMock } from './test/tauriBridgeMock';
import type { Note, Widget } from './types/ipc';

describe('PersianLocalization and RTL layout via TauriBridge seam', () => {
  beforeEach(() => {
    document.documentElement.dir = 'ltr';
    document.documentElement.lang = 'en';
    resetTauriBridgeMock();
  });

  it('switches root dir="rtl", mirrors RTL BentoGrid drag, renders ArabicIndic (۰-۹) numerals, and formats Jalali dates', async () => {
    const note: Note = {
      id: '11111111-1111-4111-8111-000000000099',
      title: 'یادداشت فارسی',
      content: '# سلام\n\nمتن نمونه',
      frontmatter: { tags: ['فارسی'] },
      created_at: '2024-03-20T00:00:00Z', // 1403-01-01 Jalali
      updated_at: '2024-03-20T00:00:00Z',
      file_path: '/tmp/kenarnevis/notes/11111111-1111-4111-8111-000000000099.md',
    };

    const widget: Widget = {
      id: '22222222-2222-4222-8222-000000000099',
      note_id: note.id,
      widget_type: 'mermaid',
      coordinates: { desktop: { row_start: 1, col_start: 1, row_span: 2, col_span: 4 } },
      fragment_id: 'sequenceDiagram\nAlice->>Bob: سلام',
      created_at: '2024-03-20T00:00:00Z',
      updated_at: '2024-03-20T00:00:00Z',
    };

    const embedWidget: Widget = {
      id: '22222222-2222-4222-8222-000000000100',
      note_id: note.id,
      widget_type: 'embed',
      coordinates: { desktop: { row_start: 1, col_start: 5, row_span: 2, col_span: 4 } },
      fragment_id: '/tmp/kenarnevis/snippet.txt',
      created_at: '2024-03-20T00:00:00Z',
      updated_at: '2024-03-20T00:00:00Z',
    };

    const mock = resetTauriBridgeMock({
      notes: [note],
      widgets: [widget, embedWidget],
    });
    mock.seedFile('/tmp/kenarnevis/snippet.txt', 'Embedded Persian file: سلام');

    render(
      <I18nProvider>
        <App />
      </I18nProvider>,
    );

    await waitFor(() => {
      expect(screen.getAllByText(/2024-03-20/).length).toBeGreaterThanOrEqual(2);
    });

    // EmbedWidget reads local file via TauriBridge
    await waitFor(() => {
      expect(screen.getByText('Embedded Persian file: سلام')).toBeInTheDocument();
    });

    // Open Settings and switch Language -> fa, Numerals -> arabic-indic, Calendar -> jalali
    fireEvent.click(screen.getByRole('button', { name: 'Settings' }));
    const dialog = await screen.findByRole('dialog', { name: 'Settings' });

    fireEvent.change(within(dialog).getByLabelText('Language'), {
      target: { value: 'fa' },
    });
    fireEvent.change(within(dialog).getByLabelText('ارقام'), {
      target: { value: 'arabic-indic' },
    });
    fireEvent.change(within(dialog).getByLabelText('تقویم'), {
      target: { value: 'jalali' },
    });

    await waitFor(() => {
      expect(document.documentElement.dir).toBe('rtl');
      expect(document.documentElement.lang).toBe('fa');
    });

    // Persian numerals (۰-۹) and Jalali date (۱۴۰۳-۰۱-۰۱) appear in Settings & Font panel;
    // numeral option labels keep their distinct (123) / (۱۲۳) examples intact.
    await waitFor(() => {
      expect(within(dialog).getByText(/۱۲۳۴۵۶۷۸۹۰/)).toBeInTheDocument();
      expect(within(dialog).getByText('۱۴۰۳-۰۱-۰۱')).toBeInTheDocument();
      expect(within(dialog).getByText('۱۶px')).toBeInTheDocument();
    });
    expect(within(dialog).getByRole('option', { name: /لاتین \(123\)/ })).toBeInTheDocument();
    expect(within(dialog).getByRole('option', { name: /عربی-هندی \(۱۲۳\)/ })).toBeInTheDocument();

    fireEvent.keyDown(dialog, { key: 'Escape' });

    // Persian UI title, ArabicIndic breakpoint column counts, and Jalali note metadata timestamps render
    expect(screen.getByRole('heading', { name: 'کنارنویس' })).toBeInTheDocument();
    expect(screen.getAllByText(/۱۴۰۳-۰۱-۰۱/).length).toBeGreaterThanOrEqual(2);
    expect(screen.getByRole('option', { name: /دسکتاپ \(۱۲\)/ })).toBeInTheDocument();

    // Sequence diagram widget rendered cleanly
    const svg = document.querySelector('.mermaid-svg');
    expect(svg?.textContent).toContain('Alice');
    expect(svg?.textContent).toContain('Bob');

    // In RTL mode, dragging leftward (negative dx) moves inline-start column forward (1 -> 9)
    const grid = screen.getByRole('region', { name: 'شبکه بنتو' });
    vi.spyOn(grid, 'getBoundingClientRect').mockReturnValue({
      x: 0,
      y: 0,
      top: 0,
      left: 0,
      bottom: 200,
      right: 1200,
      width: 1200,
      height: 200,
      toJSON: () => ({}),
    });
    const firstWidget = grid.children[0] as HTMLElement;
    const handle = firstWidget.querySelector('.widget-drag-handle') as HTMLElement;
    fireEvent.pointerDown(handle, { clientX: 1000, clientY: 0, pointerId: 1 });
    fireEvent.pointerMove(window, { clientX: 200, clientY: 0 });
    fireEvent.pointerUp(window);

    await waitFor(() => {
      expect(firstWidget.style.gridColumn).toBe('9 / span 4');
    });

    // Rust settings_changed reset restores dir="ltr" and lang="en"
    act(() => {
      mock.emit('settings_changed', {
        schema_version: 1,
        font_settings: {
          family: 'Vazirmatn',
          fallback_family: 'Noto Sans Arabic',
          size: 16,
          weight: 400,
          line_height: 1.6,
          letter_spacing: 0,
          rtl_override: true,
        },
        locale_settings: {
          locale: 'en',
          numeral_system: 'latin',
          calendar_system: 'gregorian',
        },
        current_breakpoint: { name: 'desktop', min_width: 1024, column_count: 12 },
      });
    });

    await waitFor(() => {
      expect(document.documentElement.dir).toBe('ltr');
      expect(document.documentElement.lang).toBe('en');
    });
  });
});
