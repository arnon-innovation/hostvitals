/** Every error that comes from talking to an agent. No message contains the token. */
export abstract class AgentError extends Error {}

/** The agent did not accept the token. */
export class AuthError extends AgentError {
  override readonly name = "AuthError";
}

/** The agent could not be reached, its certificate is not trusted, or the connection broke. */
export class ConnectionError extends AgentError {
  override readonly name = "ConnectionError";
}

/** The agent did not answer in time. */
export class TimeoutError extends AgentError {
  override readonly name = "TimeoutError";
}

/** The agent, or a proxy in front of it, answered with an error. */
export class ApiError extends AgentError {
  override readonly name = "ApiError";
  /** HTTP status. */
  readonly status: number;
  /** Stable name for the error, such as `rate_limited`. `unknown` if the answer did not come from an agent. */
  readonly code: string;
  /** How long the agent asked to wait, if it did. */
  readonly retryAfterMs: number | undefined;

  constructor(message: string, status: number, code: string, retryAfterMs?: number) {
    super(message);
    this.status = status;
    this.code = code;
    this.retryAfterMs = retryAfterMs;
  }
}

export type TemporaryError = ConnectionError | TimeoutError | ApiError;

/** Whether the same request could work later. */
export function isTemporary(error: unknown): error is TemporaryError {
  if (error instanceof ApiError) return error.status === 429 || error.status >= 500;
  return error instanceof ConnectionError || error instanceof TimeoutError;
}
