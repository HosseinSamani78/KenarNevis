/**
 * Checks whether the compiled Tauri E2E binary is older than frontend/Rust
 * source files or build configuration, preventing silent runs against a stale binary.
 */

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const SOURCE_INPUTS = [
  'frontend/src',
  'src-tauri/src',
  'frontend/index.html',
  'frontend/vite.config.ts',
  'src-tauri/Cargo.toml',
  'src-tauri/Cargo.lock',
  'src-tauri/tauri.conf.json',
  'src-tauri/build.rs',
];

const TEST_DIR_REL = 'frontend/src/test';
const TEST_FILE_RE = /\.(?:test|spec)\.[^.]+$/i;

function normalizeRelPath(repoRoot, absPath) {
  return path.relative(repoRoot, absPath).split(path.sep).join('/');
}

/**
 * Mirror `resolveTauriBinaryPath` candidate resolution from
 * `src-tauri/tests/e2e/tauriHarness.ts`.
 *
 * @param {{ repoRoot: string, platform?: NodeJS.Platform, env?: NodeJS.ProcessEnv }} options
 * @returns {string[]}
 */
export function resolveBinaryCandidates({
  repoRoot,
  platform = process.platform,
  env = process.env,
}) {
  const override = env?.KENAR_NEVIS_E2E_BINARY?.trim();
  if (override) {
    return [path.resolve(repoRoot, override)];
  }

  const exeName = platform === 'win32' ? 'kenar-nevis.exe' : 'kenar-nevis';
  const profile = env?.KENAR_NEVIS_E2E_PROFILE?.trim();
  const candidates =
    profile === 'debug'
      ? [
          path.join(repoRoot, 'src-tauri/target/debug', exeName),
          path.join(repoRoot, 'src-tauri/target/release', exeName),
        ]
      : [
          path.join(repoRoot, 'src-tauri/target/release', exeName),
          path.join(repoRoot, 'src-tauri/target/debug', exeName),
        ];

  if (platform === 'darwin') {
    candidates.push(
      path.join(
        repoRoot,
        'src-tauri/target/release/bundle/macos/KenarNevis.app/Contents/MacOS',
        exeName,
      ),
    );
  }

  return candidates;
}

/**
 * Find the newest non-test source/config file that contributes to the compiled E2E binary.
 *
 * @param {string} repoRoot
 * @returns {{ path: string, mtimeMs: number } | null}
 */
export function findNewestSource(repoRoot) {
  let newest = null;

  function recordFile(absPath) {
    const stat = fs.statSync(absPath);
    if (!newest || stat.mtimeMs > newest.mtimeMs) {
      newest = {
        path: normalizeRelPath(repoRoot, absPath),
        mtimeMs: stat.mtimeMs,
      };
    }
  }

  function walk(absDir) {
    for (const entry of fs.readdirSync(absDir, { withFileTypes: true })) {
      if (entry.name.startsWith('.')) continue;
      const absPath = path.join(absDir, entry.name);
      const relPath = normalizeRelPath(repoRoot, absPath);

      if (entry.isDirectory()) {
        if (relPath === TEST_DIR_REL) continue;
        walk(absPath);
      } else if (entry.isFile()) {
        if (TEST_FILE_RE.test(entry.name)) continue;
        recordFile(absPath);
      }
    }
  }

  for (const inputRel of SOURCE_INPUTS) {
    const absInput = path.join(repoRoot, inputRel);
    if (!fs.existsSync(absInput)) continue;
    const stat = fs.statSync(absInput);
    if (stat.isDirectory()) {
      walk(absInput);
    } else if (stat.isFile()) {
      recordFile(absInput);
    }
  }

  return newest;
}

/**
 * Check whether the resolved E2E binary is missing, stale, fresh, or skipped.
 *
 * @param {{ repoRoot?: string, platform?: NodeJS.Platform, env?: NodeJS.ProcessEnv }} [options]
 * @returns {{
 *   status: 'fresh' | 'stale' | 'missing' | 'skipped',
 *   binary?: { path: string, mtimeMs: number },
 *   newest?: { path: string, mtimeMs: number },
 * }}
 */
