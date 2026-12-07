import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, it } from 'node:test';
import {
  checkFreshness,
  findNewestSource,
  resolveBinaryCandidates,
} from './check-e2e-binary-freshness.mjs';

const tempDirs = [];

function createTempRepo() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kenar-nevis-freshness-'));
  tempDirs.push(dir);
  return dir;
}

function writeFileWithMtime(root, relPath, mtimeSeconds, content = 'stub\n') {
  const absPath = path.join(root, relPath);
  fs.mkdirSync(path.dirname(absPath), { recursive: true });
  fs.writeFileSync(absPath, content, 'utf8');
  const mtime = new Date(mtimeSeconds * 1000);
  fs.utimesSync(absPath, mtime, mtime);
  return absPath;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    fs.rmSync(tempDirs.pop(), { recursive: true, force: true });
  }
});

describe('resolveBinaryCandidates', () => {
  it('orders release before debug by default and appends macOS bundle on darwin', () => {
    const repoRoot = '/repo';
    const candidates = resolveBinaryCandidates({ repoRoot, platform: 'darwin', env: {} });
    assert.deepEqual(candidates, [
      path.join(repoRoot, 'src-tauri/target/release/kenar-nevis'),
      path.join(repoRoot, 'src-tauri/target/debug/kenar-nevis'),
      path.join(
        repoRoot,
        'src-tauri/target/release/bundle/macos/KenarNevis.app/Contents/MacOS/kenar-nevis',
      ),
    ]);
  });

  it('orders debug before release when KENAR_NEVIS_E2E_PROFILE=debug', () => {
    const repoRoot = '/repo';
    const candidates = resolveBinaryCandidates({
      repoRoot,
      platform: 'linux',
      env: { KENAR_NEVIS_E2E_PROFILE: 'debug' },
    });
    assert.deepEqual(candidates, [
      path.join(repoRoot, 'src-tauri/target/debug/kenar-nevis'),
      path.join(repoRoot, 'src-tauri/target/release/kenar-nevis'),
    ]);
  });

  it('uses .exe suffix on win32 and respects KENAR_NEVIS_E2E_BINARY override', () => {
    const repoRoot = '/repo';
    const winCandidates = resolveBinaryCandidates({ repoRoot, platform: 'win32', env: {} });
    assert.deepEqual(winCandidates, [
      path.join(repoRoot, 'src-tauri/target/release/kenar-nevis.exe'),
      path.join(repoRoot, 'src-tauri/target/debug/kenar-nevis.exe'),
    ]);

    const overrideCandidates = resolveBinaryCandidates({
      repoRoot,
      platform: 'darwin',
      env: { KENAR_NEVIS_E2E_BINARY: '/custom/bin/kenar-nevis' },
    });
    assert.deepEqual(overrideCandidates, [path.resolve('/custom/bin/kenar-nevis')]);
  });
});

describe('findNewestSource', () => {
  it('ignores test files, frontend/src/test/, and dotfiles', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'frontend/src/App.tsx', 1000);
    writeFileWithMtime(repo, 'frontend/src/App.test.tsx', 5000);
    writeFileWithMtime(repo, 'frontend/src/App.spec.ts', 5000);
    writeFileWithMtime(repo, 'frontend/src/test/setup.ts', 5000);
    writeFileWithMtime(repo, 'frontend/src/.DS_Store', 5000);
    writeFileWithMtime(repo, 'src-tauri/src/.hidden.rs', 5000);

    const newest = findNewestSource(repo);
    assert.equal(newest?.path, 'frontend/src/App.tsx');
    assert.equal(newest?.mtimeMs, 1000 * 1000);
  });
});

describe('checkFreshness', () => {
  it('returns skipped when KENAR_NEVIS_SKIP_E2E_FRESHNESS=1', () => {
    const repo = createTempRepo();
    const result = checkFreshness({
      repoRoot: repo,
      platform: 'darwin',
      env: { KENAR_NEVIS_SKIP_E2E_FRESHNESS: '1' },
    });
    assert.equal(result.status, 'skipped');
  });

  it('returns missing when no compiled binary exists', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'src-tauri/src/main.rs', 1000);

    const result = checkFreshness({ repoRoot: repo, platform: 'darwin', env: {} });
    assert.equal(result.status, 'missing');
    assert.equal(result.binary, undefined);
  });

  it('returns fresh when the resolved binary is newer than all source inputs', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'frontend/src/App.tsx', 1000);
    writeFileWithMtime(repo, 'src-tauri/src/lib.rs', 1500);
    writeFileWithMtime(repo, 'src-tauri/target/release/kenar-nevis', 2000);

    const result = checkFreshness({ repoRoot: repo, platform: 'darwin', env: {} });
    assert.equal(result.status, 'fresh');
    assert.equal(result.binary?.path, 'src-tauri/target/release/kenar-nevis');
    assert.equal(result.newest?.path, 'src-tauri/src/lib.rs');
  });

  it('returns stale when a src-tauri/src file is newer than the binary', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'src-tauri/target/release/kenar-nevis', 2000);
    writeFileWithMtime(repo, 'src-tauri/src/commands/note.rs', 2500);

    const result = checkFreshness({ repoRoot: repo, platform: 'darwin', env: {} });
    assert.equal(result.status, 'stale');
    assert.equal(result.newest?.path, 'src-tauri/src/commands/note.rs');
  });

  it('returns stale when a frontend/src file is newer than the binary', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'src-tauri/target/release/kenar-nevis', 2000);
    writeFileWithMtime(repo, 'frontend/src/components/BentoGrid.tsx', 2600);

    const result = checkFreshness({ repoRoot: repo, platform: 'darwin', env: {} });
    assert.equal(result.status, 'stale');
    assert.equal(result.newest?.path, 'frontend/src/components/BentoGrid.tsx');
  });

  it('remains fresh when only a *.test.tsx file is newer than the binary', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'frontend/src/App.tsx', 1000);
    writeFileWithMtime(repo, 'src-tauri/target/release/kenar-nevis', 2000);
    writeFileWithMtime(repo, 'frontend/src/App.test.tsx', 3000);

    const result = checkFreshness({ repoRoot: repo, platform: 'darwin', env: {} });
    assert.equal(result.status, 'fresh');
  });

  it('checks the binary specified by KENAR_NEVIS_E2E_BINARY override', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'frontend/src/App.tsx', 1000);
    writeFileWithMtime(repo, 'src-tauri/target/release/kenar-nevis', 5000);
    const customBin = writeFileWithMtime(repo, 'custom/kenar-nevis', 500);

    const result = checkFreshness({
      repoRoot: repo,
      platform: 'darwin',
      env: { KENAR_NEVIS_E2E_BINARY: customBin },
    });
    assert.equal(result.status, 'stale');
    assert.equal(result.binary?.path, 'custom/kenar-nevis');
  });

  it('picks debug binary first when KENAR_NEVIS_E2E_PROFILE=debug', () => {
    const repo = createTempRepo();
    writeFileWithMtime(repo, 'frontend/src/App.tsx', 1500);
    writeFileWithMtime(repo, 'src-tauri/target/release/kenar-nevis', 3000);
    writeFileWithMtime(repo, 'src-tauri/target/debug/kenar-nevis', 1000);

    const result = checkFreshness({
      repoRoot: repo,
      platform: 'darwin',
      env: { KENAR_NEVIS_E2E_PROFILE: 'debug' },
    });
    assert.equal(result.status, 'stale');
    assert.equal(result.binary?.path, 'src-tauri/target/debug/kenar-nevis');
  });
});
