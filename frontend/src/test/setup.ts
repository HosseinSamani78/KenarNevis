import '@testing-library/jest-dom/vitest';
import { vi } from 'vitest';
import { getTauriBridgeMock } from './tauriBridgeMock';

vi.mock('@tauri-apps/api/core', () => ({
  invoke: <T,>(cmd: string, args?: Record<string, unknown>) =>
    getTauriBridgeMock().invoke<T>(cmd, args),
}));

vi.mock('@tauri-apps/api/event', () => ({
  listen: (event: string, handler: (event: { event: string; payload: unknown }) => void) =>
    getTauriBridgeMock().listen(event, handler),
}));
