import { useCallback, useEffect, useMemo, useState } from 'react';
import Sidebar from './Sidebar';
import CommandPalette, { type PaletteItem } from './CommandPalette';
import Modal from './Modal';
import FontSettingsPanel from '../font/FontSettingsPanel';
import SettingsPanel from '../settings/SettingsPanel';
import { useI18n } from '../../i18n/useI18n';
import { getNote } from '../../api/tauri';
import type { FontSettings, Note } from '../../types/ipc';
import './AppShell.css';

/**
 * App shell: collapsible sidebar (notes, tags, search), main content area,
 * settings/font-picker/note-metadata modals, and the Cmd+K command palette.
 * Layout uses CSS logical properties so RTL mirroring is automatic when
 * document.documentElement.dir flips.
 */
interface AppShellProps {
  children: React.ReactNode;
  notes?: Note[];
  selectedNoteId?: string | null;
  selectedNote?: Note | null;
  onSelectNote?: (noteId: string) => void;
  onNewNote?: () => void;
  globalFontSettings?: FontSettings;
  onGlobalFontSaved?: (settings: FontSettings) => void;
  onNoteFontSaved?: (note: Note) => void;
}

function FormattedTimestamp({ isoDate }: { isoDate: string }) {
  const { formatDate, settings } = useI18n();
  const cacheKey = `${isoDate}|${settings.locale}|${settings.numeral_system}|${settings.calendar_system}`;
  const [resolved, setResolved] = useState<{ key: string; value: string } | null>(null);

  useEffect(() => {
    let active = true;
    const ms = Date.parse(isoDate);
    if (Number.isNaN(ms)) return;
    formatDate(Math.floor(ms / 1000), 'short').then((formatted) => {
      if (active) setResolved({ key: cacheKey, value: formatted });
    });
    return () => {
      active = false;
    };
  }, [isoDate, formatDate, cacheKey]);

  const display = resolved?.key === cacheKey ? resolved.value : isoDate;
  return <>{display}</>;
}

export default function AppShell({
  children,
  notes,
  selectedNoteId: selectedNoteIdProp,
  selectedNote: selectedNoteProp,
  onSelectNote,
  onNewNote,
  globalFontSettings,
  onGlobalFontSaved,
  onNoteFontSaved,
}: AppShellProps) {
  const { t } = useI18n();
  const [sidebarOpen, setSidebarOpen] = useState(true);
  const [paletteOpen, setPaletteOpen] = useState(false);
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [fontPickerOpen, setFontPickerOpen] = useState(false);
  const [noteMetaOpen, setNoteMetaOpen] = useState(false);
  const [uncontrolledNoteId, setUncontrolledNoteId] = useState<string | null>(null);
  const [uncontrolledNote, setUncontrolledNote] = useState<Note | null>(null);

  const selectedNoteId =
    selectedNoteIdProp !== undefined ? selectedNoteIdProp : uncontrolledNoteId;
  const selectedNote =
    selectedNoteProp !== undefined ? selectedNoteProp : uncontrolledNote;

  const handleNoteSelect = useCallback(
    async (id: string) => {
      if (id === '__new__') {
        if (onNewNote) {
          onNewNote();
          return;
        }
        setUncontrolledNoteId(null);
        setUncontrolledNote(null);
        return;
      }
      if (onSelectNote) {
        onSelectNote(id);
        return;
      }
      setUncontrolledNoteId(id);
      try {
        const note = await getNote(id);
        setUncontrolledNote(note ?? null);
      } catch (err) {
        console.error('Failed to load note:', err);
        setUncontrolledNote(null);
      }
    },
    [onNewNote, onSelectNote],
  );

  const handleNewNote = useCallback(() => {
    if (onNewNote) {
      onNewNote();
    } else {
      setUncontrolledNoteId(null);
      setUncontrolledNote(null);
    }
  }, [onNewNote]);

  const paletteItems = useMemo<PaletteItem[]>(() => {
    const base: PaletteItem[] = [
      {
        id: 'new-note',
        label: t('palette-new-note'),
        hint: t('shell-notes'),
        shortcut: t('palette-shortcut-new-note'),
        onSelect: () => {
          setPaletteOpen(false);
          handleNewNote();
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

    if (notes && notes.length > 0) {
      for (const note of notes) {
        base.push({
          id: `note-${note.id}`,
          label: note.title || t('shell-untitled'),
          hint: t('palette-open-note'),
          onSelect: () => {
            setPaletteOpen(false);
            handleNoteSelect(note.id);
          },
        });
      }
    }

    return base;
  }, [t, notes, handleNewNote, handleNoteSelect]);

  // Global Cmd+K / Ctrl+K to open the command palette.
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
          onClick={() => setSidebarOpen((prev) => !prev)}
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
          onToggle={() => setSidebarOpen((prev) => !prev)}
          onNoteSelect={handleNoteSelect}
          onNewNote={handleNewNote}
          selectedNoteId={selectedNoteId}
          notes={notes}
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
                <strong>{t('note-created')}:</strong>{' '}
                <FormattedTimestamp isoDate={selectedNote.created_at} />
              </p>
              <p>
                <strong>{t('note-updated')}:</strong>{' '}
                <FormattedTimestamp isoDate={selectedNote.updated_at} />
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
        <SettingsPanel
          activeNote={selectedNote}
          globalFontSettings={globalFontSettings}
          onGlobalFontSaved={onGlobalFontSaved}
          onNoteFontSaved={onNoteFontSaved}
        />
      </Modal>

      <Modal
        isOpen={fontPickerOpen}
        onClose={() => setFontPickerOpen(false)}
        titleKey="modal-font-picker"
      >
        <FontSettingsPanel
          activeNote={selectedNote}
          globalFontSettings={globalFontSettings}
          onGlobalFontSaved={onGlobalFontSaved}
          onNoteFontSaved={onNoteFontSaved}
        />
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
              {selectedNote.content.slice(0, 120)}
              {selectedNote.content.length > 120 ? '…' : ''}
            </p>
            <p>
              <strong>{t('note-created')}:</strong>{' '}
              <FormattedTimestamp isoDate={selectedNote.created_at} />
            </p>
            <p>
              <strong>{t('note-updated')}:</strong>{' '}
              <FormattedTimestamp isoDate={selectedNote.updated_at} />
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
