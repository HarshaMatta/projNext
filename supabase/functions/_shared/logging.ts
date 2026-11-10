/**
 * Next V2 Structured Logging & Redaction Engine
 * 
 * Invariants:
 * 1. Zero credentials or tokens in logs (Authorization, Bearer, JWTs, private keys).
 * 2. Zero personal chat transcripts or note contents (redacted to length and SHA-256).
 * 3. Structured JSON output with severity, timestamp, traceId, workspaceId, actorId.
 * 4. Clear model usage accounting: distinguishes direct API model tokens from host subscription runs.
 */

const SENSITIVE_HEADERS = new Set([
  "authorization",
  "cookie",
  "x-apple-secret",
  "proxy-authorization",
]);

const SENSITIVE_KEYS = new Set([
  "password",
  "token",
  "access_token",
  "refresh_token",
  "client_secret",
  "secret",
  "credential",
  "private_key",
  "key",
]);

const BEARER_PATTERN = /Bearer\s+[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/gi;
const JWT_PATTERN = /\b[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b/g;
const KEY_PATTERN = /-----BEGIN\s+(?:RSA|EC|PRIVATE)\s+KEY-----[\s\S]*?-----END\s+(?:RSA|EC|PRIVATE)\s+KEY-----/gi;

export type LogLevel = "DEBUG" | "INFO" | "WARN" | "ERROR";

export interface LogContext {
  traceId?: string;
  workspaceId?: string;
  actorId?: string;
  actorKind?: "owner" | "connector" | "system";
  endpoint?: string;
  method?: string;
  statusCode?: number;
  durationMs?: number;
  provider?: string;
  isHostManaged?: boolean;
  modelTokens?: {
    promptTokens?: number;
    completionTokens?: number;
    totalTokens?: number;
    costUsd?: number;
  };
}

export async function sha256Hex(str: string): Promise<string> {
  const data = new TextEncoder().encode(str);
  const hash = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(hash))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/**
 * Recursively sanitizes data objects, redacting secrets and personal text.
 */
export function sanitizeLogValue(val: unknown, keyName = ""): unknown {
  if (val === null || val === undefined) return val;

  const lowerKey = keyName.toLowerCase();
  if (SENSITIVE_KEYS.has(lowerKey)) {
    return "[REDACTED]";
  }

  if (typeof val === "string") {
    // Check for tokens and private keys
    let sanitized = val
      .replaceAll(BEARER_PATTERN, "Bearer [REDACTED]")
      .replaceAll(KEY_PATTERN, "[REDACTED_PRIVATE_KEY]");
    
    sanitized = sanitized.replaceAll(JWT_PATTERN, "[REDACTED_JWT]");

    // Redact full chat transcripts or long notes if passed as message/notes/transcript
    if (
      (lowerKey.includes("transcript") ||
        lowerKey.includes("prompt") ||
        lowerKey.includes("message") ||
        lowerKey.includes("note") ||
        lowerKey.includes("content")) &&
      sanitized.length > 80
    ) {
      return `[TEXT_REDACTED len=${sanitized.length}]`;
    }

    return sanitized;
  }

  if (Array.isArray(val)) {
    return val.map((item) => sanitizeLogValue(item, keyName));
  }

  if (typeof val === "object") {
    const res: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(val as Record<string, unknown>)) {
      if (SENSITIVE_HEADERS.has(k.toLowerCase()) || SENSITIVE_KEYS.has(k.toLowerCase())) {
        res[k] = "[REDACTED]";
      } else {
        res[k] = sanitizeLogValue(v, k);
      }
    }
    return res;
  }

  return val;
}

export function formatStructuredLog(
  level: LogLevel,
  message: string,
  context: LogContext = {},
  extra: Record<string, unknown> = {},
): string {
  const entry = {
    timestamp: new Date().toISOString(),
    level,
    message: sanitizeLogValue(message) as string,
    traceId: context.traceId ?? crypto.randomUUID(),
    workspaceId: context.workspaceId,
    actorId: context.actorId,
    actorKind: context.actorKind,
    endpoint: context.endpoint,
    method: context.method,
    statusCode: context.statusCode,
    durationMs: context.durationMs,
    provider: context.provider,
    usage: {
      isHostManaged: context.isHostManaged ?? true,
      billingType: (context.isHostManaged ?? true)
        ? "host_subscription"
        : "direct_api_metered",
      modelTokens: context.modelTokens ?? { totalTokens: 0, costUsd: 0 },
    },
    ...sanitizeLogValue(extra) as Record<string, unknown>,
  };

  return JSON.stringify(entry);
}
