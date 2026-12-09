import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, it } from 'node:test';
import {
  checkSourceContent,
  collectSourceFiles,
  parseGlossaryAvoidRules,
} from './check-glossary.mjs';

describe('parseGlossaryAvoidRules', () => {
  it('extracts canonical terms and their _Avoid_ token lists from GLOSSARY.md markdown', () => {
    const sample = `# KenarNevis

## Language

**NoteBlock**:
A single Markdown note placed within a BentoGrid.
_Avoid_: Widget, Memo, StickyNote

**CoreBridge**:
The typed FFI seam.
_Avoid_: TauriBridge, BackendAPI, IPC
`;

    assert.deepEqual(parseGlossaryAvoidRules(sample), [
      { term: 'NoteBlock', avoid: ['Widget', 'Memo', 'StickyNote'] },
      { term: 'CoreBridge', avoid: ['TauriBridge', 'BackendAPI', 'IPC'] },
    ]);
  });
});

describe('checkSourceContent', () => {
  const rules = parseGlossaryAvoidRules(`
**Vault**:
_Avoid_: FileStore, Database, NoteRepo

**NoteBlock**:
_Avoid_: Widget, Memo, StickyNote

**BentoGrid**:
_Avoid_: Dashboard, Canvas, MosaicBoard

**BlockEditMode**:
_Avoid_: PreviewPane, SplitEditor

**FontPairing**:
_Avoid_: FontStack, TypographyConfig

**CoreBridge**:
_Avoid_: TauriBridge, BackendAPI, IPC
`);

  it('flags avoided domain synonyms in Rust and Swift identifiers and comments', () => {
    const source = [
      '// Rapidly fire updates across IPC.',
      'struct DashboardView {',
      '    let items: [NoteWidget]',
      '    let editor: SplitEditorState',
      '}',
      'let bridge = TauriBridge()',
    ].join('\n');

    const violations = checkSourceContent(source, 'macos/Sources/Example.swift', rules);
    assert.deepEqual(
      violations.map((v) => ({ line: v.line, token: v.token, canonical: v.canonical })),
      [
        { line: 1, token: 'IPC', canonical: 'CoreBridge' },
        { line: 2, token: 'Dashboard', canonical: 'BentoGrid' },
        { line: 3, token: 'Widget', canonical: 'NoteBlock' },
        { line: 4, token: 'SplitEditor', canonical: 'BlockEditMode' },
        { line: 6, token: 'TauriBridge', canonical: 'CoreBridge' },
      ],
    );
  });

  it('allows canonical v1 vocabulary and normal Swift/Rust platform identifiers', () => {
    const source = [
      'struct NoteBlockView {',
      '    let mode: BlockEditMode',
      '    let pairing: FontPairing',
      '    let logger = Logger(subsystem: "com.hsforhermes.kenarnevis", category: "vault")',
      '}',
    ].join('\n');

    const violations = checkSourceContent(source, 'macos/Sources/Clean.swift', rules);
    assert.deepEqual(violations, []);
  });

  it('respects inline and standalone previous-line glossary-ignore suppressions with a reason', () => {
    const source = [
      'let legacy = getIPC() // glossary-ignore: legacy migration test fixture',
      'let bad = TauriBridge()',
      '// glossary-ignore: Apple API collision',
      'typealias ExternalWidget = AnyObject',
    ].join('\n');

    const violations = checkSourceContent(source, 'macos/Sources/Suppressed.swift', rules);
    assert.deepEqual(
      violations.map((v) => ({ line: v.line, token: v.token })),
      [{ line: 2, token: 'TauriBridge' }],
    );
  });

  it('catches avoided terms in Cargo.toml manifests and respects inline and preceding-line # glossary-ignore comments', () => {
    const manifest = [
      '[package]',
      'name = "kenarnevis-core"',
      'description = "Authoritative Rust domain and StickyNote engine"',
      'keywords = ["dashboard"] # glossary-ignore: crates.io search category',
      '# glossary-ignore: third-party crate name',
      'memo = "0.1"',
      'homepage = "https://example.com/TauriBridge"',
    ].join('\n');

    const violations = checkSourceContent(manifest, 'crates/kenarnevis-core/Cargo.toml', rules);
    assert.deepEqual(
      violations.map((v) => ({ line: v.line, token: v.token, canonical: v.canonical })),
      [
        { line: 3, token: 'StickyNote', canonical: 'NoteBlock' },
        { line: 7, token: 'TauriBridge', canonical: 'CoreBridge' },
      ],
    );
  });
});

function createTempRepo(relFiles) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kenarnevis-glossary-test-'));
  for (const rel of relFiles) {
    const abs = path.join(dir, rel);
    fs.mkdirSync(path.dirname(abs), { recursive: true });
    fs.writeFileSync(abs, '', 'utf8');
  }
  return dir;
}

describe('collectSourceFiles', () => {
  it('includes workspace and crate Cargo.toml manifests when explicit paths are passed', () => {
    const paths = [
      'Cargo.toml',
      'Cargo.lock',
      'README.md',
      'crates/kenarnevis-core/Cargo.toml',
      'crates/kenarnevis-core/src/lib.rs',
      'crates/kenarnevis-core/target/debug/Cargo.toml',
    ];
    const repoRoot = createTempRepo(paths);

    try {
      const files = collectSourceFiles(repoRoot, paths);

      assert.deepEqual(files, [
        'Cargo.toml',
        'crates/kenarnevis-core/Cargo.toml',
        'crates/kenarnevis-core/src/lib.rs',
      ]);
    } finally {
      fs.rmSync(repoRoot, { recursive: true, force: true });
    }
  });

  it('discovers workspace and crate Cargo.toml manifests during a full-repo scan', () => {
    const repoRoot = createTempRepo([
      'Cargo.toml',
      'crates/kenarnevis-core/Cargo.toml',
      'crates/kenarnevis-core/src/lib.rs',
      'crates/kenarnevis-core/target/debug/Cargo.toml',
      'crates/helper-crate/Cargo.toml',
      'docs/Cargo.toml',
    ]);

    try {
      const files = collectSourceFiles(repoRoot);
      assert.deepEqual(files, [
        'Cargo.toml',
        'crates/helper-crate/Cargo.toml',
        'crates/kenarnevis-core/Cargo.toml',
        'crates/kenarnevis-core/src/lib.rs',
      ]);
    } finally {
      fs.rmSync(repoRoot, { recursive: true, force: true });
    }
  });
});