export function checkFreshness({
  repoRoot = process.cwd(),
  platform = process.platform,
  env = process.env,
} = {}) {
  if (env?.KENAR_NEVIS_SKIP_E2E_FRESHNESS === '1') {
    return { status: 'skipped' };
  }

  const candidates = resolveBinaryCandidates({ repoRoot, platform, env });
  const binaryPath = candidates.find((candidate) => fs.existsSync(candidate));
  const newest = findNewestSource(repoRoot);

  if (!binaryPath) {
    return newest ? { status: 'missing', newest } : { status: 'missing' };
  }

  const binaryStat = fs.statSync(binaryPath);
  const relBinaryPath = normalizeRelPath(repoRoot, binaryPath);
  const binary = {
    path: relBinaryPath.startsWith('..') ? binaryPath : relBinaryPath,
    mtimeMs: binaryStat.mtimeMs,
  };

  if (newest && newest.mtimeMs > binary.mtimeMs) {
    return { status: 'stale', binary, newest };
  }

  return newest ? { status: 'fresh', binary, newest } : { status: 'fresh', binary };
}

function main() {
  const shouldBuild = process.argv.slice(2).includes('--build');
  const result = checkFreshness({
    repoRoot: process.cwd(),
    platform: process.platform,
    env: process.env,
  });

  const buildScript = process.platform === 'darwin' ? 'build:e2e:webdriver' : 'build:e2e';
  const recommendedBuild = `npm run ${buildScript}`;

  if (result.status === 'skipped') {
    console.log('[e2e] Skipping binary freshness check (KENAR_NEVIS_SKIP_E2E_FRESHNESS=1).');
    process.exit(0);
  }

  if (result.status === 'fresh') {
    console.log(`[e2e] Binary is fresh (${result.binary.path}).`);
    process.exit(0);
  }

  if (shouldBuild) {
    if (
      process.env.KENAR_NEVIS_E2E_BINARY?.trim() ||
      process.env.KENAR_NEVIS_E2E_PROFILE?.trim() === 'debug'
    ) {
      console.error(
        `[e2e] Cannot auto-rebuild when KENAR_NEVIS_E2E_BINARY or KENAR_NEVIS_E2E_PROFILE=debug is set (${recommendedBuild} only builds the release binary). Rebuild your target binary manually or bypass with KENAR_NEVIS_SKIP_E2E_FRESHNESS=1.`,
      );
      process.exit(1);
    }

    const reason =
      result.status === 'stale'
        ? `${result.newest.path} is newer than ${result.binary.path}`
        : 'compiled binary is missing';
    console.log(`[e2e] Rebuilding (${reason}): ${recommendedBuild}`);
    const buildResult = spawnSync('npm', ['run', buildScript], {
      stdio: 'inherit',
      shell: process.platform === 'win32',
    });
    if (buildResult.error) {
      console.error(`[e2e] Failed to run ${recommendedBuild}: ${buildResult.error.message}`);
      process.exit(1);
    }
    process.exit(buildResult.status ?? 1);
  }

  if (result.status === 'stale') {
    const binaryTime = new Date(result.binary.mtimeMs).toISOString();
    const newestTime = new Date(result.newest.mtimeMs).toISOString();
    console.error(
      `[e2e] Stale Tauri binary: ${result.newest.path} (${newestTime}) is newer than ${result.binary.path} (${binaryTime}).\n` +
        `Rebuild first with \`${recommendedBuild}\`, run \`npm run test:e2e:build\`, or bypass with \`KENAR_NEVIS_SKIP_E2E_FRESHNESS=1\`.`,
    );
    process.exit(1);
  }

  // status === 'missing': warn and let Playwright / tauriHarness emit its own missing-binary error.
  console.error(
    `[e2e] Warning: compiled Tauri binary not found. Build it with \`${recommendedBuild}\` or run \`npm run test:e2e:build\`.`,
  );
  process.exit(0);
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  main();
}
