export const ELEMENT_KEY = 'element-6066-11e4-a52e-4f735466cecf';

export type W3cLocatorStrategy = 'css selector' | 'xpath' | 'tag name';

export interface WaitOptions {
  timeoutMs?: number;
  intervalMs?: number;
  description?: string;
}

export interface ElementRect {
  x: number;
  y: number;
  width: number;
  height: number;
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

  async findElements(selector: string, using: W3cLocatorStrategy = 'css selector'): Promise<string[]> {
    const raw = await this.request<Array<Record<string, unknown>>>('POST', '/elements', {
      using,
      value: selector,
    });
    return Array.isArray(raw) ? raw.map(extractElementId) : [];
  }

  async findElementFrom(
    parentElementId: string,
    selector: string,
    using: W3cLocatorStrategy = 'css selector',
  ): Promise<string> {
    const raw = await this.request<Record<string, unknown>>(
      'POST',
      `/element/${encodeURIComponent(parentElementId)}/element`,
      { using, value: selector },
    );
    return extractElementId(raw);
  }

  async click(elementId: string): Promise<void> {
    await this.request('POST', `/element/${encodeURIComponent(elementId)}/click`, {});
  }

  async clear(elementId: string): Promise<void> {
    await this.request('POST', `/element/${encodeURIComponent(elementId)}/clear`, {});
  }

  async sendKeys(elementId: string, text: string): Promise<void> {
    await this.request('POST', `/element/${encodeURIComponent(elementId)}/value`, { text });
  }

  private async setControlValue(
    elementId: string,
    prototypeName: 'HTMLSelectElement' | 'HTMLInputElement',
    value: string,
  ): Promise<void> {
    await this.executeScript(
      `
        const [el, protoName, nextValue] = arguments;
        const proto = window[protoName]?.prototype;
        const setter = proto ? Object.getOwnPropertyDescriptor(proto, 'value')?.set : undefined;
        if (setter) {
          setter.call(el, nextValue);
        } else {
          el.value = nextValue;
        }
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      `,
      [{ [ELEMENT_KEY]: elementId }, prototypeName, value],
    );
  }

  async selectOptionByValue(selectElementId: string, value: string): Promise<void> {
    await this.findElementFrom(selectElementId, `option[value="${value}"]`);
    await this.setControlValue(selectElementId, 'HTMLSelectElement', value);
  }

  async setInputValue(inputElementId: string, value: string): Promise<void> {
    await this.setControlValue(inputElementId, 'HTMLInputElement', value);
  }

  async getText(elementId: string): Promise<string> {
    return this.request<string>('GET', `/element/${encodeURIComponent(elementId)}/text`);
  }

  async getAttribute(elementId: string, name: string): Promise<string | null> {
    return this.request<string | null>(
      'GET',
      `/element/${encodeURIComponent(elementId)}/attribute/${encodeURIComponent(name)}`,
    );
  }

  async getProperty<T = unknown>(elementId: string, name: string): Promise<T> {
    return this.request<T>(
      'GET',
      `/element/${encodeURIComponent(elementId)}/property/${encodeURIComponent(name)}`,
    );
  }

  async isDisplayed(elementId: string): Promise<boolean> {
    return this.request<boolean>('GET', `/element/${encodeURIComponent(elementId)}/displayed`);
  }

  async getViewportRect(elementId: string): Promise<ElementRect> {
    return this.executeScript<ElementRect>(
      `
        const el = arguments[0];
        el.scrollIntoView({ block: 'center', inline: 'center' });
        const rect = el.getBoundingClientRect();
        return { x: rect.left, y: rect.top, width: rect.width, height: rect.height };
      `,
      [{ [ELEMENT_KEY]: elementId }],
    );
  }

  async performActions(actions: unknown[]): Promise<void> {
    await this.request('POST', '/actions', { actions });
  }

  async releaseActions(): Promise<void> {
    await this.request('DELETE', '/actions');
  }

  /** Perform a real W3C WebDriver pointer drag from `elementId`'s center by `(deltaX, deltaY)` px. */
  async dragBy(elementId: string, deltaX: number, deltaY: number): Promise<void> {
    const rect = await this.getViewportRect(elementId);
    const startX = Math.round(rect.x + rect.width / 2);
    const startY = Math.round(rect.y + rect.height / 2);
    const endX = Math.round(startX + deltaX);
    const endY = Math.round(startY + deltaY);
    const midX = Math.round((startX + endX) / 2);
    const midY = Math.round((startY + endY) / 2);

    try {
      await this.performActions([
        {
          type: 'pointer',
          id: 'mouse',
          parameters: { pointerType: 'mouse' },
          actions: [
            { type: 'pointerMove', duration: 0, origin: 'viewport', x: startX, y: startY },
            { type: 'pointerDown', button: 0 },
            { type: 'pointerMove', duration: 25, origin: 'viewport', x: midX, y: midY },
            { type: 'pointerMove', duration: 25, origin: 'viewport', x: endX, y: endY },
            { type: 'pointerUp', button: 0 },
          ],
        },
      ]);
    } finally {
      await this.releaseActions().catch(() => {});
    }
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
