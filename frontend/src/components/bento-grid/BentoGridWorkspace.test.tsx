import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../../App';
import { I18nProvider } from '../../i18n/context';
import { resetTauriBridgeMock } from '../../test/tauriBridgeMock';
import type { Note, Widget } from '../../types/ipc';

function renderWorkspace() {
  return render(
    <I18nProvider>
      <App />
    </I18nProvider>,
  );
}

describe('BentoGrid interactions and all six Widget renderers via TauriBridge seam', () => {
  const noteId = '11111111-1111-4111-8111-000000000010';
  const sourceNoteId = '11111111-1111-4111-8111-000000000020';

  const baseNote: Note = {
    id: noteId,
    title: 'Bento Showcase Note',
    content: [
      '# Bento Showcase',
      '',
      'Rich **markdown** body.',
      '',
      'Inline math $E = mc^2$ and block:',
      '',
      '$$',
      '\\frac{a}{b} + \\sqrt{x}',
      '$$',
      '',
      '```mermaid',
      'graph TD',
      '  A[Start] --> B[Finish]',
      '```',
      '',
      '> [!WARNING]',
      '> Watch out for overlap.',
    ].join('\n'),
    frontmatter: { tags: ['showcase'] },
    created_at: '2026-12-05T10:00:00Z',
    updated_at: '2026-12-05T10:00:00Z',
    file_path: `/tmp/kenarnevis/notes/${noteId}.md`,
  };

  const sourceNote: Note = {
    id: sourceNoteId,
    title: 'Linked Source Note',
    content: '# Intro\n\nFirst paragraph.\n\n## Persian Fragment\n\nمتن برگزیده از یادداشت مبدأ.',
    frontmatter: {},
    created_at: '2026-12-05T10:00:00Z',
    updated_at: '2026-12-05T10:00:00Z',
    file_path: `/tmp/kenarnevis/notes/${sourceNoteId}.md`,
  };

  beforeEach(() => {
    document.documentElement.dir = 'ltr';
    document.documentElement.lang = 'en';
    resetTauriBridgeMock();
  });

  it('supports drag reorder, snap-to-grid clamping, resize, collision blocking, expand/collapse, remove, and Breakpoint reflow', async () => {
    const w1: Widget = {
      id: '22222222-2222-4222-8222-000000000001',
      note_id: noteId,
      widget_type: 'note',
      coordinates: {
        desktop: { row_start: 1, col_start: 1, row_span: 2, col_span: 4 },
      },
      fragment_id: null,
      created_at: '2026-12-05T10:00:00Z',
      updated_at: '2026-12-05T10:00:00Z',
    };
    const w2: Widget = {
      id: '22222222-2222-4222-8222-000000000002',
      note_id: noteId,
      widget_type: 'callout',
      coordinates: {
        desktop: { row_start: 1, col_start: 5, row_span: 2, col_span: 4 },
      },
      fragment_id: '0',
      created_at: '2026-12-05T10:00:00Z',
      updated_at: '2026-12-05T10:00:00Z',
    };

    const mock = resetTauriBridgeMock({
      notes: [baseNote],
      widgets: [w1, w2],
    });
    renderWorkspace();

    const grid = await screen.findByRole('region', { name: 'Bento Grid' });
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

    await waitFor(() => {
      expect(within(grid).getByRole('heading', { name: 'Bento Showcase' })).toBeInTheDocument();
    });

    const w1Element = grid.children[0] as HTMLElement;
    const w2Element = grid.children[1] as HTMLElement;
    expect(w1Element.style.gridColumn).toBe('1 / span 4');

    // Attempt dragging w1 onto w2 (col 5) -> collision blocked, stays at col 1
    const w1Handle = w1Element.querySelector('.widget-drag-handle') as HTMLElement;
    fireEvent.pointerDown(w1Handle, { clientX: 0, clientY: 0, pointerId: 1 });
    fireEvent.pointerMove(window, { clientX: 400, clientY: 0 });
    expect(w1Element.style.gridColumn).toBe('1 / span 4');

    // Drag w1 to row 3 and far past right grid edge (dx = 2000) -> clamps to max col_start (9)
    fireEvent.pointerMove(window, { clientX: 2000, clientY: 200 });
    expect(w1Element.style.gridColumn).toBe('9 / span 4');

    // Move back to col 1, row 3 and commit
    fireEvent.pointerMove(window, { clientX: 0, clientY: 200 });
    fireEvent.pointerUp(window);

    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'move_widget')).toBe(true);
    });
    expect(w1Element.style.gridRow).toBe('3 / span 2');

    // Resize w2 wider by +2 columns (200px on 1200px / 12 cols = +2 cols)
    const w2Resize = within(w2Element).getByLabelText('Resize Widget');
    fireEvent.pointerDown(w2Resize, { clientX: 800, clientY: 0, pointerId: 2 });
    fireEvent.pointerMove(window, { clientX: 1000, clientY: 0 });
    fireEvent.pointerUp(window);

    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'resize_widget')).toBe(true);
    });
    expect(w2Element.style.gridColumn).toBe('5 / span 6');

    // Expand and collapse w1
    fireEvent.click(within(w1Element).getByRole('button', { name: 'Expand Widget' }));
    expect(w1Element.style.gridColumn).toBe('1 / -1');
    fireEvent.click(within(w1Element).getByRole('button', { name: 'Collapse Widget' }));
    expect(w1Element.style.gridColumn).toBe('1 / span 4');

    // Switch Breakpoint to mobile (4 columns) -> invokes recalculate_grid and clamps columns
    fireEvent.change(screen.getByLabelText('Breakpoint'), { target: { value: 'mobile' } });
    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'recalculate_grid')).toBe(true);
    });
    expect(grid.style.gridTemplateColumns).toBe('repeat(4, 1fr)');

    // Remove w2
    fireEvent.click(within(w2Element).getByRole('button', { name: 'Remove Widget' }));
    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'remove_widget')).toBe(true);
    });
    expect(grid.querySelectorAll('[data-widget-id]').length).toBe(1);
  });

  it('renders live Note, NoteFragment, Embed (image + iframe), Callout, Mermaid, and Math widgets', async () => {
    const makeWidget = (
      idx: number,
      widget_type: Widget['widget_type'],
      col_start: number,
      row_start: number,
      fragment_id: string | null = null,
      targetNote = noteId,
    ): Widget => ({
      id: `22222222-2222-4222-8222-00000000001${idx}`,
      note_id: targetNote,
      widget_type,
      coordinates: {
        desktop: { row_start, col_start, row_span: 2, col_span: 4 },
      },
      fragment_id,
      created_at: '2026-12-05T10:00:00Z',
      updated_at: '2026-12-05T10:00:00Z',
    });

    const widgets: Widget[] = [
      makeWidget(1, 'note', 1, 1, null),
      makeWidget(2, 'note_fragment', 5, 1, `${sourceNoteId}#Persian Fragment`),
      makeWidget(3, 'embed', 9, 1, 'https://example.com/diagram.png'),
      makeWidget(4, 'callout', 1, 3, '0'),
      makeWidget(5, 'mermaid', 5, 3, '0'),
      makeWidget(6, 'math', 9, 3, '1'),
      makeWidget(7, 'embed', 1, 5, 'https://example.com/embedded-frame'),
    ];

    resetTauriBridgeMock({
      notes: [baseNote, sourceNote],
      widgets,
    });
    renderWorkspace();

    const grid = await screen.findByRole('region', { name: 'Bento Grid' });

    // 1. Note renderer shows rendered markdown HTML (not placeholder text)
    await waitFor(() => {
      expect(within(grid).getByRole('heading', { name: 'Bento Showcase' })).toBeInTheDocument();
    });
    expect(within(grid).queryByText('Rendered markdown content appears here.')).not.toBeInTheDocument();

    // 2. NoteFragment renderer shows linked excerpt from sourceNote
    expect(within(grid).getByText(/متن برگزیده از یادداشت مبدأ/)).toBeInTheDocument();

    // 3. Embed renderer renders live <img> for image URL and sandboxed <iframe> for web URL
    const embedImg = within(grid).getByRole('img', { name: /Embed/i });
    expect(embedImg).toHaveAttribute('src', 'https://example.com/diagram.png');
    const embedFrame = grid.querySelector('iframe.embed-frame') as HTMLIFrameElement;
    expect(embedFrame).toBeInTheDocument();
    expect(embedFrame).toHaveAttribute('src', 'https://example.com/embedded-frame');

    // 4. Callout renderer renders GFM admonition kind + content
    const calloutWidgetEl = grid.querySelector(
      '[data-widget-id="22222222-2222-4222-8222-000000000014"]',
    ) as HTMLElement;
    expect(within(calloutWidgetEl).getByText('Watch out for overlap.')).toBeInTheDocument();
    expect(within(calloutWidgetEl).getAllByText(/warning/i).length).toBeGreaterThanOrEqual(1);

    // 5. Mermaid renderer renders real SVG diagram with nodes from mermaid_blocks[0]
    const mermaidSvg = grid.querySelector('.mermaid-svg');
    expect(mermaidSvg).toBeInTheDocument();
    expect(mermaidSvg?.textContent).toContain('Start');
    expect(mermaidSvg?.textContent).toContain('Finish');

    // 6. Math renderer renders structured MathML/KaTeX DOM for \frac{a}{b} + \sqrt{x}
    const mathWrap = grid.querySelector('.katex-rendered') as HTMLElement;
    expect(mathWrap).toBeInTheDocument();
    const mathEl = mathWrap.querySelector('math');
    expect(mathEl).not.toBeNull();
    expect(mathEl?.querySelector('mfrac')).not.toBeNull();
    expect(mathEl?.querySelector('msqrt')).not.toBeNull();
  });

  it('supports MouseEvent drag and resize fallback when PointerEvent is absent (WebDriver mouse actions)', async () => {
    const w1: Widget = {
      id: '22222222-2222-4222-8222-000000000099',
      note_id: noteId,
      widget_type: 'note',
      coordinates: {
        desktop: { row_start: 1, col_start: 1, row_span: 2, col_span: 4 },
      },
      fragment_id: null,
      created_at: '2026-12-05T10:00:00Z',
      updated_at: '2026-12-05T10:00:00Z',
    };
    const mock = resetTauriBridgeMock({
      notes: [baseNote],
      widgets: [w1],
    });
    renderWorkspace();

    const grid = await screen.findByRole('region', { name: 'Bento Grid' });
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

    const w1El = grid.children[0] as HTMLElement;
    const w1Handle = w1El.querySelector('.widget-drag-handle') as HTMLElement;
    fireEvent.mouseDown(w1Handle, { clientX: 50, clientY: 50, button: 0 });
    fireEvent.mouseMove(window, { clientX: 450, clientY: 50 });
    fireEvent.mouseUp(window, { clientX: 450, clientY: 50, button: 0 });

    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'move_widget')).toBe(true);
    });
    expect(w1El.style.gridColumn).toBe('5 / span 4');

    const resizeHandle = within(w1El).getByLabelText('Resize Widget');
    fireEvent.mouseDown(resizeHandle, { clientX: 800, clientY: 10, button: 0 });
    fireEvent.mouseMove(window, { clientX: 1000, clientY: 10 });
    fireEvent.mouseUp(window, { clientX: 1000, clientY: 10, button: 0 });

    await waitFor(() => {
      expect(mock.invokeCalls.some((c) => c.cmd === 'resize_widget')).toBe(true);
    });
    expect(w1El.style.gridColumn).toBe('5 / span 6');
  });
});
