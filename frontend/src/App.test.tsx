import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it } from 'vitest';
import App from './App';
import { I18nProvider } from './i18n/context';
import { resetTauriBridgeMock } from './test/tauriBridgeMock';
import type { Note } from './types/ipc';

function makeNote(overrides: Partial<Note> & { id: string; title: string }): Note {
  const now = '2026-12-05T12:00:00Z';
  return {
    content: '',
    frontmatter: {},
    created_at: now,
    updated_at: now,
    file_path: `/tmp/kenarnevis/notes/${overrides.id}.md`,
    ...overrides,
  };
}

function renderApp() {
  return render(
    <I18nProvider>
      <App />
    </I18nProvider>,
  );
}

describe('AppShell, Sidebar, Modals, CommandPalette, and Settings via TauriBridge seam', () => {
  beforeEach(() => {
    document.documentElement.dir = 'ltr';
    document.documentElement.lang = 'en';
    resetTauriBridgeMock();
  });

  it('removes static status card and wires Sidebar selection, search, tag filter, and new Note creation', async () => {
    const noteA = makeNote({
      id: '11111111-1111-4111-8111-000000000001',
      title: 'Alpha Persian Note',
      content: '# سلام\n\nBody of alpha.',
      frontmatter: { tags: ['persian', 'bento'] },
    });
    const noteB = makeNote({
      id: '11111111-1111-4111-8111-000000000002',
      title: 'Beta Architecture',
      content: '# Architecture\n\nRust authoritative state.',
      frontmatter: { tags: ['rust'] },
    });

    const mock = resetTauriBridgeMock({ notes: [noteA, noteB] });
    renderApp();

    // Static status card must be gone
    const noteList = await screen.findByRole('listbox', { name: 'Notes' });
    await waitFor(() => {
      expect(within(noteList).getByText('Alpha Persian Note')).toBeInTheDocument();
      expect(document.querySelector('[data-workspace-status="ready"]')).not.toBeNull();
    });
    expect(screen.queryByText('Project Status')).not.toBeInTheDocument();
    expect(screen.queryByText('Tauri Backend')).not.toBeInTheDocument();

    // Collapsible sidebar toggles cleanly
    const toggleBtn = screen.getAllByRole('button', { name: 'Toggle sidebar' })[0];
    fireEvent.click(toggleBtn);
    expect(screen.queryByPlaceholderText('Search notes…')).not.toBeInTheDocument();
    fireEvent.click(screen.getAllByRole('button', { name: 'Toggle sidebar' })[0]);
    expect(screen.getByPlaceholderText('Search notes…')).toBeInTheDocument();

    // Tag filter matches frontmatter tags even when tag name is absent from title/content
    const reopenedList = screen.getByRole('listbox', { name: 'Notes' });
    fireEvent.click(screen.getByRole('button', { name: 'Tags' }));
    const rustTag = screen.getByRole('button', { name: '#rust' });
    fireEvent.click(rustTag);
    expect(within(reopenedList).getByText('Beta Architecture')).toBeInTheDocument();
    expect(within(reopenedList).queryByText('Alpha Persian Note')).not.toBeInTheDocument();

    // Toggling tag off restores all notes; search filters by title/content
    fireEvent.click(rustTag);
    expect(within(reopenedList).getByText('Alpha Persian Note')).toBeInTheDocument();
    fireEvent.change(screen.getByPlaceholderText('Search notes…'), {
      target: { value: 'Architecture' },
    });
    expect(within(reopenedList).getByText('Beta Architecture')).toBeInTheDocument();
    expect(within(reopenedList).queryByText('Alpha Persian Note')).not.toBeInTheDocument();
    fireEvent.change(screen.getByPlaceholderText('Search notes…'), { target: { value: '' } });

    // Selecting Beta loads its content into MarkdownEditor
    fireEvent.click(within(reopenedList).getByText('Beta Architecture'));
    await waitFor(() => {
      const editor = screen.getByPlaceholderText('Write markdown…') as HTMLTextAreaElement;
      expect(editor.value).toContain('Rust authoritative state.');
    });

    // Creating a new note invokes create_note with real UUID (never hardcoded 'kenar-nevis-grid')
    fireEvent.click(screen.getByRole('button', { name: 'New note' }));
    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'create_note')).toBe(true);
    });
    expect(
      mock.invokeCalls.some((c) => JSON.stringify(c.args ?? {}).includes('kenar-nevis-grid')),
    ).toBe(false);
  });

  it('supports Modal Esc/backdrop/focus and Cmd+K CommandPalette keyboard navigation', async () => {
    resetTauriBridgeMock({
      notes: [
        makeNote({
          id: '11111111-1111-4111-8111-000000000001',
          title: 'Palette Note',
          content: '# Hello',
        }),
      ],
    });
    renderApp();

    const noteList = screen.getByRole('listbox', { name: 'Notes' });
    await waitFor(() => {
      expect(within(noteList).getByText('Palette Note')).toBeInTheDocument();
    });

    // Cmd+K opens CommandPalette and focuses search input
    fireEvent.keyDown(document, { key: 'k', metaKey: true });
    const paletteDialog = screen.getByRole('dialog', { name: 'Commands' });
    expect(paletteDialog).toBeInTheDocument();
    const paletteInput = within(paletteDialog).getByPlaceholderText('Search commands…');
    expect(document.activeElement).toBe(paletteInput);

    // ArrowDown navigates to Settings, Enter opens Settings modal
    fireEvent.keyDown(document, { key: 'ArrowDown' }); // New note -> Settings
    const options = within(paletteDialog).getAllByRole('option');
    expect(options[1]).toHaveAttribute('aria-selected', 'true');
    fireEvent.keyDown(document, { key: 'Enter' });

    const settingsDialog = await screen.findByRole('dialog', { name: 'Settings' });
    expect(document.activeElement).toBe(settingsDialog);

    // Esc closes Settings modal
    fireEvent.keyDown(settingsDialog, { key: 'Escape' });
    expect(screen.queryByRole('dialog', { name: 'Settings' })).not.toBeInTheDocument();

    // Backdrop click closes Font Picker modal opened via Cmd+K search
    fireEvent.keyDown(document, { key: 'k', ctrlKey: true });
    const search = screen.getByPlaceholderText('Search commands…');
    fireEvent.change(search, { target: { value: 'Font' } });
    fireEvent.keyDown(document, { key: 'Enter' });

    const fontDialog = await screen.findByRole('dialog', { name: 'Font picker' });
    expect(within(fontDialog).queryByText(/coming soon/i)).not.toBeInTheDocument();
    const backdrop = fontDialog.parentElement!;
    fireEvent.click(backdrop);
    expect(screen.queryByRole('dialog', { name: 'Font picker' })).not.toBeInTheDocument();
  });

  it('connects FontSettingsPanel (global & per-Note) and Localization controls in Settings', async () => {
    const note = makeNote({
      id: '11111111-1111-4111-8111-000000000001',
      title: 'Typography Note',
      content: 'سلام دنیا',
    });
    const mock = resetTauriBridgeMock({
      notes: [note],
      settings: {
        font_settings: {
          family: 'Noto Nastaliq Urdu',
          fallback_family: 'Noto Sans',
          size: 20,
          weight: 600,
          line_height: 1.8,
          letter_spacing: 0.5,
          rtl_override: true,
        },
      },
    });
    renderApp();

    const noteList = screen.getByRole('listbox', { name: 'Notes' });
    await waitFor(() => {
      expect(within(noteList).getByText('Typography Note')).toBeInTheDocument();
    });

    // Open Settings modal and verify loaded FontSettings + Localization controls
    fireEvent.click(screen.getByRole('button', { name: 'Settings' }));
    const settingsDialog = await screen.findByRole('dialog', { name: 'Settings' });

    await waitFor(() => {
      const persianSelect = within(settingsDialog).getByLabelText(
        'Persian Family',
      ) as HTMLSelectElement;
      expect(persianSelect.value).toBe('Noto Nastaliq Urdu');
    });

    // Live preview reflects Persian & Latin sample text with selected font
    expect(within(settingsDialog).getByText('The quick brown fox jumps over the lazy dog')).toBeInTheDocument();
    expect(within(settingsDialog).getByText('روباه قهوه‌ای سریع از روی سگ تنبل پرید')).toBeInTheDocument();

    // Update global font settings and save
    fireEvent.change(within(settingsDialog).getByLabelText('Persian Family'), {
      target: { value: 'Vazirmatn' },
    });
    fireEvent.click(within(settingsDialog).getByRole('button', { name: 'Save Font Settings' }));
    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'update_font_settings')).toBe(true);
    });

    // Switch to per-Note scope in FontSettingsPanel and persist to note frontmatter
    fireEvent.change(within(settingsDialog).getByLabelText('Scope'), {
      target: { value: 'note' },
    });
    fireEvent.change(within(settingsDialog).getByLabelText('Persian Family'), {
      target: { value: 'Noto Nastaliq Urdu' },
    });
    fireEvent.click(within(settingsDialog).getByRole('button', { name: 'Save Font Settings' }));
    await waitFor(() => {
      const updateCall = mock.invokeCalls.find((c) => c.cmd === 'update_note');
      expect(updateCall).toBeDefined();
    });

    // Switch Language -> Persian, Numerals -> Arabic-Indic, Calendar -> Jalali
    fireEvent.change(within(settingsDialog).getByLabelText('Language'), {
      target: { value: 'fa' },
    });
    fireEvent.change(within(settingsDialog).getByLabelText('ارقام'), {
      target: { value: 'arabic-indic' },
    });
    fireEvent.change(within(settingsDialog).getByLabelText('تقویم'), {
      target: { value: 'jalali' },
    });

    await waitFor(() => {
      expect(document.documentElement.dir).toBe('rtl');
      expect(document.documentElement.lang).toBe('fa');
    });
    expect(mock.invokeCalls.some((c) => c.cmd === 'update_locale_settings')).toBe(true);
  });
});
