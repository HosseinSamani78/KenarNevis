import { spawn, type ChildProcess } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { test as base } from '@playwright/test';
import { WebDriverClient } from './webdriverClient';

export type DriverMode = 'tauri-driver' | 'tauri-webdriver';

export interface TauriLaunchOptions {
  /** Override driver selection; defaults to `KENAR_NEVIS_E2E_DRIVER` or platform default. */
  driverMode?: DriverMode;
  /** Override path to the compiled Tauri binary. */
  binaryPath?: string;
  /** Reuse an existing isolated runtime data directory (for relaunch tests). */
  dataDir?: string;
  /** Timeout waiting for the WebDriver HTTP server to become ready. */
  startupTimeoutMs?: number;
}

export interface RuntimeErrorEntry {
  source: string;
  message: string;
  timestamp: string;
}

export interface BridgeEventEntry {
  event: string;
  payload: unknown;
}

interface DriverSpec {
  executableEnvVar: string;
  installHint: string;
  buildEnv: (nativePort: number) => Record<string, string>;
  isReady: (baseUrl: string, port: number) => Promise<boolean>;
  sessionFailureHint: (message: string) => string;
}

const REPO_ROOT = path.resolve(__dirname, '../../..');

function isTcpPortOpen(host: string, port: number): Promise<boolean> {
  return new Promise((resolve) => {
    const socket = net.createConnection({ host, port });
    socket.once('connect', () => {
      socket.destroy();
      resolve(true);
    });
    socket.once('error', () => {
      socket.destroy();
      resolve(false);
    });
  });
}

const DRIVER_SPECS: Record<DriverMode, DriverSpec> = {
  'tauri-driver': {
    executableEnvVar: 'KENAR_NEVIS_TAURI_DRIVER_BIN',
    installHint: 'Install `tauri-driver` (`cargo install tauri-driver --locked`) and `webkit2gtk-driver`.',
    buildEnv: () => ({}),
    // `tauri-driver` spawns `WebKitWebDriver` eagerly at startup and proxies `/status` once both are up.
    isReady: (baseUrl) => WebDriverClient.checkStatus(baseUrl),
    sessionFailureHint: () => '',
  },
  'tauri-webdriver': {
    executableEnvVar: 'KENAR_NEVIS_TAURI_WEBDRIVER_BIN',
    installHint: 'Install it with `cargo install tauri-webdriver --locked`.',
    buildEnv: (nativePort) => ({ TAURI_WEBDRIVER_PORT: String(nativePort) }),
    // `tauri-webdriver` only starts the plugin server on POST /session, so `/status` before session fails.
    isReady: (_baseUrl, port) => isTcpPortOpen('127.0.0.1', port),
    sessionFailureHint: (message) =>
      message.includes('Plugin server not ready')
        ? '\nHint: macOS `tauri-webdriver` requires building the binary with `--features custom-protocol,webdriver`.'
        : '',
  },
};

function binaryExecutableName(): string {
  return process.platform === 'win32' ? 'kenar-nevis.exe' : 'kenar-nevis';
}

/** Determine which WebDriver bridge mode to use based on env override or host platform. */
export function resolveDriverMode(explicit?: DriverMode): DriverMode {
  if (explicit) return explicit;
  const envMode = process.env.KENAR_NEVIS_E2E_DRIVER?.trim();
  if (envMode === 'tauri-driver' || envMode === 'tauri-webdriver') {
    return envMode;
  }
  if (envMode && envMode !== 'auto') {
    throw new Error(
      `Unsupported KENAR_NEVIS_E2E_DRIVER="${envMode}". Expected "tauri-driver", "tauri-webdriver", or "auto".`,
    );
  }
  return process.platform === 'darwin' ? 'tauri-webdriver' : 'tauri-driver';
}

