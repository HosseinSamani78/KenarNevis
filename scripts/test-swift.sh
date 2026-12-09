#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG_FILE="$(mktemp)"
trap 'rm -f "$LOG_FILE"' EXIT

set +e
swift test --package-path "$REPO_ROOT/macos" "$@" >"$LOG_FILE" 2>&1
STATUS=$?
set -e

node - "$LOG_FILE" "$STATUS" <<'EOF'
const fs = require('node:fs');

const [logPath, statusArg] = process.argv.slice(2);
const exitCode = Number(statusArg);
const raw = fs.readFileSync(logPath, 'utf8');
const lines = raw.split(/\r?\n/);
if (lines.length > 0 && lines[lines.length - 1] === '') {
  lines.pop();
}

const BUILD_NOISE_RE = /^(?:Building for (?:debugging|release|production)\.\.\.|Planning build\.\.\.|Fetching |Computing version |\[\d+[\s\u2009]*\/[\s\u2009]*\d+\])/;
const TEST_CASE_STARTED_RE = /^Test Case '.*' started\.$/;
const TEST_CASE_PASSED_RE = /^Test Case '.*' passed \(/;
const TEST_SUITE_STARTED_RE = /^Test Suite '.*' started at /;
const TEST_SUITE_PASSED_RE = /^Test Suite '([^']+)' passed at /;
const EXECUTED_SUMMARY_RE = /^\s*Executed \d+ tests?, with (\d+) failures?/;
const SWIFT_TESTING_NOISE_RE = /^(?:◇ |↳ (?:Testing Library Version:|Target Platform:)|✔ (?:Test |Suite ))/;
const SWIFT_TESTING_ZERO_PASS_RE = /^✔ Test run with 0 tests in 0 suites passed after /;
const SWIFT_TESTING_PASS_SUMMARY_RE = /^✔ Test run with (\d+) tests? in \d+ suites? passed after /;
const DIAGNOSTIC_RE = /(?:^|:\d+(?::\d+)?: )(?:error|warning|note): /i;

function isCommonNoise(line) {
  return (
    BUILD_NOISE_RE.test(line) ||
    TEST_CASE_STARTED_RE.test(line) ||
    TEST_CASE_PASSED_RE.test(line) ||
    TEST_SUITE_STARTED_RE.test(line)
  );
}

function compactPassingOutput(inputLines) {
  const out = [];
  let hasXCTestSummary = false;
  let inDiagnosticContext = false;

  for (let i = 0; i < inputLines.length; i += 1) {
    const line = inputLines[i];

    if (isCommonNoise(line)) {
      inDiagnosticContext = false;
      continue;
    }

    if (DIAGNOSTIC_RE.test(line)) {
      out.push(line);
      inDiagnosticContext = true;
      continue;
    }

    if (line.startsWith('Build complete!')) {
      inDiagnosticContext = false;
      out.push(line);
      continue;
    }

    const suiteMatch = line.match(TEST_SUITE_PASSED_RE);
    if (suiteMatch) {
      inDiagnosticContext = false;
      const suiteName = suiteMatch[1];
      if (suiteName === 'All tests' || suiteName === 'Selected tests') {
        hasXCTestSummary = true;
        out.push(line);
        const nextLine = inputLines[i + 1];
        if (nextLine && EXECUTED_SUMMARY_RE.test(nextLine)) {
          out.push(nextLine);
          i += 1;
        }
      } else if (inputLines[i + 1] && EXECUTED_SUMMARY_RE.test(inputLines[i + 1])) {
        i += 1;
      }
      continue;
    }

    if (EXECUTED_SUMMARY_RE.test(line)) {
      inDiagnosticContext = false;
      continue;
    }

    const swiftTestingSummary = line.match(SWIFT_TESTING_PASS_SUMMARY_RE);
    if (swiftTestingSummary) {
      inDiagnosticContext = false;
      if (Number(swiftTestingSummary[1]) > 0 || !hasXCTestSummary) {
        out.push(line);
      }
      continue;
    }

    if (SWIFT_TESTING_NOISE_RE.test(line)) {
      inDiagnosticContext = false;
      continue;
    }

    if (inDiagnosticContext && line.trim() !== '') {
      out.push(line);
      continue;
    }

    inDiagnosticContext = false;
  }

  return out;
}

function compactFailingOutput(inputLines) {
  const out = [];

  for (let i = 0; i < inputLines.length; i += 1) {
    const line = inputLines[i];

    if (isCommonNoise(line)) {
      continue;
    }

    if (TEST_SUITE_PASSED_RE.test(line)) {
      const nextLine = inputLines[i + 1];
      if (nextLine && EXECUTED_SUMMARY_RE.test(nextLine)) {
        i += 1;
      }
      continue;
    }

    if (SWIFT_TESTING_NOISE_RE.test(line) || SWIFT_TESTING_ZERO_PASS_RE.test(line)) {
      continue;
    }

    out.push(line);
  }

  return out;
}

const filtered = exitCode === 0 ? compactPassingOutput(lines) : compactFailingOutput(lines);
const finalLines = filtered.length > 0 ? filtered : lines;

if (finalLines.length > 0) {
  process.stdout.write(`${finalLines.join('\n')}\n`);
}
EOF

exit "$STATUS"
