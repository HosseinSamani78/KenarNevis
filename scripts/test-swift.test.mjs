import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(SCRIPT_DIR, '..');
const TEST_SWIFT_SCRIPT = path.join(SCRIPT_DIR, 'test-swift.sh');

function runWithStubSwift({ args = [], stdout = '', stderr = '', exitCode = 0 }) {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'kenarnevis-test-swift-'));
  const binDir = path.join(tmpDir, 'bin');
  const argsFile = path.join(tmpDir, 'swift-args.txt');
  const stdoutFile = path.join(tmpDir, 'fixture-stdout.txt');
  const stderrFile = path.join(tmpDir, 'fixture-stderr.txt');

  fs.mkdirSync(binDir, { recursive: true });
  fs.writeFileSync(stdoutFile, stdout, 'utf8');
  fs.writeFileSync(stderrFile, stderr, 'utf8');

  const stubSwift = path.join(binDir, 'swift');
  fs.writeFileSync(
    stubSwift,
    `#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$@" > ${JSON.stringify(argsFile)}
cat ${JSON.stringify(stdoutFile)}
cat ${JSON.stringify(stderrFile)} >&2
exit ${exitCode}
`,
    { mode: 0o755 },
  );

  try {
    const result = spawnSync(TEST_SWIFT_SCRIPT, args, {
      cwd: REPO_ROOT,
      encoding: 'utf8',
      env: {
        ...process.env,
        PATH: `${binDir}:${process.env.PATH ?? ''}`,
      },
    });
    const recordedArgs = fs.existsSync(argsFile)
      ? fs.readFileSync(argsFile, 'utf8').trim().split('\n').filter(Boolean)
      : [];
    return {
      status: result.status,
      stdout: result.stdout ?? '',
      stderr: result.stderr ?? '',
      output: `${result.stdout ?? ''}${result.stderr ?? ''}`,
      recordedArgs,
    };
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

describe('scripts/test-swift.sh', () => {
  it('forwards --filter arguments and compacts verbose passing XCTest output', () => {
    const passingOutput = [
      'Building for debugging...',
      '[1/12] Compiling KenarNevisKit FolderView.swift',
      '[12/12] Linking KenarNevisPackageTests',
      'Build complete! (0.42 sec)',
      "Test Suite 'Selected tests' started at 2026-12-09 05:38:46.494.",
      "Test Suite 'KenarNevisTests.xctest' started at 2026-12-09 05:38:46.495.",
      "Test Suite 'RenderedMarkdownRTLTests' started at 2026-12-09 05:38:46.495.",
      "Test Case '-[KenarNevisTests.RenderedMarkdownRTLTests testAlpha]' started.",
      "Test Case '-[KenarNevisTests.RenderedMarkdownRTLTests testAlpha]' passed (0.095 seconds).",
      "Test Case '-[KenarNevisTests.RenderedMarkdownRTLTests testBeta]' started.",
      "Test Case '-[KenarNevisTests.RenderedMarkdownRTLTests testBeta]' passed (0.001 seconds).",
      "Test Suite 'RenderedMarkdownRTLTests' passed at 2026-12-09 05:38:46.606.",
      '\t Executed 2 tests, with 0 failures (0 unexpected) in 0.110 (0.111) seconds',
      "Test Suite 'KenarNevisTests.xctest' passed at 2026-12-09 05:38:46.606.",
      '\t Executed 2 tests, with 0 failures (0 unexpected) in 0.110 (0.111) seconds',
      "Test Suite 'Selected tests' passed at 2026-12-09 05:38:46.607.",
      '\t Executed 2 tests, with 0 failures (0 unexpected) in 0.110 (0.112) seconds',
      '◇ Test run started.',
      '↳ Testing Library Version: 2403',
      '↳ Target Platform: arm64e-apple-macos14.0',
      '✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.',
      '',
    ].join('\n');

    const res = runWithStubSwift({
      args: ['--filter', 'RenderedMarkdownRTLTests'],
      stdout: passingOutput,
      exitCode: 0,
    });

    assert.equal(res.status, 0, 'passing run must exit 0');
    assert.deepEqual(res.recordedArgs, [
      'test',
      '--package-path',
      path.join(REPO_ROOT, 'macos'),
      '--filter',
      'RenderedMarkdownRTLTests',
    ]);
    assert.doesNotMatch(
      res.output,
      /Test Case '.*' passed/,
      'passing per-case noise should be suppressed',
    );
    assert.doesNotMatch(
      res.output,
      /\[1\/12\] Compiling/,
      'verbose build progress should be suppressed',
    );
    assert.match(
      res.output,
      /Test Suite 'Selected tests' passed/,
      'final passing suite line must be preserved',
    );
    assert.match(
      res.output,
      /Executed 2 tests, with 0 failures/,
      'final executed summary must be preserved',
    );
  });

  it('preserves failing test assertions, failure summaries, and non-zero exit code while hiding passing cases', () => {
    const failingOutput = [
      'Building for debugging...',
      '[1/1]',
      'Build complete! (0.21 sec)',
      "Test Suite 'All tests' started at 2026-12-09 05:40:00.000.",
      "Test Suite 'KenarNevisTests.xctest' started at 2026-12-09 05:40:00.001.",
      "Test Suite 'CoreBridgeTests' started at 2026-12-09 05:40:00.001.",
      "Test Case '-[KenarNevisTests.CoreBridgeTests testPassingCase]' started.",
      "Test Case '-[KenarNevisTests.CoreBridgeTests testPassingCase]' passed (0.002 seconds).",
      "Test Case '-[KenarNevisTests.CoreBridgeTests testFailingCase]' started.",
      '/Users/dev/KenarNevis/macos/Tests/KenarNevisTests/CoreBridgeTests.swift:42: error: -[KenarNevisTests.CoreBridgeTests testFailingCase] : XCTAssertEqual failed: ("foo") is not equal to ("bar") - expected updated title',
      "Test Case '-[KenarNevisTests.CoreBridgeTests testFailingCase]' failed (0.005 seconds).",
      "Test Suite 'CoreBridgeTests' failed at 2026-12-09 05:40:00.010.",
      '\t Executed 2 tests, with 1 failure (0 unexpected) in 0.007 (0.009) seconds',
      "Test Suite 'KenarNevisTests.xctest' failed at 2026-12-09 05:40:00.010.",
      '\t Executed 2 tests, with 1 failure (0 unexpected) in 0.007 (0.009) seconds',
      "Test Suite 'All tests' failed at 2026-12-09 05:40:00.011.",
      '\t Executed 2 tests, with 1 failure (0 unexpected) in 0.007 (0.010) seconds',
      '',
    ].join('\n');

    const res = runWithStubSwift({
      stdout: failingOutput,
      exitCode: 1,
    });

    assert.equal(res.status, 1, 'failing run must preserve exit code 1');
    assert.doesNotMatch(
      res.output,
      /testPassingCase.*passed/,
      'passing cases should still be suppressed on failing runs',
    );
    assert.match(
      res.output,
      /CoreBridgeTests\.swift:42: error:.*XCTAssertEqual failed/,
      'failing assertion diagnostic must be preserved',
    );
    assert.match(
      res.output,
      /Test Case '-\[KenarNevisTests\.CoreBridgeTests testFailingCase\]' failed/,
      'failing test case line must be preserved',
    );
    assert.match(
      res.output,
      /Test Suite 'All tests' failed/,
      'final failing suite line must be preserved',
    );
    assert.match(
      res.output,
      /Executed 2 tests, with 1 failure/,
      'final failure count summary must be preserved',
    );
  });

  it('preserves compiler error diagnostics and source context lines on build failure', () => {
    const buildFailureOutput = [
      'Building for debugging...',
      '[3/14] Compiling KenarNevisKit FolderView.swift',
      "/Users/dev/KenarNevis/macos/Sources/KenarNevisKit/FolderView.swift:88:17: error: cannot find 'missingSymbol' in scope",
      '        let x = missingSymbol()',
      '                ^~~~~~~~~~~~~',
      '/Users/dev/KenarNevis/macos/Sources/KenarNevisKit/FolderView.swift:12:5: note: did you mean something else?',
      'error: fatalError',
      '',
    ].join('\n');

    const res = runWithStubSwift({
      stderr: buildFailureOutput,
      exitCode: 1,
    });

    assert.equal(res.status, 1, 'build failure must preserve exit code');
    assert.doesNotMatch(
      res.output,
      /\[3\/14\] Compiling/,
      'build progress noise should be stripped even on build failure',
    );
    assert.match(
      res.output,
      /FolderView\.swift:88:17: error: cannot find 'missingSymbol' in scope/,
      'compiler error line must be preserved',
    );
    assert.match(
      res.output,
      /let x = missingSymbol\(\)/,
      'source snippet line must be preserved',
    );
    assert.match(
      res.output,
      /\^~~~~~~~~~~~~/,
      'caret diagnostic line must be preserved',
    );
    assert.match(
      res.output,
      /note: did you mean something else\?/,
      'compiler note must be preserved',
    );
  });

  it('preserves compiler warnings and no-matching-tests warning on passing runs', () => {
    const warningOutput = [
      'Building for debugging...',
      "/Users/dev/KenarNevis/macos/Sources/KenarNevisKit/FolderView.swift:10:9: warning: immutable value 'unused' was never used",
      'Build complete! (0.30 sec)',
      'warning: No matching test cases were run',
      '',
    ].join('\n');

    const res = runWithStubSwift({
      args: ['--filter', 'DoesNotExist'],
      stdout: warningOutput,
      exitCode: 0,
    });

    assert.equal(res.status, 0);
    assert.match(res.output, /warning: immutable value 'unused' was never used/);
    assert.match(res.output, /warning: No matching test cases were run/);
  });

  it('preserves Swift Testing failure diagnostics and detail lines while hiding banner noise', () => {
    const swiftTestingFailure = [
      'Building for debugging...',
      'Build complete! (0.15 sec)',
      '◇ Test run started.',
      '↳ Testing Library Version: 2403',
      '↳ Target Platform: arm64e-apple-macos14.0',
      '◇ Test "renders note" started.',
      '✔ Test "renders note" passed after 0.001 seconds.',
      '◇ Test "parses heading" started.',
      '✘ Test "parses heading" recorded an issue at ParserTests.swift:18:5: Expectation failed: (actual → "x") == (expected → "y")',
      '↳ Heading text did not match expected output',
      '✘ Test "parses heading" failed after 0.002 seconds with 1 issue.',
      '✘ Test run with 2 tests in 1 suite failed after 0.003 seconds with 1 issue.',
      '',
    ].join('\n');

    const res = runWithStubSwift({
      stdout: swiftTestingFailure,
      exitCode: 1,
    });

    assert.equal(res.status, 1);
    assert.doesNotMatch(res.output, /Testing Library Version/);
    assert.doesNotMatch(res.output, /✔ Test "renders note" passed/);
    assert.match(res.output, /Expectation failed:/);
    assert.match(res.output, /↳ Heading text did not match expected output/);
    assert.match(res.output, /✘ Test run with 2 tests in 1 suite failed/);
  });
});
