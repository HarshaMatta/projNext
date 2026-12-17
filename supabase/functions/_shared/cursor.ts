import { AuthorizationError, type AuthorizedAccess } from "./auth.ts";
import { DomainError, invalid } from "./domain_error.ts";

type Scope = Pick<
  AuthorizedAccess,
  | "subjectUserId"
  | "workspaceId"
  | "connectionId"
  | "grantVersion"
  | "projectScope"
>;
type KeyRing = { current: string; previous?: string };

export function cursorScope(access: Scope, entityTypes: readonly string[] = ["task"], planning = false) {
  return {
    w: access.workspaceId,
    subject: access.subjectUserId,
    connection: access.connectionId,
    grant: access.grantVersion,
    filter: JSON.stringify([
      entityTypes.length === 1 && entityTypes[0] === "task" ? "task" : [...entityTypes].sort(),
      access.projectScope.allOwned,
      access.projectScope.includeInbox,
      [...access.projectScope.projectIds].sort(),
      ...(planning ? [1] : []),
    ]),
  };
}
type Binding = ReturnType<typeof cursorScope>;

function configuredKeys(): KeyRing {
  const current = Deno.env.get("NEXT_SYNC_CURSOR_SECRET");
  const previous = Deno.env.get("NEXT_SYNC_CURSOR_PREVIOUS_SECRET");
  if (!current || current.length < 32 || (previous && previous.length < 32)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  return { current, previous };
}

function encode(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll(
    "/",
    "_",
  ).replaceAll("=", "");
}

function decode(value: string): Uint8Array<ArrayBuffer> {
  try {
    return Uint8Array.from(
      atob(value.replaceAll("-", "+").replaceAll("_", "/")),
      (c) => c.charCodeAt(0),
    );
  } catch {
    invalid();
  }
}

async function key(secret: string) {
  return await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign", "verify"],
  );
}

type Position =
  | { kind: "changes"; s: number; t: string }
  | { kind: "snapshot"; id: string; last: string; cutoff: number };
async function sign(binding: Binding, position: Position, keys: KeyRing) {
  const data = new TextEncoder().encode(
    JSON.stringify({ ...binding, ...position }),
  );
  const sig = await crypto.subtle.sign("HMAC", await key(keys.current), data);
  return encode(data) + "." + encode(new Uint8Array(sig));
}

function expired(): never {
  throw new DomainError(410, {
    code: "cursor_expired",
    snapshotRequired: true,
    message: "Obtain a fresh scoped snapshot",
  });
}

async function verify(
  token: string,
  kind: Position["kind"],
  binding: Binding,
  keys: KeyRing,
) {
  const parts = token.split(".");
  if (parts.length === 1) {
    // Existing clients may still hold v1 positions. Restart only; never consume their offsets.
    try {
      if (JSON.parse(new TextDecoder().decode(decode(token)))?.v === 1) {
        expired();
      }
    } catch (error) {
      if (error instanceof DomainError && error.status === 410) throw error;
    }
    invalid();
  }
  if (parts.length !== 2) invalid();
  const data = decode(parts[0]), signature = decode(parts[1]);
  const verifies = async (secret: string) =>
    await crypto.subtle.verify("HMAC", await key(secret), signature, data);
  if (
    !await verifies(keys.current) &&
    !(keys.previous && await verifies(keys.previous))
  ) {
    // Never trust the offset. A client holding a retired signature must
    // request a new snapshot under its current authenticated scope.
    if (kind === "changes") {
      throw new DomainError(400, {
        code: "invalid_request",
        message: "Invalid sync cursor",
        snapshotRequired: true,
        retryable: false,
      });
    }
    invalid();
  }
  const payload = JSON.parse(new TextDecoder().decode(data)) as
    & Binding
    & Position;
  if (payload.kind !== kind) invalid();
  if (
    payload.w !== binding.w || payload.subject !== binding.subject ||
    payload.connection !== binding.connection
  ) {
    throw new AuthorizationError("forbidden", 403);
  }
  if (payload.grant !== binding.grant || payload.filter !== binding.filter) {
    expired();
  }
  return payload;
}

export function createSignedCursor(
  binding: Binding,
  sequence: number,
  issuedAt = new Date().toISOString(),
  keys = configuredKeys(),
) {
  return sign(binding, { kind: "changes", s: sequence, t: issuedAt }, keys);
}

export async function verifySignedCursor(
  token: string,
  binding: Binding,
  keys = configuredKeys(),
) {
  const payload = await verify(token, "changes", binding, keys);
  if (payload.kind !== "changes") invalid();
  return payload;
}

export function createSignedPageToken(
  id: string,
  binding: Binding,
  last: string,
  cutoff: number,
  keys = configuredKeys(),
) {
  return sign(binding, { kind: "snapshot", id, last, cutoff }, keys);
}

export async function verifySignedPageToken(
  token: string,
  binding: Binding,
  keys = configuredKeys(),
) {
  const payload = await verify(token, "snapshot", binding, keys);
  if (payload.kind !== "snapshot") invalid();
  return payload;
}
