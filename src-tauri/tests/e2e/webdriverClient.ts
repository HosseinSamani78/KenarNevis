export const ELEMENT_KEY = 'element-6066-11e4-a52e-4f735466cecf';

export type W3cLocatorStrategy = 'css selector' | 'xpath' | 'tag name';

export interface WaitOptions {
  timeoutMs?: number;
  intervalMs?: number;
  description?: string;
}

/** Error raised when a W3C WebDriver endpoint returns an error payload or unexpected status. */
export class WebDriverError extends Error {
  readonly status: number;
  readonly errorCode: string;

  constructor(status: number, errorCode: string, message: string) {
    super(`WebDriver ${errorCode} (HTTP ${status}): ${message}`);
    this.name = 'WebDriverError';
    this.status = status;
    this.errorCode = errorCode;
  }
}

interface RawWebDriverPayload<T = unknown> {
  value?: T & { error?: string; message?: string };
  sessionId?: string;
}

function extractElementId(raw: unknown): string {
  if (raw && typeof raw === 'object' && ELEMENT_KEY in raw) {
    const id = (raw as Record<string, unknown>)[ELEMENT_KEY];
    if (typeof id === 'string' && id.length > 0) {
      return id;
    }
  }
  throw new Error(`Invalid WebDriver element reference: ${JSON.stringify(raw)}`);
}

async function parseWebDriverJson<T>(res: Response, method: string, endpoint: string): Promise<T> {
  const text = await res.text();
  let parsed: RawWebDriverPayload<T> = {};
  if (text.length > 0) {
    try {
      parsed = JSON.parse(text) as RawWebDriverPayload<T>;
    } catch {
      throw new WebDriverError(res.status, 'invalid response', `${method} ${endpoint}: ${text}`);
    }
  }

  const val = parsed.value;
  if (!res.ok || (val && typeof val === 'object' && 'error' in val && typeof val.error === 'string')) {
    const code =
      val && typeof val === 'object' && typeof val.error === 'string'
        ? val.error
        : `http_${res.status}`;
    const msg =
      val && typeof val === 'object' && typeof val.message === 'string'
        ? val.message
        : text || res.statusText;
    throw new WebDriverError(res.status, code, msg);
  }

  return val !== undefined ? val : (parsed as unknown as T);
}

/** Lightweight W3C WebDriver HTTP client over Node fetch for Tauri WebView automation. */
export class WebDriverClient {
  readonly baseUrl: string;
  readonly sessionId: string;
  private closed = false;

  private constructor(baseUrl: string, sessionId: string) {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    this.sessionId = sessionId;
  }

  /** Probe a running WebDriver server's `/status` endpoint. */
  static async checkStatus(baseUrl: string): Promise<boolean> {
    try {
      const res = await fetch(`${baseUrl.replace(/\/+$/, '')}/status`);
      return res.ok;
    } catch {
      return false;
    }
  }

  /** Create a new W3C WebDriver session with the supplied capabilities. */
  static async connect(
    baseUrl: string,
    capabilities: Record<string, unknown>,
  ): Promise<WebDriverClient> {
    const normalizedBase = baseUrl.replace(/\/+$/, '');
    const res = await fetch(`${normalizedBase}/session`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ capabilities }),
    });

    const data = await parseWebDriverJson<{ sessionId?: string }>(res, 'POST', '/session');
    const sessionId =
      typeof data === 'object' && data !== null && typeof data.sessionId === 'string'
        ? data.sessionId
        : undefined;

    if (!sessionId) {
      throw new Error(`WebDriver POST /session did not return sessionId: ${JSON.stringify(data)}`);
    }

    return new WebDriverClient(normalizedBase, sessionId);
  }

  private async request<T>(method: string, path: string, body?: unknown): Promise<T> {
    const url = `${this.baseUrl}/session/${encodeURIComponent(this.sessionId)}${path}`;
    const res = await fetch(url, {
      method,
      headers: body !== undefined ? { 'Content-Type': 'application/json' } : undefined,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    return parseWebDriverJson<T>(res, method, path);
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    const res = await fetch(`${this.baseUrl}/session/${encodeURIComponent(this.sessionId)}`, {
      method: 'DELETE',
    });
    if (!res.ok) {
      await parseWebDriverJson(res, 'DELETE', `/session/${this.sessionId}`);
    }
  }

  async getTitle(): Promise<string> {
    return this.request<string>('GET', '/title');
  }

  async findElement(selector: string, using: W3cLocatorStrategy = 'css selector'): Promise<string> {
    const raw = await this.request<Record<string, unknown>>('POST', '/element', {
      using,
      value: selector,
    });
    return extractElementId(raw);
  }

  async click(elementId: string): Promise<void> {
    await this.request('POST', `/element/${encodeURIComponent(elementId)}/click`, {});
  }

  async isDisplayed(elementId: string): Promise<boolean> {
    return this.request<boolean>('GET', `/element/${encodeURIComponent(elementId)}/displayed`);
  }

  async executeScript<T>(script: string, args: unknown[] = []): Promise<T> {
    return this.request<T>('POST', '/execute/sync', { script, args });
  }

  async executeAsyncScript<T>(script: string, args: unknown[] = []): Promise<T> {
    return this.request<T>('POST', '/execute/async', { script, args });
  }

  /** Poll `predicate` until it returns a truthy non-null value or throws on timeout. */
  async waitFor<T>(
    predicate: () => Promise<T | null | undefined | false>,
    options: WaitOptions = {},
  ): Promise<T> {
    const timeoutMs = options.timeoutMs ?? 15_000;
    const intervalMs = options.intervalMs ?? 100;
    const description = options.description ?? 'condition';
    const deadline = Date.now() + timeoutMs;
    let lastError: unknown;

    while (Date.now() < deadline) {
      try {
        const value = await predicate();
        if (value !== null && value !== undefined && value !== false) {
          return value;
        }
        lastError = undefined;
      } catch (err) {
        lastError = err;
      }
      await new Promise((resolve) => setTimeout(resolve, intervalMs));
    }

    const detail = lastError instanceof Error ? `: ${lastError.message}` : '';
    throw new Error(`Timed out after ${timeoutMs}ms waiting for ${description}${detail}`);
  }
}
