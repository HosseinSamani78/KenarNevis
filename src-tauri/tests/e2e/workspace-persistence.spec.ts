import fs from 'node:fs';
import path from 'node:path';
import { expect, test } from './tauriHarness';
import { ELEMENT_KEY } from './webdriverClient';

interface GridCoordinates {
  row_start: number;
  col_start: number;
  row_span: number;
  col_span: number;
}

interface NotePayload {
  id: string;
  title: string;
  content: string;
  frontmatter: Record<string, unknown>;
}

interface WidgetPayload {
  id: string;
  note_id: string;
  widget_type: string;
  coordinates: Record<string, GridCoordinates>;
}

interface GridLayoutSidecarPayload {
  note_id: string;
  schema_version: number;
  layouts: Record<
    string,
    Array<{
      widget_id: string;
      widget_type: string;
      coordinates: GridCoordinates;
      fragment_id?: string | null;
    }>
  >;
}

test.describe('Note, MarkdownDocument, and BentoGrid Widget persistence across relaunch', () => {
  test('edits Note markdown & YAML frontmatter, enforces BentoGrid constraints, writes PersistenceLayer files, and restores across relaunch', async ({
    tauriApp,
  }) => {
    await tauriApp.waitForWorkspaceReady();
    await tauriApp.observeBridgeEvents([
      'note_created',
      'note_updated',
      'widget_added',
      'widget_moved',
      'widget_resized',
      'widget_removed',
      'grid_layout_changed',
    ]);
    const { client, dataDir } = tauriApp;

    // 1. Create a new Note through the live UI.
    await client.click(await client.findElement('button.note-view-new'));

    const createdNoteId = await client.waitFor(
      async () => {
        const notes = await tauriApp.invoke<NotePayload[]>('list_notes');
        return notes.length === 1 ? notes[0].id : null;
      },
      { description: 'initial Note creation' },
    );

    // 2. Insert and edit both YAML frontmatter and Markdown content in MarkdownEditor.
    const fmButton = await client.findElement('button[title="Frontmatter"]');
    await client.click(fmButton);

    const fmBadge = await client.waitFor(
      async () => client.findElement('.editor-badge'),
      { description: 'Frontmatter present badge after insertion' },
    );
    expect(await client.getText(fmBadge)).toBe('Frontmatter present');
    expect(await client.getProperty<boolean>(fmButton, 'disabled')).toBe(true);

    const textarea = await client.findElement('.editor-textarea');
    const editedSource = [
      '---',
      'title: Bento Workspace Note',
      'tags:',
      '  - rust',
      '  - bento',
      'author: Hafez',
      '---',
      '',
      '# Live Markdown Heading',
      '',
      'Body with **bold**, ~~struck~~, and [link](https://example.com).',
      '',
      '- [x] Persisted task item',
      '',
      '> [!WARNING]',
      '> Watch out for grid overlaps.',
      '',
      '$$',
      'E = mc^2',
      '$$',
    ].join('\n');

    await client.clear(textarea);
    await client.sendKeys(textarea, editedSource);

    // Verify live MarkdownDocument rendering and Sidebar reflection of frontmatter title & tags.
    await client.waitFor(
      async () => {
        const headingText = await client.getText(await client.findElement('.editor-preview h1'));
        const delText = await client.getText(await client.findElement('.editor-preview del'));
        const alertText = await client.getText(
          await client.findElement('.editor-preview .markdown-alert-warning'),
        );
        const titleText = await client.getText(
          await client.findElement('.sidebar-note-item.active .sidebar-note-title'),
        );

        return headingText === 'Live Markdown Heading' &&
          delText === 'struck' &&
          alertText.includes('Watch out for grid overlaps.') &&
          titleText === 'Bento Workspace Note'
          ? true
          : null;
      },
      { description: 'live MarkdownDocument preview and YAML frontmatter title reflection' },
    );

    const previewText = await client.getText(await client.findElement('.editor-preview'));
    expect(previewText).not.toContain('author: Hafez');
    expect(previewText).not.toContain('title: Bento Workspace Note');

    await client.click(await client.findElement('.sidebar-tag-section-toggle'));
    const tagLabels = await client.waitFor(
      async () => {
        const els = await client.findElements('.sidebar-tag');
        const texts = await Promise.all(els.map((el) => client.getText(el)));
        return texts.includes('#bento') && texts.includes('#rust') ? texts : null;
      },
      { description: 'YAML frontmatter tags rendered in Sidebar' },
    );
    expect(tagLabels).toEqual(['#bento', '#rust']);

    // Verify PersistenceLayer wrote a single clean YAML frontmatter + body to notes/<id>.md.
    const noteMdPath = path.join(dataDir, 'notes', `${createdNoteId}.md`);
    const persistedMd = await client.waitFor(
      async () => {
        if (!fs.existsSync(noteMdPath)) return null;
        const raw = fs.readFileSync(noteMdPath, 'utf8');
        return raw.includes('title: Bento Workspace Note') &&
          raw.includes('author: Hafez') &&
          raw.includes('# Live Markdown Heading')
          ? raw
          : null;
      },
      { description: '.md file with YAML frontmatter persisted inside isolated data dir' },
    );
    expect(persistedMd.match(/^---$/gm)).toHaveLength(2);

    // 3. Add Note + Callout + temporary Math Widgets to BentoGrid, then remove the 3rd Widget via UI.
    const addWidgetButton = await client.findElement('.bento-add-control button');
    await client.click(addWidgetButton);

    const widget1 = await client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        return widgets.length === 1 ? widgets[0] : null;
      },
      { description: 'first BentoGrid Widget added' },
    );
    expect(widget1.coordinates.desktop).toEqual({
      row_start: 1,
      col_start: 1,
      row_span: 2,
      col_span: 4,
    });

    const typeSelect = await client.findElement('.bento-add-control select');
    await client.selectOptionByValue(typeSelect, 'callout');
    await client.click(addWidgetButton);

    const widget2 = await client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        return widgets.length === 2 ? widgets[1] : null;
      },
      { description: 'second BentoGrid Widget added' },
    );
    expect(widget2.widget_type).toBe('callout');
    expect(widget2.coordinates.desktop).toEqual({
      row_start: 1,
      col_start: 5,
      row_span: 2,
      col_span: 4,
    });

    await client.selectOptionByValue(typeSelect, 'math');
    await client.click(addWidgetButton);
    const widget3 = await client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        return widgets.length === 3 ? widgets[2] : null;
      },
      { description: 'third BentoGrid Widget added' },
    );
    await client.click(
      await client.findElement(`[data-widget-id="${widget3.id}"] button.widget-remove`),
    );
    await client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        return widgets.length === 2 ? true : null;
      },
      { description: 'removed third Widget pruned from AppState' },
    );

    await client.waitFor(
      async () => {
        const w1Body = await client.getText(
          await client.findElement(`[data-widget-id="${widget1.id}"] .note-content`),
        );
        const w2Body = await client.getText(
          await client.findElement(`[data-widget-id="${widget2.id}"] .callout-body`),
        );
        return w1Body.includes('Live Markdown Heading') &&
          w2Body.includes('Watch out for grid overlaps.')
          ? true
          : null;
      },
      { description: 'NoteWidget and CalloutWidget live rendering' },
    );

    // 4. Live pointer interactions: collision prevention, out-of-bounds clamping, move, and resize.
    const gridEl = await client.findElement('.bento-grid');
    const gridRect = await client.getViewportRect(gridEl);
    const cellW = gridRect.width / 12;
    const cellH = gridRect.height / 2;

    const w1DragTarget = await client.findElement(
      `[data-widget-id="${widget1.id}"] .widget-card-title`,
    );

    // Attempt dragging widget1 right onto widget2 (col 5): BentoGrid must prevent the overlap.
    await client.dragBy(w1DragTarget, Math.round(4 * cellW), 0);
    await new Promise((resolve) => setTimeout(resolve, 200));
    const afterOverlapAttempt = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
    expect(afterOverlapAttempt.find((w) => w.id === widget1.id)?.coordinates.desktop).toEqual({
      row_start: 1,
      col_start: 1,
      row_span: 2,
      col_span: 4,
    });

    // Drag widget1 down to row 3 and past max col_start (attempt col 11 inside viewport): clamps to col 9.
    await client.dragBy(w1DragTarget, Math.round(9.5 * cellW), Math.round(2 * cellH + 4));
    const movedW1Coords = await client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        const found = widgets.find((w) => w.id === widget1.id)?.coordinates.desktop;
        return found && found.row_start === 3 && found.col_start === 9 ? found : null;
      },
      { description: 'widget1 pointer move + column bounds clamping' },
    );
    expect(movedW1Coords).toEqual({
      row_start: 3,
      col_start: 9,
      row_span: 2,
      col_span: 4,
    });

    // Resize widget2 wider by +2 columns via live pointer drag on its resize handle.
    const gridRectAfterMove = await client.getViewportRect(gridEl);
    const cellWAfterMove = gridRectAfterMove.width / 12;
    const w2ResizeHandle = await client.findElement(
      `[data-widget-id="${widget2.id}"] .widget-resize-handle`,
    );
    await client.dragBy(w2ResizeHandle, Math.round(2 * cellWAfterMove), 0);

    const resizedW2Coords = await client.waitFor(
      async () => {
        const widgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
        const found = widgets.find((w) => w.id === widget2.id)?.coordinates.desktop;
        return found && found.col_span === 6 ? found : null;
      },
      { description: 'widget2 pointer resize persistence' },
    );
    expect(resizedW2Coords).toEqual({
      row_start: 1,
      col_start: 5,
      row_span: 2,
      col_span: 6,
    });

    // 5. Confirm authoritative Rust AppState rejects invalid bounds and overlapping placements.
    const invalidMutations: Array<[string, Record<string, unknown>, RegExp]> = [
      [
        'move_widget',
        {
          widget_id: widget1.id,
          breakpoint: 'desktop',
          coordinates: { row_start: 0, col_start: 1, row_span: 2, col_span: 4 },
        },
        /1-based/,
      ],
      [
        'resize_widget',
        {
          widget_id: widget2.id,
          breakpoint: 'desktop',
          coordinates: { row_start: 1, col_start: 5, row_span: 2, col_span: 9 },
        },
        /exceeds grid columns/,
      ],
      [
        'move_widget',
        {
          widget_id: widget1.id,
          breakpoint: 'desktop',
          coordinates: { row_start: 1, col_start: 5, row_span: 2, col_span: 4 },
        },
        /overlaps/,
      ],
    ];
    for (const [cmd, request, pattern] of invalidMutations) {
      await expect(tauriApp.invoke(cmd, { request })).rejects.toThrow(pattern);
    }

    // Verify real TauriBridge events emitted during live authoring match snake_case AppEvent contracts.
    const observedEvents = await tauriApp.getObservedBridgeEvents();
    const observedNames = new Set(observedEvents.map((e) => e.event));
    for (const expectedEvent of [
      'note_created',
      'note_updated',
      'widget_added',
      'widget_moved',
      'widget_resized',
      'widget_removed',
      'grid_layout_changed',
    ]) {
      expect(observedNames.has(expectedEvent)).toBe(true);
    }
    expect(
      observedEvents.every(
        (e) =>
          typeof e.payload === 'object' &&
          e.payload !== null &&
          (e.payload as { type?: string }).type === e.event,
      ),
    ).toBe(true);

    // Verify GridLayoutSidecar JSON on disk reflects the authoritative layout (without removed widget3).
    const sidecarPath = path.join(dataDir, 'grids', `${createdNoteId}.json`);
    const sidecar = await client.waitFor(
      async () => {
        if (!fs.existsSync(sidecarPath)) return null;
        const parsed = JSON.parse(fs.readFileSync(sidecarPath, 'utf8')) as GridLayoutSidecarPayload;
        const desktop = parsed.layouts.desktop ?? [];
        const savedW1 = desktop.find((w) => w.widget_id === widget1.id);
        const savedW2 = desktop.find((w) => w.widget_id === widget2.id);
        return desktop.length === 2 &&
          savedW1?.coordinates.col_start === 9 &&
          savedW1?.coordinates.row_start === 3 &&
          savedW2?.coordinates.col_span === 6
          ? parsed
          : null;
      },
      { description: 'GridLayoutSidecar JSON persisted to isolated grids dir' },
    );
    expect(sidecar.note_id).toBe(createdNoteId);
    expect(sidecar.schema_version).toBe(1);
    expect(await tauriApp.getRuntimeErrors()).toEqual([]);

    // 6. Terminate and relaunch the compiled Tauri binary against the exact same isolated dataDir.
    await tauriApp.relaunch();
    await tauriApp.waitForWorkspaceReady();
    const relaunchedClient = tauriApp.client;

    // Verify Note title, content, YAML frontmatter, and BentoGrid Widgets restore via TauriBridge.
    const relaunchedNotes = await tauriApp.invoke<NotePayload[]>('list_notes');
    expect(relaunchedNotes).toHaveLength(1);
    expect(relaunchedNotes[0].id).toBe(createdNoteId);
    expect(relaunchedNotes[0].title).toBe('Bento Workspace Note');
    expect(relaunchedNotes[0].frontmatter).toEqual({
      tags: ['rust', 'bento'],
      author: 'Hafez',
    });
    expect(relaunchedNotes[0].content).toContain('# Live Markdown Heading');

    const relaunchedWidgets = await tauriApp.invoke<WidgetPayload[]>('list_widgets');
    expect(relaunchedWidgets).toHaveLength(2);
    expect(relaunchedWidgets.every((w) => w.note_id === createdNoteId)).toBe(true);
    expect(relaunchedWidgets.some((w) => w.id === widget3.id)).toBe(false);
    expect(relaunchedWidgets.find((w) => w.id === widget1.id)?.coordinates.desktop).toEqual({
      row_start: 3,
      col_start: 9,
      row_span: 2,
      col_span: 4,
    });
    expect(relaunchedWidgets.find((w) => w.id === widget2.id)?.coordinates.desktop).toEqual({
      row_start: 1,
      col_start: 5,
      row_span: 2,
      col_span: 6,
    });

    // Verify restored DOM state across Sidebar, MarkdownEditor, MarkdownDocument preview, and BentoGrid.
    const restoredTitle = await relaunchedClient.getText(
      await relaunchedClient.waitFor(
        async () => relaunchedClient.findElement('.sidebar-note-item.active .sidebar-note-title'),
        { description: 'restored active sidebar note title' },
      ),
    );
    expect(restoredTitle).toBe('Bento Workspace Note');

    const restoredTextarea = await relaunchedClient.findElement('.editor-textarea');
    const restoredEditorValue = await relaunchedClient.getProperty<string>(
      restoredTextarea,
      'value',
    );
    expect(restoredEditorValue).toMatch(/^---\n/);
    expect(restoredEditorValue).toContain('title: Bento Workspace Note');
    expect(restoredEditorValue).toContain('author: Hafez');
    expect(restoredEditorValue).toContain('# Live Markdown Heading');
    expect(await relaunchedClient.getText(await relaunchedClient.findElement('.editor-badge'))).toBe(
      'Frontmatter present',
    );

    await relaunchedClient.waitFor(
      async () => {
        const heading = await relaunchedClient.getText(
          await relaunchedClient.findElement('.editor-preview h1'),
        );
        return heading === 'Live Markdown Heading' ? true : null;
      },
      { description: 'restored MarkdownDocument preview after relaunch' },
    );

    const widgetElements = await relaunchedClient.findElements('[data-widget-id]');
    expect(widgetElements).toHaveLength(2);

    const w1Element = await relaunchedClient.findElement(`[data-widget-id="${widget1.id}"]`);
    const w2Element = await relaunchedClient.findElement(`[data-widget-id="${widget2.id}"]`);
    const readGridPlacement = (elementId: string) =>
      relaunchedClient.executeScript<{
        colStart: string;
        colEnd: string;
        rowStart: string;
        rowEnd: string;
      }>(
        `
          const el = arguments[0];
          return {
            colStart: el.style.gridColumnStart,
            colEnd: el.style.gridColumnEnd,
            rowStart: el.style.gridRowStart,
            rowEnd: el.style.gridRowEnd,
          };
        `,
        [{ [ELEMENT_KEY]: elementId }],
      );

    expect(await readGridPlacement(w1Element)).toEqual({
      colStart: '9',
      colEnd: 'span 4',
      rowStart: '3',
      rowEnd: 'span 2',
    });
    expect(await readGridPlacement(w2Element)).toEqual({
      colStart: '5',
      colEnd: 'span 6',
      rowStart: '1',
      rowEnd: 'span 2',
    });

    expect(await tauriApp.getRuntimeErrors()).toEqual([]);
  });
});