/** Locate the compiled Tauri desktop binary or throw an actionable build instruction. */
export function resolveTauriBinaryPath(explicitPath?: string): string {
  const override = explicitPath ?? process.env.KENAR_NEVIS_E2E_BINARY?.trim();
  if (override) {
    const resolved = path.resolve(override);
    if (!fs.existsSync(resolved)) {
      throw new Error(`Tauri binary not found at explicit path: ${resolved}`);
    }
    return resolved;
  }

  const exeName = binaryExecutableName();
  const profile = process.env.KENAR_NEVIS_E2E_PROFILE?.trim();
  const candidates =
    profile === 'debug'
      ? [
          path.join(REPO_ROOT, 'src-tauri/target/debug', exeName),
          path.join(REPO_ROOT, 'src-tauri/target/release', exeName),
        ]
      : [
          path.join(REPO_ROOT, 'src-tauri/target/release', exeName),
          path.join(REPO_ROOT, 'src-tauri/target/debug', exeName),
        ];

  if (process.platform === 'darwin') {
    candidates.push(
      path.join(
        REPO_ROOT,
        'src-tauri/target/release/bundle/macos/KenarNevis.app/Contents/MacOS',
        exeName,
      ),
    );
  }

  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }

  throw new Error(
    `Compiled Tauri binary not found. Checked:\n${candidates.map((c) => `  - ${c}`).join('\n')}\n` +
      'Build it first with `npm run build:e2e` (Linux/Windows) or `npm run build:e2e:webdriver` (macOS).',
  );
}

/** Resolve the WebDriver intermediary executable (`tauri-driver` or `tauri-webdriver`). */
function resolveDriverExecutable(mode: DriverMode): string {
  const envOverride = process.env[DRIVER_SPECS[mode].executableEnvVar]?.trim();
  if (envOverride) {
    return envOverride;
  }

  const cargoBin = path.join(os.homedir(), '.cargo', 'bin', mode);
  return fs.existsSync(cargoBin) ? cargoBin : mode;
}

/** Allocate `count` distinct free localhost TCP ports atomically before spawning drivers. */
async function allocatePorts(count: number): Promise<number[]> {
  const servers: net.Server[] = [];
  const ports: number[] = [];

  try {
    for (let i = 0; i < count; i += 1) {
      const server = net.createServer();
      await new Promise<void>((resolve, reject) => {
        server.once('error', reject);
        server.listen(0, '127.0.0.1', () => resolve());
      });
      servers.push(server);
      const addr = server.address();
      if (!addr || typeof addr === 'string') {
        throw new Error('Failed to resolve ephemeral TCP port');
      }
      ports.push(addr.port);
    }
    return ports;
  } finally {
    await Promise.all(
      servers.map(
        (server) =>
          new Promise<void>((resolve) => {
            server.close(() => resolve());
          }),
      ),
    );
  }
}

/** Build the W3C WebDriver `capabilities` payload targeting the Tauri binary and isolated dir. */
export function buildTauriCapabilities(
  binaryPath: string,
  dataDir: string,
): Record<string, unknown> {
  return {
    alwaysMatch: {
      'tauri:options': {
        application: binaryPath,
        args: ['--data-dir', dataDir],
      },
    },
  };
}

async function terminateProcess(proc: ChildProcess, timeoutMs = 5_000): Promise<void> {
  if (proc.exitCode !== null || proc.killed) {
    return;
  }

  await new Promise<void>((resolve) => {
    let settled = false;
    const finish = () => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve();
    };

    proc.once('exit', finish);
    proc.kill('SIGTERM');

    const timer = setTimeout(() => {
      if (proc.exitCode === null) {
        proc.kill('SIGKILL');
      }
      finish();
    }, timeoutMs);
  });
}

