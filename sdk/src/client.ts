import * as http from "node:http";
import * as https from "node:https";
import { setTimeout as sleep } from "node:timers/promises";
import { ApiError, AuthError, ConnectionError, isTemporary, type TemporaryError, TimeoutError } from "./errors.js";
import type { Group, Info, Snapshot as AnySnapshot } from "./types.js";

const maxRetries = 2;
const longestWaitMs = 30_000;
const longestTimerMs = 2 ** 31 - 1; // Node.js fires longer timers at once

/** One reading, with the groups that were asked for. */
export type Snapshot<G extends Group = Group> = Required<Pick<AnySnapshot, "collectedAt" | G>>;

export interface ClientOptions {
  /** Address of the agent, such as `https://web-1.example.com:9443`. */
  url: string;
  /** Token of the agent. It may be `undefined` only so that `process.env` fits; the client then throws. */
  token: string | undefined;
  /** Time allowed for each try, in milliseconds. Default 5,000. */
  timeoutMs?: number;
  /** Certificates in PEM format to trust in place of the public ones, for your own certificate authority. */
  ca?: string | string[];
}

export interface RequestOptions {
  /** Cancels the request, which then rejects with the signal's reason. */
  signal?: AbortSignal | undefined;
}

export interface SnapshotOptions<G extends Group = Group> extends RequestOptions {
  /** Groups to read. Leave it out to read all of them. */
  include?: readonly G[] | undefined;
}

export interface WatchOptions<G extends Group = Group> extends SnapshotOptions<G> {
  /** Time from the start of one reading to the next, in milliseconds. Default 5,000, which is how often the agent has new values. */
  intervalMs?: number;
  /** Called when a reading failed for a reason that may pass. Watching goes on. */
  onError?: (error: TemporaryError) => void;
}

/** Reads one agent. For use on a server: in a browser, visitors could see the token. */
export class HostvitalsClient {
  readonly #base: string;
  readonly #token: string;
  readonly #timeoutMs: number;
  readonly #request: typeof http.request;
  readonly #options: https.RequestOptions;

  constructor({ url, token, timeoutMs = 5_000, ca }: ClientOptions) {
    const { protocol, origin, pathname, username, password, search, hash } = new URL(url);
    if (protocol !== "https:" && protocol !== "http:") throw new TypeError("url must start with https:// or http://");
    if (username || password || search || hash) throw new TypeError("url must hold only an address and a path");
    if (!token) throw new TypeError("token is missing");
    if (!/^[\x21-\x7e]+$/.test(token)) throw new TypeError("token has a space, a line break or another character it cannot have");
    checkMilliseconds("timeoutMs", timeoutMs);

    const secure = protocol === "https:";
    this.#base = origin + pathname.replace(/\/+$/, "");
    this.#token = token;
    this.#timeoutMs = timeoutMs;
    this.#request = secure ? https.request : http.request;
    this.#options = secure
      ? // Set here so that NODE_TLS_REJECT_UNAUTHORIZED=0 cannot turn the check off.
        { agent: new https.Agent({ keepAlive: true, rejectUnauthorized: true, ...(ca && { ca }) }) }
      : { agent: new http.Agent({ keepAlive: true }) };
  }

  /** Describes the server and the agent. */
  info({ signal }: RequestOptions = {}): Promise<Info> {
    return this.#get("/v1/info", signal);
  }

  /** Reads the current values. */
  snapshot<const G extends Group = Group>({ include, signal }: SnapshotOptions<G> = {}): Promise<Snapshot<G>> {
    const query = include ? `?include=${include.map(encodeURIComponent).join(",")}` : "";
    return this.#get(`/v1/snapshot${query}`, signal);
  }

