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

  it('extracts YAML frontmatter and title on save without duplicating headers and restores frontmatter on reload', async () => {
    const noteWithFonts: Note = {
      ...note,
      frontmatter: {
        font_settings: {
          family: 'Vazirmatn',
          fallback_family: 'Noto Sans',
          size: 18,
          weight: 500,
          line_height: 1.7,
          letter_spacing: 0,
          rtl_override: true,
        },
      },
    };
    const mock = resetTauriBridgeMock({ notes: [noteWithFonts] });
    const firstMount = renderWorkspace();

    const textarea = await screen.findByPlaceholderText('Write markdown…');
    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'parse_markdown')).toBe(true);
    });

    vi.useFakeTimers();
    const edited = [
      '---',
      'title: Updated YAML Title',
      'tags: [rust, bento]',
      'author: Hafez',
      '---',
      '',
      '# Live Heading',
      '',
      'Persisted **markdown** body.',
    ].join('\n');

    fireEvent.change(textarea, { target: { value: edited } });
    await act(async () => {
      await vi.advanceTimersByTimeAsync(200);
    });
    vi.useRealTimers();

    const updateCalls = mock.invokeCalls.filter((c) => c.cmd === 'update_note');
    expect(updateCalls).toHaveLength(1);
    const req = updateCalls[0].args?.request as {
      title?: string;
      content?: string;
      frontmatter?: Record<string, unknown>;
    };
    expect(req.title).toBe('Updated YAML Title');
    expect(req.content).toBe('\n# Live Heading\n\nPersisted **markdown** body.');
    expect(req.frontmatter).toMatchObject({
      tags: ['rust', 'bento'],
      author: 'Hafez',
      font_settings: noteWithFonts.frontmatter.font_settings,
    });

    const preview = document.querySelector('.editor-preview') as HTMLElement;
    expect(preview.textContent).toContain('Live Heading');
    expect(preview.textContent).not.toContain('Updated YAML Title');

    // Simulate relaunch hydration from persisted Note (content stripped, frontmatter populated)
    firstMount.unmount();
    const persistedNotes = await mock.invoke<Note[]>('list_notes');
    resetTauriBridgeMock({ notes: persistedNotes });
    renderWorkspace();

    const reloadedTextarea = (await screen.findByPlaceholderText(
      'Write markdown…',
    )) as HTMLTextAreaElement;
    expect(reloadedTextarea.value).toMatch(/^---\n/);
    expect(reloadedTextarea.value).toContain('title: Updated YAML Title');
    expect(reloadedTextarea.value).toContain('author: Hafez');
    expect(reloadedTextarea.value).toContain('# Live Heading');
    expect(screen.getByText('Frontmatter present')).toBeInTheDocument();
  });

  it('recognizes empty YAML frontmatter fences and drops stale out-of-order parse saves', async () => {
    const mock = resetTauriBridgeMock({ notes: [note] });
    renderWorkspace();

    const textarea = await screen.findByPlaceholderText('Write markdown…');
    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'parse_markdown')).toBe(true);
    });

    // Empty frontmatter fence `---\n---\n` should enable the Frontmatter badge and strip fences on save.
    fireEvent.change(textarea, { target: { value: '---\n---\n\n# Empty Header' } });
    expect(screen.getByText('Frontmatter present')).toBeInTheDocument();
    await waitFor(() => {
      const updateCalls = mock.invokeCalls.filter((c) => c.cmd === 'update_note');
      expect(updateCalls.length).toBeGreaterThanOrEqual(1);
    });
    const lastUpdate = mock.invokeCalls.filter((c) => c.cmd === 'update_note').at(-1);
    expect((lastUpdate?.args?.request as { content?: string })?.content).toBe('\n# Empty Header');

    // Out-of-order parse_markdown: stale slow parse must NOT trigger update_note after newer edit.
    const originalInvoke = mock.invoke;
    let resolveStale!: (value: unknown) => void;
    let parseCount = 0;
    const savedBodies: string[] = [];
    mock.invoke = async <T,>(cmd: string, args?: Record<string, unknown>): Promise<T> => {
      if (cmd === 'parse_markdown') {
        parseCount += 1;
        if (parseCount === 1) {
          return new Promise<T>((resolve) => {
            resolveStale = resolve as (value: unknown) => void;
          });
        }
      }
      if (cmd === 'update_note') {
        savedBodies.push(String((args?.request as { content?: string })?.content ?? ''));
      }
      return originalInvoke<T>(cmd, args);
    };

    vi.useFakeTimers();
    fireEvent.change(textarea, { target: { value: 'Stale Body' } });
    await act(async () => {
      await vi.advanceTimersByTimeAsync(160);
    });
    fireEvent.change(textarea, { target: { value: 'Fresh Body' } });
    await act(async () => {
      await vi.advanceTimersByTimeAsync(160);
    });
    vi.useRealTimers();

    await act(async () => {
      resolveStale({
        html: '<p>Stale Body</p>',
        frontmatter: {},
        headings: [],
        math_blocks: [],
        mermaid_blocks: [],
        callout_blocks: [],
        ast_metadata: {
          word_count: 2,
          heading_count: 0,
          link_count: 0,
          image_count: 0,
          code_block_count: 0,
          table_count: 0,
        },
      });
    });

    expect(savedBodies).toEqual(['Fresh Body']);
  });
});
