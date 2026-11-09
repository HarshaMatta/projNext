import { invalid } from "./domain_error.ts";

let envSecret: string | undefined;
try {
  envSecret = Deno.env.get("NEXT_SYNC_CURSOR_SECRET");
} catch {
  // Permission denied in restricted test sandbox
}
const SYNC_SECRET = envSecret ?? "next-v2-incremental-sync-hmac-secret-32b";

function base64urlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.byteLength; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary)
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replaceAll("=", "");
}

function base64urlDecode(str: string): Uint8Array {
  let base64 = str.replaceAll("-", "+").replaceAll("_", "/");
  while (base64.length % 4 !== 0) base64 += "=";
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

async function getHmacKey(secret = SYNC_SECRET): Promise<CryptoKey> {
  return await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign", "verify"],
  );
}

export type CursorPayload = {
  v: 1;
  w: string;
  s: number;
  t: string;
};

export type PageTokenPayload = {
  v: 1;
  id: string;
  w: string;
  last: string;
  cutoff: number;
  exp: string;
};

export async function createSignedCursor(
  workspaceId: string,
  sequence: number,
  issuedAt?: string,
  secret = SYNC_SECRET,
): Promise<string> {
  const t = issuedAt ?? new Date().toISOString();
  const canonical = JSON.stringify({ s: sequence, t, v: 1, w: workspaceId });
  const key = await getHmacKey(secret);
  const sigBuffer = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(canonical),
  );
  const sig = base64urlEncode(new Uint8Array(sigBuffer));
  const full = JSON.stringify({ v: 1, w: workspaceId, s: sequence, t, sig });
  return base64urlEncode(new TextEncoder().encode(full));
}

export async function verifySignedCursor(
  token: string,
  secret = SYNC_SECRET,
): Promise<CursorPayload> {
  if (!token || typeof token !== "string") invalid();
  let parsed: Record<string, unknown>;
  try {
    const raw = new TextDecoder().decode(base64urlDecode(token));
    parsed = JSON.parse(raw);
  } catch {
    invalid();
  }
  if (
    parsed.v !== 1 ||
    typeof parsed.w !== "string" ||
    typeof parsed.s !== "number" ||
    !Number.isSafeInteger(parsed.s) ||
    parsed.s < 0 ||
    typeof parsed.t !== "string" ||
    typeof parsed.sig !== "string"
  ) {
    invalid();
  }
  const canonical = JSON.stringify({
    s: parsed.s,
    t: parsed.t,
    v: 1,
    w: parsed.w,
  });
  const key = await getHmacKey(secret);
  let validSig = false;
  try {
    validSig = await crypto.subtle.verify(
      "HMAC",
      key,
      new Uint8Array(base64urlDecode(parsed.sig as string)),
      new TextEncoder().encode(canonical),
    );
  } catch {
    validSig = false;
  }
  if (!validSig) invalid();
  return {
    v: 1,
    w: parsed.w as string,
    s: parsed.s as number,
    t: parsed.t as string,
  };
}

export async function createSignedPageToken(
  snapshotId: string,
  workspaceId: string,
  lastEntityId: string,
  cutoffSequence: number,
  expiresAt?: string,
  secret = SYNC_SECRET,
): Promise<string> {
  const exp = expiresAt ??
    new Date(Date.now() + 24 * 3600 * 1000).toISOString();
  const canonical = JSON.stringify({
    cutoff: cutoffSequence,
    exp,
    id: snapshotId,
    last: lastEntityId,
    v: 1,
    w: workspaceId,
  });
  const key = await getHmacKey(secret);
  const sigBuffer = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(canonical),
  );
  const sig = base64urlEncode(new Uint8Array(sigBuffer));
  const full = JSON.stringify({
    v: 1,
    id: snapshotId,
    w: workspaceId,
    last: lastEntityId,
    cutoff: cutoffSequence,
    exp,
    sig,
  });
  return base64urlEncode(new TextEncoder().encode(full));
}

export async function verifySignedPageToken(
  token: string,
  secret = SYNC_SECRET,
): Promise<PageTokenPayload> {
  if (!token || typeof token !== "string") invalid();
  let parsed: Record<string, unknown>;
  try {
    const raw = new TextDecoder().decode(base64urlDecode(token));
    parsed = JSON.parse(raw);
  } catch {
    invalid();
  }
  if (
    parsed.v !== 1 ||
    typeof parsed.id !== "string" ||
    typeof parsed.w !== "string" ||
    typeof parsed.last !== "string" ||
    typeof parsed.cutoff !== "number" ||
    !Number.isSafeInteger(parsed.cutoff) ||
    typeof parsed.exp !== "string" ||
    typeof parsed.sig !== "string"
  ) {
    invalid();
  }
  const canonical = JSON.stringify({
    cutoff: parsed.cutoff,
    exp: parsed.exp,
    id: parsed.id,
    last: parsed.last,
    v: 1,
    w: parsed.w,
  });
  const key = await getHmacKey(secret);
  let validSig = false;
  try {
    validSig = await crypto.subtle.verify(
      "HMAC",
      key,
      new Uint8Array(base64urlDecode(parsed.sig as string)),
      new TextEncoder().encode(canonical),
    );
  } catch {
    validSig = false;
  }
  if (!validSig) invalid();
  return {
    v: 1,
    id: parsed.id as string,
    w: parsed.w as string,
    last: parsed.last as string,
    cutoff: parsed.cutoff as number,
    exp: parsed.exp as string,
  };
}
