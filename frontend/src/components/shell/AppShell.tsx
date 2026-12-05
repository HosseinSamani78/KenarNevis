import { useCallback, useEffect, useState } from 'react';
import Sidebar from './Sidebar';
import CommandPalette from './CommandPalette';
import Modal from './Modal';
import FontSettingsPanel from '../font/FontSettingsPanel';
import { useI18n } from '../../i18n/context';
import { getNote } from '../../api/tauri';
import type { Note } from '../../types/ipc';
import './AppShell.css';

/**
 * App shell: collapsible sidebar (notes, tags, search), main content area,
 * settings/font-picker/note-metadata modals, and the Cmd+K command palette.
 * Layout uses CSS logical properties so RTL mirroring is automatic when
 * document.documentElement.dir flips.
 */
interface AppShellProps {
  children: React.ReactNode;
}

export default function AppShell({ children }: AppShellProps) {
  const { t } = useI18n();
  const [sidebarOpen, setSidebarOpen] = useState(true);
  const [paletteOpen, setPaletteOpen] = useState(false);
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [fontPickerOpen, setFontPickerOpen] = useState(false);
  const [noteMetaOpen, setNoteMetaOpen] = useState(false);
  const [selectedNoteId, setSelectedNoteId] = useState<string | null>(null);
  const [selectedNote, setSelectedNote] = useState<Note | null>(null);

  const handleNoteSelect = useCallback(
    async (id: string) => {
      if (id === '__new__') {
        setSelectedNoteId(null);
        setSelectedNote(null);
        return;
      }
      setSelectedNoteId(id);
      try {
        const note = await getNote(id);
        setSelectedNote(note ?? null);
      } catch (err) {
        console.error('Failed to load note:', err);
        setSelectedNote(null);
      }
    },
    [],
  );

  const paletteItems = [
    {
      id: 'new-note',
      label: t('palette-new-note'),
      hint: t('shell-notes'),
      shortcut: t('palette-shortcut-new-note'),
      onSelect: () => {
        setSelectedNoteId(null);
        setSelectedNote(null);
        setPaletteOpen(false);
      },
    },
    {
      id: 'settings',
      label: t('palette-settings'),
      hint: t('modal-settings'),
      shortcut: t('palette-shortcut-settings'),
      onSelect: () => {
        setPaletteOpen(false);
        setSettingsOpen(true);
      },
    },
    {
      id: 'font-picker',
      label: t('palette-font-picker'),
      hint: t('modal-font-picker'),
      shortcut: t('palette-shortcut-font-picker'),
      onSelect: () => {
        setPaletteOpen(false);
        setFontPickerOpen(true);
      },
    },
    {
      id: 'note-metadata',
      label: t('palette-note-metadata'),
      hint: t('modal-note-metadata'),
      shortcut: t('palette-shortcut-note-metadata'),
      onSelect: () => {
        setPaletteOpen(false);
        setNoteMetaOpen(true);
      },
    },
  ];

  // Global Cmd+K to open the command palette.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        setPaletteOpen(true);
      }
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, []);

  return (
    <div className="app-shell">
      <header className="app-shell-header">
        <button
          type="button"
          className="app-shell-menu"
          onClick={() => setSidebarOpen(prev => !prev)}
          aria-label={t('shell-toggle-sidebar')}
          aria-expanded={sidebarOpen}
          aria-controls="app-shell-sidebar"
        >
          ☰
        </button>
        <h1 className="app-shell-title">{t('app-title')}</h1>
        <div className="app-shell-actions">
          <button
            type="button"
            className="app-shell-palette"
            onClick={() => setPaletteOpen(true)}
            title={t('shell-command-palette')}
            aria-label={t('shell-command-palette')}
          >
            ⌘K
          </button>
          <button
            type="button"
            className="app-shell-settings"
            onClick={() => setSettingsOpen(true)}
            title={t('modal-settings')}
            aria-label={t('modal-settings')}
          >
            {t('settings-title')}
          </button>
        </div>
      </header>

      <aside
        id="app-shell-sidebar"
        className="app-shell-sidebar"
        aria-label={t('shell-sidebar')}
      >
        <Sidebar
          isOpen={sidebarOpen}
          onToggle={() => setSidebarOpen(prev => !prev)}
          onNoteSelect={handleNoteSelect}
          selectedNoteId={selectedNoteId}
        />
      </aside>

      <main className="app-shell-main">
        <section className="app-shell-workspace">
          {children}
          {selectedNote && (
            <aside className="note-meta">
              <h3>{t('modal-note-metadata')}</h3>
              <p>
                <strong>{t('note-title')}:</strong>{' '}
                {selectedNote.title || t('shell-untitled')}
              </p>
              <p>
                <strong>{t('note-created')}:</strong> {selectedNote.created_at}
              </p>
              <p>
                <strong>{t('note-updated')}:</strong> {selectedNote.updated_at}
              </p>
            </aside>
          )}
        </section>
      </main>

      <Modal
        isOpen={settingsOpen}
        onClose={() => setSettingsOpen(false)}
        titleKey="modal-settings"
      >
        <FontSettingsPanel />
      </Modal>

      <Modal
        isOpen={fontPickerOpen}
        onClose={() => setFontPickerOpen(false)}
        titleKey="modal-font-picker"
      >
        <p>{t('settings-font-coming-soon')}</p>
      </Modal>

      <Modal
        isOpen={noteMetaOpen}
        onClose={() => setNoteMetaOpen(false)}
        titleKey="modal-note-metadata"
      >
        {selectedNote ? (
          <>
            <p>
              <strong>{t('note-title')}:</strong>{' '}
              {selectedNote.title || t('shell-untitled')}
            </p>
            <p>
              <strong>{t('note-content')}:</strong>{' '}
              {selectedNote.content.slice(0, 120)}{selectedNote.content.length > 120 ? '…' : ''}
            </p>
            <p>
              <strong>{t('note-created')}:</strong> {selectedNote.created_at}
            </p>
            <p>
              <strong>{t('note-updated')}:</strong> {selectedNote.updated_at}
            </p>
          </>
        ) : (
          <p>{t('shell-no-notes')}</p>
        )}
      </Modal>

      <CommandPalette
        isOpen={paletteOpen}
        onClose={() => setPaletteOpen(false)}
        items={paletteItems}
      />
    </div>
  );
}
