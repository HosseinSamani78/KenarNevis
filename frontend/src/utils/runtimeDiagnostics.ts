export type RuntimeErrorSource =
  | 'console.error'
  | 'window.error'
  | 'unhandledrejection'
  | 'tauri-bridge';

export interface RuntimeErrorRecord {
  source: RuntimeErrorSource;
  message: string;
  timestamp: string;
}

declare global {
  interface Window {
    __KENAR_NEVIS_RUNTIME_ERRORS__?: RuntimeErrorRecord[];
    __KENAR_NEVIS_DIAGNOSTICS_INSTALLED__?: boolean;
  }
}

function formatErrorValue(value: unknown): string {
  if (value instanceof Error) {
    return value.stack || value.message || value.name;
  }
  if (typeof value === 'string') {
    return value;
  }
  try {
    return JSON.stringify(value);
  } catch {
    return String(value);
  }
}

export function recordRuntimeError(source: RuntimeErrorSource, error: unknown): void {
  if (typeof window === 'undefined') return;
  if (!Array.isArray(window.__KENAR_NEVIS_RUNTIME_ERRORS__)) {
    window.__KENAR_NEVIS_RUNTIME_ERRORS__ = [];
  }
  window.__KENAR_NEVIS_RUNTIME_ERRORS__.push({
    source,
    message: formatErrorValue(error),
    timestamp: new Date().toISOString(),
  });
}

export function installRuntimeDiagnostics(): void {
  if (typeof window === 'undefined') return;
  if (!Array.isArray(window.__KENAR_NEVIS_RUNTIME_ERRORS__)) {
    window.__KENAR_NEVIS_RUNTIME_ERRORS__ = [];
  }
  if (window.__KENAR_NEVIS_DIAGNOSTICS_INSTALLED__) return;
  window.__KENAR_NEVIS_DIAGNOSTICS_INSTALLED__ = true;

  const originalConsoleError = console.error.bind(console);
  console.error = (...args: unknown[]) => {
    recordRuntimeError('console.error', args.map(formatErrorValue).join(' '));
    originalConsoleError(...args);
  };

  window.addEventListener('error', (event) => {
    recordRuntimeError('window.error', event.error ?? event.message);
  });

  window.addEventListener('unhandledrejection', (event) => {
    recordRuntimeError('unhandledrejection', event.reason);
  });
}
