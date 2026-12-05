import fs from 'node:fs';
import path from 'node:path';
import { expect, test } from './tauriHarness';

test.describe('KenarNevis Tauri E2E launch and TauriBridge smoke suite', () => {
  test('launches cleanly, hydrates workspace via TauriBridge, isolates data dir, and relaunches', async ({
    tauriApp,
  }) => {
    await tauriApp.waitForWorkspaceReady();

    const { client, dataDir } = tauriApp;
    expect(await client.getTitle()).toBe('KenarNevis');

    // Verify real TauriBridge IPC + authoritative Rust AppState round-trip.
    const settings = await tauriApp.invoke<{
      schema_version: number;
      locale_settings: { locale: string };
    }>('get_settings');
    const initialNotes = await tauriApp.invoke<Array<{ id: string }>>('list_notes');

    expect(settings.schema_version).toBe(1);
    expect(settings.locale_settings.locale).toBe('en');
    expect(initialNotes).toEqual([]);

    // Logs must stay inside the isolated temp directory.
    expect(fs.existsSync(path.join(dataDir, 'logs', 'kenar-nevis.log'))).toBe(true);

    // Create a note through the live UI and confirm persistence stays inside the isolated temp dir.
    const newNoteButton = await client.findElement('button.note-view-new');
    await client.click(newNoteButton);

    const createdNoteId = await client.waitFor(
      async () => {
        const notes = await tauriApp.invoke<Array<{ id: string }>>('list_notes');
        return notes.length === 1 ? notes[0].id : null;
      },
      { description: 'created Note persistence via TauriBridge' },
    );

    expect(fs.existsSync(path.join(dataDir, 'notes', `${createdNoteId}.md`))).toBe(true);
    expect(await tauriApp.getRuntimeErrors()).toEqual([]);

    // Relaunch the compiled binary against the exact same isolated temporary data directory.
    await tauriApp.relaunch();
    await tauriApp.waitForWorkspaceReady();

    const relaunchedNotes = await tauriApp.invoke<Array<{ id: string }>>('list_notes');
    expect(relaunchedNotes).toHaveLength(1);
    expect(relaunchedNotes[0].id).toBe(createdNoteId);

    const sidebarNoteItem = await tauriApp.client.waitFor(
      async () => tauriApp.client.findElement('[role="listbox"] .sidebar-note-item.active'),
      { description: 'hydrated active sidebar note item after relaunch' },
    );
    expect(await tauriApp.client.isDisplayed(sidebarNoteItem)).toBe(true);
    expect(await tauriApp.getRuntimeErrors()).toEqual([]);
  });

  test('starts subsequent tests in a fresh isolated workspace with zero persisted notes', async ({
    tauriApp,
  }) => {
    await tauriApp.waitForWorkspaceReady();

    const notes = await tauriApp.invoke<Array<{ id: string }>>('list_notes');
    expect(notes).toEqual([]);

    const emptyState = await tauriApp.client.findElement('.note-view.empty');
    expect(await tauriApp.client.isDisplayed(emptyState)).toBe(true);
    expect(await tauriApp.getRuntimeErrors()).toEqual([]);
  });
});
