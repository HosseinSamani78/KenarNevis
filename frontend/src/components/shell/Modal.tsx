import { useCallback, useEffect, useId, useRef } from 'react';
import { useI18n } from '../../i18n/useI18n';
import './Modal.css';

interface ModalProps {
  isOpen: boolean;
  onClose: () => void;
  titleKey?: string;
  children: React.ReactNode;
}

/**
 * Accessible modal dialog.
 * - Esc closes; click on backdrop closes.
 * - Focus moves into the modal on open.
 * - `aria-modal`, role="dialog", aria-labelledby.
 */
export default function Modal({
  isOpen,
  onClose,
  titleKey,
  children,
}: ModalProps) {
  const { t } = useI18n();
  const modalRef = useRef<HTMLDivElement>(null);
  const titleId = useId();

  const handleKeyDown = useCallback(
    (e: React.KeyboardEvent<HTMLDivElement>) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onClose();
      }
    },
    [onClose],
  );

  const handleBackdropClick = useCallback(
    (e: React.MouseEvent<HTMLDivElement>) => {
      if (e.target === e.currentTarget) onClose();
    },
    [onClose],
  );

  // Focus the modal container on open so keyboard/screen-reader navigation starts inside.
  useEffect(() => {
    if (!isOpen || !modalRef.current) return;
    modalRef.current.focus();
  }, [isOpen]);

  if (!isOpen) return null;

  return (
    <div
      className="modal-backdrop"
      onClick={handleBackdropClick}
      onKeyDown={handleKeyDown}
      role="presentation"
    >
      <div
        ref={modalRef}
        className="modal"
        tabIndex={-1}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleKey ? titleId : undefined}
      >
        {titleKey && (
          <h2 id={titleId} className="modal-title">
            {t(titleKey)}
          </h2>
        )}
        <button
          type="button"
          className="modal-close"
          onClick={onClose}
          aria-label={t('modal-close')}
        >
          ×
        </button>
        <div className="modal-body">{children}</div>
      </div>
    </div>
  );
}
