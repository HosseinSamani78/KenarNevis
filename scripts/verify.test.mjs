import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(SCRIPT_DIR, '..');
const VERIFY_SCRIPT = path.join(SCRIPT_DIR, 'verify.sh');
const CI_WORKFLOW = path.join(REPO_ROOT, '.github', 'workflows', 'test.yml');

function writeFileWithMtime(filePath, content, mtimeSeconds) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content, 'utf8');
  if (mtimeSeconds !== undefined) {
    fs.utimesSync(filePath, mtimeSeconds, mtimeSeconds);
  }
}

function createFixtureRepo({
  rustSourceMtime = 1_700_000_000,
  staticLibMtime = 1_700_000_100,
  includeStaticLib = true,
  includeBindings = true,
  failCargoCommand = '',
} = {}) {
  const repoDir = fs.mkdtempSync(path.join(os.tmpdir(), 'kenarnevis-verify-test-'));
  const binDir = path.join(repoDir, '.stub-bin');
  const logFile = path.join(repoDir, 'invocations.log');
  fs.mkdirSync(binDir, { recursive: true });

  // Copy the real verify.sh under test if it exists.
  const targetVerify = path.join(repoDir, 'scripts', 'verify.sh');
  fs.mkdirSync(path.dirname(targetVerify), { recursive: true });
  if (fs.existsSync(VERIFY_SCRIPT)) {
    fs.copyFileSync(VERIFY_SCRIPT, targetVerify);
    fs.chmodSync(targetVerify, 0o755);
  }

  // Minimal Rust workspace & CoreBridge artifacts with controlled mtimes.
  writeFileWithMtime(path.join(repoDir, 'Cargo.toml'), '[workspace]\n', rustSourceMtime);
  writeFileWithMtime(path.join(repoDir, 'Cargo.lock'), '# lock\n', rustSourceMtime);
  writeFileWithMtime(
    path.join(repoDir, 'crates/kenarnevis-core/Cargo.toml'),
    '[package]\nname = "kenarnevis-core"\n',
    rustSourceMtime,
  );
  writeFileWithMtime(
    path.join(repoDir, 'crates/kenarnevis-core/src/lib.rs'),
    'pub fn ok() {}\n',
    rustSourceMtime,
  );
  writeFileWithMtime(
    path.join(repoDir, 'scripts/check-glossary.test.mjs'),
    '// stub test\n',
    rustSourceMtime,
  );
  writeFileWithMtime(
    path.join(repoDir, 'scripts/check-glossary.mjs'),
    '// stub check\n',
    rustSourceMtime,
  );

  const staticLibPath = path.join(repoDir, 'macos/Libraries/libkenarnevis_core.a');
  const ffiHeaderPath = path.join(repoDir, 'macos/Sources/KenarNevisCoreFFI/include/kenarnevis_coreFFI.h');
  const swiftBindingsPath = path.join(repoDir, 'macos/Sources/KenarNevisCoreBindings/kenarnevis_core.swift');

  if (includeStaticLib) {
    writeFileWithMtime(staticLibPath, 'static-lib', staticLibMtime);
  }
  if (includeBindings) {
    writeFileWithMtime(ffiHeaderPath, '// header\n', staticLibMtime);
    writeFileWithMtime(swiftBindingsPath, '// swift\n', staticLibMtime);
  }

  // Stub scripts invoked by verify.sh.
  const buildCoreStub = path.join(repoDir, 'scripts/build-core.sh');
  fs.writeFileSync(
    buildCoreStub,
    `#!/usr/bin/env bash
set -euo pipefail
echo "build-core.sh" >> ${JSON.stringify(logFile)}
mkdir -p ${JSON.stringify(path.dirname(staticLibPath))}
mkdir -p ${JSON.stringify(path.dirname(ffiHeaderPath))}
mkdir -p ${JSON.stringify(path.dirname(swiftBindingsPath))}
echo "rebuilt" > ${JSON.stringify(staticLibPath)}
echo "// header" > ${JSON.stringify(ffiHeaderPath)}
echo "// swift" > ${JSON.stringify(swiftBindingsPath)}
`,
    { mode: 0o755 },
  );

  const testSwiftStub = path.join(repoDir, 'scripts/test-swift.sh');
  fs.writeFileSync(
    testSwiftStub,
    `#!/usr/bin/env bash
set -euo pipefail
if [ $# -gt 0 ]; then
  echo "test-swift.sh $*" >> ${JSON.stringify(logFile)}
else
  echo "test-swift.sh" >> ${JSON.stringify(logFile)}
fi
`,
    { mode: 0o755 },
  );

  // Stub node and cargo binaries on PATH.
  fs.writeFileSync(
    path.join(binDir, 'node'),
    `#!/usr/bin/env bash
set -euo pipefail
echo "node $*" >> ${JSON.stringify(logFile)}
`,
    { mode: 0o755 },
  );

  fs.writeFileSync(
    path.join(binDir, 'cargo'),
    `#!/usr/bin/env bash
set -euo pipefail
echo "cargo $*" >> ${JSON.stringify(logFile)}
if [ -n ${JSON.stringify(failCargoCommand)} ] && [ "$1" = ${JSON.stringify(failCargoCommand)} ]; then
  echo "simulated cargo $1 failure" >&2
  exit 1
fi
`,
    { mode: 0o755 },
  );

  return {
    repoDir,
    targetVerify,
    binDir,
    logFile,
    cleanup() {
      fs.rmSync(repoDir, { recursive: true, force: true });
    },
  };
}

