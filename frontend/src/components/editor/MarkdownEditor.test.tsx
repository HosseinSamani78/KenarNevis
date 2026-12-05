import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../../App';
import { I18nProvider } from '../../i18n/context';
import { resetTauriBridgeMock } from '../../test/tauriBridgeMock';
import type { Note } from '../../types/ipc';
import { resolveBidiDirection } from './bidiHelpers';

function renderWorkspace() {
  return render(
    <I18nProvider>
      <App />
    </I18nProvider>,
  );
}

describe('bidiHelpers', () => {
  it('resolves first strong directional character for mixed Persian/Latin text', () => {
    expect(resolveBidiDirection('سلام Hello')).toBe('rtl');
    expect(resolveBidiDirection('Hello سلام')).toBe('ltr');
    expect(resolveBidiDirection('1234 !@# سلام')).toBe('rtl');
    expect(resolveBidiDirection('1234')).toBe('ltr');
  });
});

describe('MarkdownEditor via TauriBridge seam', () => {
  const note: Note = {
    id: '11111111-1111-4111-8111-000000000030',
    title: 'Editor Note',
    content: '# Heading\n\nInitial body.',
    frontmatter: {},
    created_at: '2026-12-05T10:00:00Z',
    updated_at: '2026-12-05T10:00:00Z',
    file_path: '/tmp/kenarnevis/notes/11111111-1111-4111-8111-000000000030.md',
  };

  beforeEach(() => {
    document.documentElement.dir = 'ltr';
    document.documentElement.lang = 'en';
    resetTauriBridgeMock();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('supports split/edit/preview modes and frontmatter detection/insertion', async () => {
    resetTauriBridgeMock({ notes: [note] });
    renderWorkspace();

    const textarea = (await screen.findByPlaceholderText(
      'Write markdown…',
    )) as HTMLTextAreaElement;
    expect(textarea.value).toContain('Initial body.');
    expect(document.querySelector('.editor-preview')).toBeInTheDocument();

    // Switch to Edit mode (preview unmounts)
    fireEvent.click(screen.getByRole('button', { name: 'Edit' }));
    expect(screen.getByPlaceholderText('Write markdown…')).toBeInTheDocument();
    expect(document.querySelector('.editor-preview')).not.toBeInTheDocument();

    // Switch to Preview mode (textarea unmounts)
    fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
    expect(screen.queryByPlaceholderText('Write markdown…')).not.toBeInTheDocument();
    expect(document.querySelector('.editor-preview')).toBeInTheDocument();

    // Back to Split mode
    fireEvent.click(screen.getByRole('button', { name: 'Split' }));
    expect(screen.getByPlaceholderText('Write markdown…')).toBeInTheDocument();
    expect(document.querySelector('.editor-preview')).toBeInTheDocument();

    // Frontmatter absent initially; inserting enables badge and disables button
    const fmButton = screen.getByRole('button', { name: 'Frontmatter' });
    expect(fmButton).toBeEnabled();
    expect(screen.queryByText('Frontmatter present')).not.toBeInTheDocument();

    fireEvent.click(fmButton);
    expect(screen.getByText('Frontmatter present')).toBeInTheDocument();
    expect(fmButton).toBeDisabled();
    expect((screen.getByPlaceholderText('Write markdown…') as HTMLTextAreaElement).value).toMatch(
      /^---\n/,
    );
  });

  it('debounces parse_markdown and update_note across rapid keystrokes', async () => {
    const mock = resetTauriBridgeMock({ notes: [note] });
    renderWorkspace();

    const textarea = await screen.findByPlaceholderText('Write markdown…');
    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'parse_markdown')).toBe(true);
    });

    vi.useFakeTimers();
    const initialParseCount = mock.invokeCalls.filter((c) => c.cmd === 'parse_markdown').length;

    fireEvent.change(textarea, { target: { value: 'Step 1' } });
    fireEvent.change(textarea, { target: { value: 'Step 1\n\nStep 2' } });
    fireEvent.change(textarea, { target: { value: '# Debounced Title\n\nFinal text' } });

    // Before debounce window elapses, no extra parse_markdown or update_note calls fire
    expect(mock.invokeCalls.filter((c) => c.cmd === 'parse_markdown').length).toBe(
      initialParseCount,
    );
    expect(mock.invokeCalls.some((c) => c.cmd === 'update_note')).toBe(false);

    await act(async () => {
      await vi.advanceTimersByTimeAsync(200);
    });

    expect(mock.invokeCalls.filter((c) => c.cmd === 'parse_markdown').length).toBe(
      initialParseCount + 1,
    );
    expect(mock.invokeCalls.some((c) => c.cmd === 'update_note')).toBe(true);
    const preview = document.querySelector('.editor-preview') as HTMLElement;
    expect(preview.textContent).toContain('Debounced Title');
  });

  it('handles per-component bidi dir (ltr/rtl/auto) on mixed Persian/Latin input', async () => {
    const mixedNote: Note = {
      ...note,
      content: 'Hello world\n\nسلام دنیا',
    };
    resetTauriBridgeMock({ notes: [mixedNote] });
    renderWorkspace();

    const textarea = await screen.findByPlaceholderText('Write markdown…');
    const preview = document.querySelector('.editor-preview') as HTMLElement;
    await waitFor(() => {
      expect(preview.textContent).toContain('سلام دنیا');
    });

    const dirSelect = screen.getByLabelText('Text direction') as HTMLSelectElement;

    // Explicit RTL
    fireEvent.change(dirSelect, { target: { value: 'rtl' } });
    expect(textarea).toHaveAttribute('dir', 'rtl');
    expect(preview).toHaveAttribute('dir', 'rtl');

    // Explicit LTR
    fireEvent.change(dirSelect, { target: { value: 'ltr' } });
    expect(textarea).toHaveAttribute('dir', 'ltr');
    expect(preview).toHaveAttribute('dir', 'ltr');

    // Auto bidi: textarea and preview use dir="auto", and mixed paragraphs get per-block dir="auto"
    fireEvent.change(dirSelect, { target: { value: 'auto' } });
    expect(textarea).toHaveAttribute('dir', 'auto');
    expect(preview).toHaveAttribute('dir', 'auto');
    const blocks = preview.querySelectorAll('p[dir="auto"]');
    expect(blocks.length).toBeGreaterThanOrEqual(2);
  });
});