  /**
   * Reads the current values again and again, one request at a time, until the loop is left or `signal` is aborted.
   * It throws when trying again would not help, such as when the token is wrong.
   */
  async *watch<const G extends Group = Group>(options: WatchOptions<G> = {}): AsyncGenerator<Snapshot<G>, void, void> {
    const { include, intervalMs = 5_000, onError, signal } = options;
    checkMilliseconds("intervalMs", intervalMs);

    while (!signal?.aborted) {
      const next = performance.now() + intervalMs;
      let snapshot: Snapshot<G> | undefined;
      try {
        snapshot = await this.snapshot({ include, signal });
      } catch (error) {
        if (signal?.aborted) return;
        if (!isTemporary(error)) throw error;
        onError?.(error);
      }
      if (snapshot) yield snapshot;
      await pause(next - performance.now(), signal);
    }
  }

  async #get<T>(path: string, signal: AbortSignal | undefined): Promise<T> {
    for (let retries = 0; ; retries++) {
      signal?.throwIfAborted();
      try {
        return (await this.#try(path, signal)) as T;
      } catch (error) {
        if (signal?.aborted || !isTemporary(error) || retries === maxRetries) throw error;
        const asked = error instanceof ApiError ? error.retryAfterMs : undefined;
        if (asked !== undefined && asked > longestWaitMs) throw error;
        // Without a time from the agent, wait 250 ms and then 500 ms, spread out so that clients do not return together.
        await pause(asked ?? 250 * 2 ** retries * (0.75 + Math.random() / 2), signal);
      }
    }
  }

  #try(path: string, signal: AbortSignal | undefined): Promise<unknown> {
    return new Promise((resolve, reject) => {
      const headers = { Accept: "application/json", Authorization: `Bearer ${this.#token}` };
      const request = this.#request(this.#base + path, { ...this.#options, headers, ...(signal && { signal }) }, (response) => {
        const chunks: Buffer[] = [];
        response.on("data", (chunk: Buffer) => chunks.push(chunk));
        response.on("error", fail);
        response.on("end", () => {
          clearTimeout(timer);
          try {
            resolve(this.#read(response, Buffer.concat(chunks).toString()));
          } catch (error) {
            reject(error);
          }
        });
      });
      const timer = setTimeout(
        () => request.destroy(new TimeoutError(`${this.#base} did not answer within ${this.#timeoutMs} ms`)),
        this.#timeoutMs,
      );
      const fail = (error: NodeJS.ErrnoException) => {
        clearTimeout(timer);
        if (signal?.aborted) reject(signal.reason);
        else if (error instanceof TimeoutError) reject(error);
        else reject(new ConnectionError(`Cannot connect to ${this.#base}: ${error.message || error.code}`, { cause: error }));
      };
      request.on("error", fail);
      request.end();
    });
  }

  #read({ statusCode = 0, headers }: http.IncomingMessage, text: string): unknown {
    if (statusCode === 401) throw new AuthError(`${this.#base} did not accept the token`);
    let body: any;
    try {
      body = JSON.parse(text);
    } catch {
      // Handled below: an agent always sends JSON.
    }
    if (statusCode === 200 && typeof body === "object" && body !== null) return body;

    const code = typeof body?.error?.code === "string" ? body.error.code : "unknown";
    const reason = code === "unknown" ? "This does not look like an agent" : `${code}: ${body.error.message}`;
    throw new ApiError(`${this.#base} answered ${statusCode}. ${reason}`, statusCode, code, readRetryAfter(headers["retry-after"]));
  }
}

/** Reads seconds, which agents send, or a date, which some proxies send. */
function readRetryAfter(value: string | undefined): number | undefined {
  if (value === undefined) return undefined;
  const wait = /^\d+$/.test(value) ? Number(value) * 1_000 : Date.parse(value) - Date.now();
  return Number.isNaN(wait) ? undefined : Math.max(0, wait);
}

/** Waits, or returns early when the signal is aborted. The caller checks the signal. */
async function pause(milliseconds: number, signal: AbortSignal | undefined): Promise<void> {
  await sleep(Math.max(0, milliseconds), undefined, signal && { signal }).catch(() => {});
}

function checkMilliseconds(name: string, value: number): void {
  if (!(value > 0 && value <= longestTimerMs)) throw new RangeError(`${name} must be more than 0 and at most ${longestTimerMs}`);
}