function runVerify(fixture, args = []) {
  const result = spawnSync(fixture.targetVerify, args, {
    cwd: fixture.repoDir,
    encoding: 'utf8',
    env: {
      ...process.env,
      PATH: `${fixture.binDir}:${process.env.PATH ?? ''}`,
    },
  });
  const commands = fs.existsSync(fixture.logFile)
    ? fs.readFileSync(fixture.logFile, 'utf8').trim().split('\n').filter(Boolean)
    : [];
  return {
    status: result.status,
    stdout: result.stdout ?? '',
    stderr: result.stderr ?? '',
    commands,
  };
}

describe('scripts/verify.sh', () => {
  it('runs glossary, Rust fmt, Clippy, Rust tests, skips CoreBridge rebuild when up to date, and runs Swift tests', () => {
    const fixture = createFixtureRepo({
      rustSourceMtime: 1_700_000_000,
      staticLibMtime: 1_700_000_100,
    });
    try {
      const res = runVerify(fixture);
      assert.equal(res.status, 0, `verify.sh should pass; stderr: ${res.stderr}`);
      assert.deepEqual(res.commands, [
        'node --test scripts/check-glossary.test.mjs',
        'node scripts/check-glossary.mjs',
        'cargo fmt --all -- --check',
        'cargo clippy --all-targets -- -D warnings',
        'cargo test',
        'test-swift.sh',
      ]);
      assert.match(res.stdout, /up to date|skipping/i);
    } finally {
      fixture.cleanup();
    }
  });

  it('automatically rebuilds CoreBridge before Swift tests when a Rust core source file is newer than libkenarnevis_core.a', () => {
    const fixture = createFixtureRepo({
      rustSourceMtime: 1_700_000_000,
      staticLibMtime: 1_700_000_100,
    });
    try {
      // Simulate editing a Rust core source file after the static library was built.
      writeFileWithMtime(
        path.join(fixture.repoDir, 'crates/kenarnevis-core/src/lib.rs'),
        'pub fn updated() {}\n',
        1_700_000_200,
      );

      const res = runVerify(fixture);
      assert.equal(res.status, 0, `verify.sh should pass; stderr: ${res.stderr}`);
      assert.deepEqual(res.commands, [
        'node --test scripts/check-glossary.test.mjs',
        'node scripts/check-glossary.mjs',
        'cargo fmt --all -- --check',
        'cargo clippy --all-targets -- -D warnings',
        'cargo test',
        'build-core.sh',
        'test-swift.sh',
      ]);
    } finally {
      fixture.cleanup();
    }
  });

  it('rebuilds CoreBridge when libkenarnevis_core.a is missing', () => {
    const fixture = createFixtureRepo({
      includeStaticLib: false,
    });
    try {
      const res = runVerify(fixture);
      assert.equal(res.status, 0, `verify.sh should pass; stderr: ${res.stderr}`);
      assert.ok(
        res.commands.includes('build-core.sh'),
        'missing static library must trigger build-core.sh',
      );
      assert.ok(
        res.commands.indexOf('build-core.sh') < res.commands.indexOf('test-swift.sh'),
        'build-core.sh must run before test-swift.sh',
      );
    } finally {
      fixture.cleanup();
    }
  });

  it('stops immediately and exits non-zero when an earlier verification step fails', () => {
    const fixture = createFixtureRepo({
      failCargoCommand: 'clippy',
    });
    try {
      const res = runVerify(fixture);
      assert.equal(res.status, 1, 'verify.sh must propagate non-zero exit code');
      assert.deepEqual(res.commands, [
        'node --test scripts/check-glossary.test.mjs',
        'node scripts/check-glossary.mjs',
        'cargo fmt --all -- --check',
        'cargo clippy --all-targets -- -D warnings',
      ]);
    } finally {
      fixture.cleanup();
    }
  });

  it('passes all scripts/*.test.mjs files to node --test before running glossary and Rust checks', () => {
    const fixture = createFixtureRepo();
    try {
      writeFileWithMtime(path.join(fixture.repoDir, 'scripts/test-swift.test.mjs'), '// stub\n', 1_700_000_000);
      writeFileWithMtime(path.join(fixture.repoDir, 'scripts/verify.test.mjs'), '// stub\n', 1_700_000_000);

      const res = runVerify(fixture);
      assert.equal(res.status, 0, `verify.sh should pass; stderr: ${res.stderr}`);
      assert.equal(
        res.commands[0],
        'node --test scripts/check-glossary.test.mjs scripts/test-swift.test.mjs scripts/verify.test.mjs',
        'verify.sh must execute every scripts/*.test.mjs file',
      );
    } finally {
      fixture.cleanup();
    }
  });
});

