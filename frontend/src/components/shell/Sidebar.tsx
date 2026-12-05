import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { listNotes } from '../../api/tauri';
import type { Note } from '../../types/ipc';
import { useI18n } from '../../i18n/useI18n';
import './Sidebar.css';

interface SidebarProps {
  isOpen: boolean;
  onToggle: () => void;
  onNoteSelect: (noteId: string) => void;
  onNewNote?: () => void;
  selectedNoteId: string | null;
  notes?: Note[];
}

function getNoteTags(note: Note): string[] {
  const raw = note.frontmatter?.tags;
  if (Array.isArray(raw)) {
    return raw.map((tag) => String(tag).trim()).filter(Boolean);
  }
  if (typeof raw === 'string' && raw.trim()) {
    return raw
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean);
  }
  return [];
}

export default function Sidebar({
  isOpen,
  onToggle,
  onNoteSelect,
  onNewNote,
  selectedNoteId,
  notes: notesProp,
}: SidebarProps) {
  const { t } = useI18n();
  const [localNotes, setLocalNotes] = useState<Note[]>([]);
  const [query, setQuery] = useState('');
  const [selectedTag, setSelectedTag] = useState<string | null>(null);
  const [tagsOpen, setTagsOpen] = useState(false);
  const searchRef = useRef<HTMLInputElement>(null);
  const prevOpenRef = useRef(isOpen);

  useEffect(() => {
    if (notesProp !== undefined) return;
    listNotes()
      .then(setLocalNotes)
      .catch((err) => console.error('Failed to list notes:', err));
  }, [notesProp]);

  const notes = notesProp ?? localNotes;

  const filteredNotes = useMemo(() => {
    const q = query.trim().toLowerCase();
    return notes.filter((n) => {
      const tags = getNoteTags(n);
      if (selectedTag && !tags.includes(selectedTag)) {
        return false;
      }
      if (!q) return true;
      return (
        n.title.toLowerCase().includes(q) ||
        n.content.toLowerCase().includes(q) ||
        tags.some((tag) => tag.toLowerCase().includes(q))
      );
    });
  }, [notes, query, selectedTag]);

  const allTags = useMemo(() => {
    const tags = new Set<string>();
    for (const n of notes) {
      for (const tag of getNoteTags(n)) {
        tags.add(tag);
      }
    }
    return [...tags].sort();
  }, [notes]);

  const handleNoteSelect = useCallback(
    (id: string) => {
      onNoteSelect(id);
    },
    [onNoteSelect],
  );

  // Focus search input when sidebar expands from collapsed state.
  useEffect(() => {
    if (isOpen && !prevOpenRef.current && searchRef.current) {
      searchRef.current.focus();
    }
    prevOpenRef.current = isOpen;
  }, [isOpen]);

  if (!isOpen) {
    return (
      <aside className="sidebar sidebar-collapsed" aria-label={t('shell-sidebar')}>
        <button
          type="button"
          className="sidebar-toggle"
          onClick={onToggle}
          aria-label={t('shell-toggle-sidebar')}
          aria-expanded="false"
        >
          <span className="toggle-icon">☰</span>
        </button>
      </aside>
    );
  }

  return (
    <aside className="sidebar sidebar-expanded" aria-label={t('shell-sidebar')}>
      <div className="sidebar-header">
        <button
          type="button"
          className="sidebar-toggle"
          onClick={onToggle}
          aria-label={t('shell-toggle-sidebar')}
          aria-expanded="true"
        >
          <span className="toggle-icon">✕</span>
        </button>
        <h2 className="sidebar-title">{t('shell-notes')}</h2>
        <button
          type="button"
          className="sidebar-new"
          onClick={() => (onNewNote ? onNewNote() : onNoteSelect('__new__'))}
          title={t('shell-new-note')}
          aria-label={t('shell-new-note')}
        >
          + {t('shell-new-note')}
        </button>
      </div>

      <div className="sidebar-search">
        <input
          ref={searchRef}
          type="search"
          className="sidebar-search-input"
          placeholder={t('shell-search-notes')}
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          aria-label={t('shell-search-notes')}
        />
      </div>

      <section className="sidebar-section">
        <h3 className="sidebar-section-title">{t('shell-tags')}</h3>
        <button
          type="button"
          className={`sidebar-tag-section-toggle ${tagsOpen ? 'open' : ''}`}
          onClick={() => setTagsOpen(!tagsOpen)}
          aria-expanded={tagsOpen}
          aria-controls="sidebar-tags"
        >
          {t('shell-tags')}
        </button>
        <ul
          id="sidebar-tags"
          className={`sidebar-tag-list ${tagsOpen ? 'open' : ''}`}
          role="list"
        >
          {allTags.map((tag) => {
            const active = selectedTag === tag;
            return (
              <li key={tag}>
                <button
                  type="button"
                  className="sidebar-tag"
                  onClick={() => setSelectedTag(active ? null : tag)}
                  aria-pressed={active}
                >
                  #{tag}
                </button>
              </li>
            );
          })}
        </ul>
      </section>

      <nav className="sidebar-note-list" role="listbox" aria-label={t('shell-notes')}>
        {filteredNotes.length === 0 ? (
          <div className="sidebar-empty">
            <p>{query || selectedTag ? t('shell-no-notes') : t('shell-create-first')}</p>
          </div>
        ) : (
          filteredNotes.map((note) => (
            <button
              key={note.id}
              type="button"
              className={`sidebar-note-item ${
                selectedNoteId === note.id ? 'active' : ''
              }`}
              onClick={() => handleNoteSelect(note.id)}
              aria-selected={selectedNoteId === note.id}
            >
              <span className="sidebar-note-title">
                {note.title || t('shell-untitled')}
              </span>
            </button>
          ))
        )}
      </nav>
    </aside>
  );
}
