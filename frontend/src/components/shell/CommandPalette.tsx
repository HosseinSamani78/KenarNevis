import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useI18n } from '../../i18n/context';
import './CommandPalette.css';

type PaletteItem = {
  id: string;
  label: string;
  shortcut?: string;
  hint?: string;
  onSelect: () => void;
};

interface CommandPaletteProps {
  isOpen: boolean;
  onClose: () => void;
  items: PaletteItem[];
}

/**
 * Command palette (Cmd+K).
 * - Search filters items.
 * - ArrowUp/ArrowDown navigate; Enter selects; Esc closes.
 * - First item auto-focused on open.
 */
export default function CommandPalette({
  isOpen,
  onClose,
  items,
}: CommandPaletteProps) {
  const { t } = useI18n();
  const [query, setQuery] = useState('');
  const [highlighted, setHighlighted] = useState(0);
  const listRef = useRef<HTMLUListElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);

  const filtered = useMemo(() => {
    const q = query.toLowerCase();
    return items.filter(
      item =>
        item.label.toLowerCase().includes(q) ||
        item.hint?.toLowerCase().includes(q),
    );
  }, [items, query]);

  // Global keyboard handling while open (arrows/enter/escape).
  useEffect(() => {
    if (!isOpen) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        onClose();
        return;
      }
      if (e.key === 'Enter') {
        e.preventDefault();
        const active = filtered[highlighted];
        if (active) active.onSelect();
        return;
      }
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        setHighlighted(prev =>
          Math.min(prev + 1, Math.max(filtered.length - 1, 0)),
        );
        return;
      }
      if (e.key === 'ArrowUp') {
        e.preventDefault();
        setHighlighted(prev => Math.max(prev - 1, 0));
        return;
      }
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [isOpen, filtered, highlighted, onClose]);

  // On open, reset query/highlight and focus input.
  useEffect(() => {
    if (!isOpen) return;
    if (query !== '') setQuery('');
    if (highlighted !== 0) setHighlighted(0);
    inputRef.current?.focus();
  }, [isOpen, query, highlighted]);

  const handleInputChange = useCallback(
    (e: React.ChangeEvent<HTMLInputElement>) => {
      setQuery(e.target.value);
      setHighlighted(0);
    },
    [],
  );

  const handleItemSelect = useCallback(
    (item: PaletteItem) => {
      setHighlighted(0);
      item.onSelect();
    },
    [],
  );

  if (!isOpen) return null;

  return (
    <div className="palette-backdrop" onClick={onClose} role="presentation" aria-hidden="true">
      <div className="palette" role="dialog" aria-modal="true" aria-label={t('palette-title')} aria-labelledby="palette-title">
        <h2 id="palette-title" className="palette-title">
          {t('palette-title')}
        </h2>
        <div className="palette-search">
          <input
            ref={inputRef}
            type="search"
            className="palette-search-input"
            placeholder={t('palette-search')}
            value={query}
            onChange={handleInputChange}
            autoFocus
            aria-label={t('palette-search')}
          />
        </div>
        <ul ref={listRef} className="palette-list" role="listbox" aria-label={t('palette-title')}>
          {filtered.length === 0 ? (
            <li role="option" aria-disabled="true" className="palette-empty">
              {t('palette-no-results')}
            </li>
          ) : (
            filtered.map((item, index) => {
              const isActive = index === highlighted;
              return (
                <li
                  key={item.id}
                  role="option"
                  aria-selected={isActive}
                  id={`palette-option-${index}`}
                  className={`palette-item ${isActive ? 'active' : ''}`}
                  onClick={() => handleItemSelect(item)}
                  onMouseEnter={() => setHighlighted(index)}
                >
                  <span className="palette-label">{item.label}</span>
                  {item.hint && (
                    <span className="palette-hint">{item.hint}</span>
                  )}
                  {item.shortcut && (
                    <span className="palette-shortcut">{item.shortcut}</span>
                  )}
                </li>
              );
            })
          )}
        </ul>
        <p className="palette-hint-footer">{t('palette-nav')}</p>
      </div>
    </div>
  );
}