describe('.github/workflows/test.yml alignment with scripts/verify.sh', () => {
  it('runs the full repository script unit test suite alongside GLOSSARY.md checks before Rust and Swift build steps', () => {
    const workflow = fs.readFileSync(CI_WORKFLOW, 'utf8');

    assert.match(
      workflow,
      /^\s*node --test scripts\/\*\.test\.mjs$/m,
      'macOS CI must run all script unit tests via `node --test scripts/*.test.mjs`',
    );
    assert.doesNotMatch(
      workflow,
      /^\s*node --test scripts\/check-glossary\.test\.mjs$/m,
      'macOS CI must not restrict script tests to only check-glossary.test.mjs',
    );

    const orderedChecks = [
      'node --test scripts/*.test.mjs',
      'node scripts/check-glossary.mjs',
      'cargo fmt --all -- --check',
      'cargo clippy --all-targets -- -D warnings',
      'cargo test',
      './scripts/build-core.sh',
      'swift test --package-path macos',
      './scripts/build-app.sh',
    ];

    let previousIndex = -1;
    for (const command of orderedChecks) {
      const index = workflow.indexOf(command);
      assert.notEqual(index, -1, `macOS CI workflow must include \`${command}\``);
      assert.ok(
        index > previousIndex,
        `macOS CI workflow must run \`${command}\` after earlier checks`,
      );
      previousIndex = index;
    }
  });
});
