import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { checkSourceContent, parseGlossaryAvoidRules } from './check-glossary.mjs';

describe('parseGlossaryAvoidRules', () => {
  it('extracts canonical terms and their _Avoid_ token lists from GLOSSARY.md markdown', () => {
    const sample = `# KenarNevis

## Language

**Note**:
A single markdown document.
_Avoid_: Document, entry, page, memo

**TauriBridge**:
The command/event layer.
_Avoid_: IPC, Commands, BackendAPI, RustBridge
`;

    assert.deepEqual(parseGlossaryAvoidRules(sample), [
      { term: 'Note', avoid: ['Document', 'entry', 'page', 'memo'] },
      { term: 'TauriBridge', avoid: ['IPC', 'Commands', 'BackendAPI', 'RustBridge'] },
    ]);
  });
});

describe('checkSourceContent', () => {
  const rules = parseGlossaryAvoidRules(`
**Note**:
_Avoid_: Document, entry, page, memo

**BentoGrid**:
_Avoid_: Dashboard, canvas, board, layout

**Widget**:
_Avoid_: Tile, card, block, panel, component

**MarkdownDocument**:
_Avoid_: ParsedMarkdown, MarkdownAST, RenderedNote

**PersianLocalization**:
_Avoid_: I18n, FALocalization, PersianStrings

**PersistenceLayer**:
_Avoid_: Storage, Database, FileStore, Repo

**TauriBridge**:
_Avoid_: IPC, Commands, BackendAPI, RustBridge

**GridCoordinates**:
_Avoid_: Position, LayoutRect, GridPosition
`);

  it('flags avoided domain synonyms in comments, strings, and identifiers', () => {
    const source = [
      "// Rapidly fire updates before the first IPC round-trip finishes.",
      "export interface DashboardViewProps {",
      "  tiles: NoteTile[];",
      "  parsed_markdown: string;",
      "}",
      "const api = new BackendAPI();",
    ].join('\n');

    const violations = checkSourceContent(source, 'frontend/src/Example.tsx', rules);
    assert.deepEqual(
      violations.map((v) => ({ line: v.line, token: v.token, canonical: v.canonical })),
      [
        { line: 1, token: 'IPC', canonical: 'TauriBridge' },
        { line: 2, token: 'Dashboard', canonical: 'BentoGrid' },
        { line: 3, token: 'Tile', canonical: 'Widget' },
        { line: 4, token: 'ParsedMarkdown', canonical: 'MarkdownDocument' },
        { line: 6, token: 'BackendAPI', canonical: 'TauriBridge' },
      ],
    );
  });

  it('avoids false positives on DOM, stdlib, canonical types, and context-dependent UI words', () => {
    const source = [
      "import type { GridLayout } from '../types/ipc';",
      "import { I18nProvider } from './i18n/context';",
      "const memoized = useMemo(() => document.documentElement.dir, []);",
      "const pos = { position: null, localStorageKey: 'k' };",
      "// ===== Note Commands =====",
      "const entry = widgets_lock.entry(id);",
      "const repo_root = path.join(dir, 'repo_root');",
      "<section className=\"settings-panel widget-card\">block component</section>",
    ].join('\n');

    const violations = checkSourceContent(source, 'frontend/src/Clean.tsx', rules);
    assert.deepEqual(violations, []);
  });

  it('respects inline and standalone previous-line glossary-ignore suppressions with a reason', () => {
    const source = [
      "const raw = getIPC(); // glossary-ignore: testing raw Tauri API",
      "const nextLineStillChecked = new BackendAPI();",
      "// glossary-ignore: external library type name",
      "type ExternalDashboard = Record<string, unknown>;",
      "// glossary-ignore",
      "const canvas = getLayout();",
    ].join('\n');

    const violations = checkSourceContent(source, 'frontend/src/Suppressed.tsx', rules);
    assert.deepEqual(
      violations.map((v) => ({ line: v.line, token: v.token })),
      [
        { line: 2, token: 'BackendAPI' },
        { line: 6, token: 'canvas' },
      ],
    );
  });
});

