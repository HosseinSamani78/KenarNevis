import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useI18n } from '../../i18n/useI18n';
import './CommandPalette.css';

export interface PaletteItem {
  id: string;
  label: string;
  shortcut?: string;
  hint?: string;
  onSelect: () => void;
}

interface CommandPaletteProps {
  isOpen: boolean;
  onClose: () => void;
  items: PaletteItem[];
}

function CommandPaletteDialog({
  onClose,
  items,
}: Omit<CommandPaletteProps, 'isOpen'>) {
  const { t } = useI18n();
  const [query, setQuery] = useState('');
  const [highlighted, setHighlighted] = useState(0);
  const inputRef = useRef<HTMLInputElement>(null);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return items;
    return items.filter(
      (item) =>
        item.label.toLowerCase().includes(q) ||
        item.hint?.toLowerCase().includes(q),
    );
  }, [items, query]);

  const activeIndex = Math.min(highlighted, Math.max(filtered.length - 1, 0));

  useEffect(() => {
    inputRef.current?.focus();
  }, []);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        onClose();
        return;
      }
      if (e.key === 'Enter') {
        e.preventDefault();
        const active = filtered[activeIndex];
        if (active) active.onSelect();
        return;
      }
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        setHighlighted((prev) =>
          Math.min(prev + 1, Math.max(filtered.length - 1, 0)),
        );
        return;
      }
      if (e.key === 'ArrowUp') {
        e.preventDefault();
        setHighlighted((prev) => Math.max(prev - 1, 0));
      }
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [filtered, activeIndex, onClose]);

  const handleInputChange = useCallback(
    (e: React.ChangeEvent<HTMLInputElement>) => {
      setQuery(e.target.value);
      setHighlighted(0);
    },
    [],
  );

  const handleBackdropClick = useCallback(
    (e: React.MouseEvent<HTMLDivElement>) => {
      if (e.target === e.currentTarget) onClose();
    },
    [onClose],
  );

  return (
    <div
      className="palette-backdrop"
      onClick={handleBackdropClick}
      role="presentation"
    >
      <div
        className="palette"
        role="dialog"
        aria-modal="true"
        aria-labelledby="palette-title"
      >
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
            aria-label={t('palette-search')}
          />
        </div>
        <ul className="palette-list" role="listbox" aria-label={t('palette-title')}>
          {filtered.length === 0 ? (
            <li role="option" aria-selected="false" aria-disabled="true" className="palette-empty">
              {t('palette-no-results')}
            </li>
          ) : (
            filtered.map((item, index) => {
              const isActive = index === activeIndex;
              return (
                <li
                  key={item.id}
                  role="option"
                  aria-selected={isActive}
                  id={`palette-option-${index}`}
                  className={`palette-item ${isActive ? 'active' : ''}`}
                  onClick={() => item.onSelect()}
                  onMouseEnter={() => setHighlighted(index)}
                >
                  <span className="palette-label">{item.label}</span>
                  {item.hint && <span className="palette-hint">{item.hint}</span>}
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

/**
 * Command palette (Cmd+K).
 * - Search filters items.
 * - ArrowUp/ArrowDown navigate; Enter selects; Esc closes.
 */
export default function CommandPalette({
  isOpen,
  onClose,
  items,
}: CommandPaletteProps) {
  if (!isOpen) return null;
  return <CommandPaletteDialog onClose={onClose} items={items} />;
}