async function waitForDriverReady(params: {
  driverMode: DriverMode;
  baseUrl: string;
  port: number;
  proc: ChildProcess;
  outputLog: string[];
  timeoutMs: number;
}): Promise<void> {
  const { driverMode, baseUrl, port, proc, outputLog, timeoutMs } = params;
  const spec = DRIVER_SPECS[driverMode];
  const deadline = Date.now() + timeoutMs;

  while (Date.now() < deadline) {
    if (proc.exitCode !== null) {
      throw new Error(
        `${driverMode} exited prematurely with code ${proc.exitCode}.\nOutput:\n${outputLog.join('')}`,
      );
    }
    if (await spec.isReady(baseUrl, port)) {
      return;
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }

  throw new Error(
    `Timed out waiting ${timeoutMs}ms for ${driverMode} on 127.0.0.1:${port}.\nOutput:\n${outputLog.join('')}`,
  );
}

/** Handle to a running Tauri desktop session backed by an isolated temporary data directory. */
export class TauriAppHandle {
  readonly driverMode: DriverMode;
  readonly binaryPath: string;
  readonly dataDir: string;
  private readonly startupTimeoutMs: number;
  private readonly ownsDataDir: boolean;

  private driverProc: ChildProcess | null = null;
  private wdClient: WebDriverClient | null = null;

  private constructor(
    driverMode: DriverMode,
    binaryPath: string,
    dataDir: string,
    ownsDataDir: boolean,
    startupTimeoutMs: number,
  ) {
    this.driverMode = driverMode;
    this.binaryPath = binaryPath;
    this.dataDir = dataDir;
    this.ownsDataDir = ownsDataDir;
    this.startupTimeoutMs = startupTimeoutMs;
  }

  static async launch(options: TauriLaunchOptions = {}): Promise<TauriAppHandle> {
    const driverMode = resolveDriverMode(options.driverMode);
    const binaryPath = resolveTauriBinaryPath(options.binaryPath);
    const ownsDataDir = !options.dataDir;
    const dataDir =
      options.dataDir ?? fs.mkdtempSync(path.join(os.tmpdir(), 'kenar-nevis-e2e-'));
    fs.mkdirSync(dataDir, { recursive: true });

    const handle = new TauriAppHandle(
      driverMode,
      binaryPath,
      dataDir,
      ownsDataDir,
      options.startupTimeoutMs ?? 20_000,
    );

    try {
      await handle.startSession();
      return handle;
    } catch (err) {
      await handle.cleanup();
      throw err;
    }
  }

  /** Active W3C WebDriver client for driving the current Tauri WebView session. relaunch() replaces it on a new ephemeral port, so read `handle.client` again after relaunch() instead of keeping a destructured copy. */
  get client(): WebDriverClient {
    if (!this.wdClient) {
      throw new Error('No active Tauri WebDriver session; call launch() or relaunch() first.');
    }
    return this.wdClient;
  }

  private async startSession(): Promise<void> {
    const spec = DRIVER_SPECS[this.driverMode];
    const [driverPort, nativePort] = await allocatePorts(2);
    const driverBin = resolveDriverExecutable(this.driverMode);
    const baseUrl = `http://127.0.0.1:${driverPort}`;
    const driverArgs = ['--port', String(driverPort), '--native-port', String(nativePort)];

    const env: NodeJS.ProcessEnv = {
      ...process.env,
      KENAR_NEVIS_DATA_DIR: this.dataDir,
      ...spec.buildEnv(nativePort),
    };

    const outputLog: string[] = [];
    const proc = spawn(driverBin, driverArgs, {
      env,
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    this.driverProc = proc;

    proc.stdout?.on('data', (chunk: Buffer) => {
      outputLog.push(chunk.toString('utf8'));
    });
    proc.stderr?.on('data', (chunk: Buffer) => {
      outputLog.push(chunk.toString('utf8'));
    });

    await new Promise<void>((resolve, reject) => {
      const onError = (err: Error) => {
        reject(new Error(`Failed to spawn ${driverBin}: ${err.message}. ${spec.installHint}`));
      };
      proc.once('error', onError);
      proc.once('spawn', () => {
        proc.removeListener('error', onError);
        resolve();
      });
    });

    await waitForDriverReady({
      driverMode: this.driverMode,
      baseUrl,
      port: driverPort,
      proc,
      outputLog,
      timeoutMs: this.startupTimeoutMs,
    });

    const capabilities = buildTauriCapabilities(this.binaryPath, this.dataDir);
    try {
      this.wdClient = await WebDriverClient.connect(baseUrl, capabilities);
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      throw new Error(
        `Failed to open Tauri WebDriver session: ${message}${spec.sessionFailureHint(message)}\nDriver output:\n${outputLog.join('')}`,
      );
    }
  }

  /** Wait until the Tauri WebView finishes hydrating localization and `App` workspace state. */
  async waitForWorkspaceReady(timeoutMs = 15_000): Promise<void> {
    await this.client.waitFor(
      async () =>
        this.client.executeScript<boolean>(`
          const hasInternals = typeof window.__TAURI_INTERNALS__ !== 'undefined';
          const workspace = document.querySelector('[data-workspace-status]');
          const status = workspace?.getAttribute('data-workspace-status');
          const localization = document.documentElement.dataset.localizationStatus;
          return hasInternals && status === 'ready' && localization === 'ready';
        `),
      {
        timeoutMs,
        description: 'TauriBridge workspace hydration',
      },
    );
  }

  /** Invoke a typed `TauriBridge` command inside the live Tauri WebView. */
  async invoke<T>(command: string, args?: Record<string, unknown>): Promise<T> {
    const result = await this.client.executeAsyncScript<{
      ok: boolean;
      value?: T;
      error?: string;
    }>(
      `
        const [cmd, payload, done] = arguments;
        const invoke = window.__TAURI_INTERNALS__?.invoke;
        if (typeof invoke !== 'function') {
          done({ ok: false, error: 'window.__TAURI_INTERNALS__.invoke is unavailable' });
          return;
        }
        invoke(cmd, payload ?? undefined)
          .then((value) => done({ ok: true, value }))
          .catch((err) => done({ ok: false, error: err instanceof Error ? err.message : String(err) }));
      `,
      [command, args ?? null],
    );

    if (!result.ok) {
      throw new Error(`TauriBridge invoke('${command}') failed: ${result.error ?? 'unknown error'}`);
    }
    return result.value as T;
  }

  /** Subscribe inside the live WebView to real `TauriBridge` events emitted by Rust. */
  async observeBridgeEvents(events: string[]): Promise<void> {
    const result = await this.client.executeAsyncScript<{ ok: boolean; error?: string }>(
      `
        const [eventNames, done] = arguments;
        const internals = window.__TAURI_INTERNALS__;
        if (!internals || typeof internals.invoke !== 'function' || typeof internals.transformCallback !== 'function') {
          done({ ok: false, error: 'window.__TAURI_INTERNALS__ event bridge unavailable' });
          return;
        }
        window.__KENAR_NEVIS_E2E_EVENTS__ = [];
        Promise.all(
          eventNames.map((eventName) => {
            const handler = internals.transformCallback((evt) => {
              window.__KENAR_NEVIS_E2E_EVENTS__.push({ event: eventName, payload: evt?.payload ?? evt });
            });
            return internals.invoke('plugin:event|listen', {
              event: eventName,
              target: { kind: 'Any' },
              handler,
            });
          }),
        )
          .then(() => done({ ok: true }))
          .catch((err) => done({ ok: false, error: err instanceof Error ? err.message : String(err) }));
      `,
      [events],
    );
    if (!result.ok) {
      throw new Error(`Failed to observe TauriBridge events: ${result.error ?? 'unknown error'}`);
    }
  }

  /** Return all `TauriBridge` events captured since `observeBridgeEvents()`. */
  async getObservedBridgeEvents(): Promise<BridgeEventEntry[]> {
    const events = await this.client.executeScript<BridgeEventEntry[] | null>(
      'return window.__KENAR_NEVIS_E2E_EVENTS__ ?? [];',
    );
    return Array.isArray(events) ? events : [];
  }

  /** Read any runtime errors captured by the frontend diagnostics observer since boot. */
  async getRuntimeErrors(): Promise<RuntimeErrorEntry[]> {
    const errors = await this.client.executeScript<RuntimeErrorEntry[] | null>(
      'return window.__KENAR_NEVIS_RUNTIME_ERRORS__ ?? [];',
    );
    return Array.isArray(errors) ? errors : [];
  }

  /** Close the WebDriver session and terminate the driver + Tauri app process cleanly. */
  async close(): Promise<void> {
    const client = this.wdClient;
    this.wdClient = null;
    if (client) {
      try {
        await client.close();
      } catch {
        // Always continue shutting down the driver process on cleanup.
      }
    }

    const proc = this.driverProc;
    this.driverProc = null;
    if (proc) {
      await terminateProcess(proc);
    }
  }

  /** Terminate the current app instance and relaunch against the same isolated `dataDir`. Replaces `client`; any previously captured client points to a dead port (ECONNREFUSED). */
  async relaunch(): Promise<void> {
    await this.close();
    await this.startSession();
  }

  /** Close any active session/process and remove the temporary `dataDir` if owned by this handle. */
  async cleanup(): Promise<void> {
    await this.close();
    if (this.ownsDataDir) {
      fs.rmSync(this.dataDir, { recursive: true, force: true });
    }
  }
}

/** Playwright `test` fixture providing an isolated Tauri desktop app per test with automatic teardown. */
export const test = base.extend<{ tauriApp: TauriAppHandle }>({
  // Playwright requires an object destructuring pattern even when a fixture takes no dependencies.
  // oxlint-disable-next-line no-empty-pattern
  tauriApp: async ({}, use) => {
    const app = await TauriAppHandle.launch();
    try {
      await use(app);
    } finally {
      await app.cleanup();
    }
  },
});

export { expect } from '@playwright/test';
