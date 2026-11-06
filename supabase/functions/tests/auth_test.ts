import {
  createLocalJWKSet,
  exportJWK,
  generateKeyPair,
  type JWTPayload,
  SignJWT,
} from "jose";
import {
  type AccessRequest,
  AuthorizationError,
  type AuthStore,
  type AuthTransaction,
  type ConnectionRecord,
  createAuthenticator,
  type ResourceRecord,
  type SessionRecord,
  type VerifiedIdentity,
  type WorkspaceRecord,
} from "../_shared/auth.ts";

const NOW = 1_793_808_000;
const ISSUER = "https://synthetic-project.example.invalid/auth/v1";
const A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const OWNER_SESSION = "10000000-0000-4000-8000-000000000001";
const OTHER_SESSION = "10000000-0000-4000-8000-000000000002";
const CONNECTOR_SESSION = "20000000-0000-4000-8000-000000000001";
const CLIENT = "https://client.example.invalid/metadata.json";
function assert(value: unknown, message = "Assertion failed"): asserts value {
  if (!value) throw new Error(message);
}
function equal(actual: unknown, expected: unknown) {
  assert(
    JSON.stringify(actual) === JSON.stringify(expected),
    `${JSON.stringify(actual)} != ${JSON.stringify(expected)}`,
  );
}
async function denies(
  fn: () => Promise<unknown>,
  code?: string,
  status?: number,
) {
  let error: unknown;
  try {
    await fn();
  } catch (caught) {
    error = caught;
  }
  assert(
    error instanceof AuthorizationError,
    "Expected sanitized AuthorizationError",
  );
  if (code) equal(error.code, code);
  if (status) equal(error.status, status);
  return error;
}
const signingKeys = (async () => {
  const ec = await generateKeyPair("ES256");
  const rsa = await generateKeyPair("RS256", { modulusLength: 2048 });
  const attacker = await generateKeyPair("ES256");
  const ecJwk = {
    ...await exportJWK(ec.publicKey),
    kid: "ec-current",
    alg: "ES256",
    use: "sig",
  };
  const rsaJwk = {
    ...await exportJWK(rsa.publicKey),
    kid: "rsa-current",
    alg: "RS256",
    use: "sig",
  };
  return {
    ec,
    rsa,
    attacker,
    resolver: createLocalJWKSet({ keys: [ecJwk, rsaJwk] }),
  };
})();
async function token(
  overrides: Record<string, unknown> = {},
  alg: "ES256" | "RS256" = "ES256",
  attacker = false,
  kid?: string,
) {
  const keys = await signingKeys;
  const payload = {
    iss: ISSUER,
    aud: "authenticated",
    sub: A,
    role: "authenticated",
    session_id: OWNER_SESSION,
    iat: NOW - 5,
    exp: NOW + 300,
    ...overrides,
  } as JWTPayload;
  const key = attacker
    ? keys.attacker.privateKey
    : alg === "ES256"
    ? keys.ec.privateKey
    : keys.rsa.privateKey;
  return await new SignJWT(payload).setProtectedHeader({
    alg,
    kid: kid ?? (alg === "ES256" ? "ec-current" : "rsa-current"),
  }).sign(key);
}
const request = (jwt: string, body?: unknown) =>
  new Request("https://api.example.invalid/v2/tasks", {
    method: body === undefined ? "GET" : "POST",
    headers: {
      authorization: `Bearer ${jwt}`,
      "content-type": "application/json",
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
class MemoryStore implements AuthStore {
  sessions = new Map<string, SessionRecord>([
    [OWNER_SESSION, {
      id: OWNER_SESSION,
      subjectUserId: A,
      clientId: null,
      revokedAt: null,
      expiresAt: null,
    }],
    [OTHER_SESSION, {
      id: OTHER_SESSION,
      subjectUserId: B,
      clientId: null,
      revokedAt: null,
      expiresAt: null,
    }],
    [CONNECTOR_SESSION, {
      id: CONNECTOR_SESSION,
      subjectUserId: A,
      clientId: CLIENT,
      revokedAt: null,
      expiresAt: null,
    }],
  ]);
  workspaces = new Map<string, WorkspaceRecord>([[A, {
    id: "workspace-a",
    ownerUserId: A,
  }], [B, { id: "workspace-b", ownerUserId: B }]]);
  connection: ConnectionRecord = {
    id: "connection-a",
    subjectUserId: A,
    workspaceId: "workspace-a",
    clientId: CLIENT,
    status: "active",
    revokedAt: null,
    grantVersion: 1,
    capabilities: ["read", "routine_write", "submit_proposals"],
    projectIds: ["project-a"],
    includeInbox: false,
  };
  resources = new Map<string, ResourceRecord>([
    ["project-a", {
      id: "project-a",
      workspaceId: "workspace-a",
      entityType: "project",
      projectId: null,
    }],
    ["project-a2", {
      id: "project-a2",
      workspaceId: "workspace-a",
      entityType: "project",
      projectId: null,
    }],
    ["project-b", {
      id: "project-b",
      workspaceId: "workspace-b",
      entityType: "project",
      projectId: null,
    }],
    ["task-a", {
      id: "task-a",
      workspaceId: "workspace-a",
      entityType: "task",
      projectId: "project-a",
    }],
    ["task-a2", {
      id: "task-a2",
      workspaceId: "workspace-a",
      entityType: "task",
      projectId: "project-a2",
    }],
    ["task-b", {
      id: "task-b",
      workspaceId: "workspace-b",
      entityType: "task",
      projectId: "project-b",
    }],
    ["task-inbox", {
      id: "task-inbox",
      workspaceId: "workspace-a",
      entityType: "task",
      projectId: null,
    }],
    ["session-a2", {
      id: "session-a2",
      workspaceId: "workspace-a",
      entityType: "work_session",
      projectId: "project-a",
      taskId: "task-a2",
    }],
  ]);
  localIdentities: unknown[] = [];
  callbacks = 0;
  tail = Promise.resolve();
  async transaction<T>(body: (tx: AuthTransaction) => Promise<T>): Promise<T> {
    const previous = this.tail;
    let release!: () => void;
    this.tail = new Promise<void>((resolve) => {
      release = resolve;
    });
    await previous;
    try {
      return await body({
        lockSession: (id) => Promise.resolve(this.sessions.get(id) ?? null),
        getWorkspaceOwnedBy: (subject) =>
          Promise.resolve(this.workspaces.get(subject) ?? null),
        lockConnection: (subject, client) =>
          Promise.resolve(
            this.connection.subjectUserId === subject &&
              this.connection.clientId === client
              ? this.connection
              : null,
          ),
        getResource: (id) => Promise.resolve(this.resources.get(id) ?? null),
        setLocalIdentity: (identity) => {
          this.localIdentities.push(identity);
          return Promise.resolve();
        },
      });
    } finally {
      release();
    }
  }
}
async function setup() {
  const store = new MemoryStore();
  let currentTime = NOW;
  const auth = createAuthenticator({
    issuer: ISSUER,
    audiences: ["authenticated"],
    keyResolver: (await signingKeys).resolver,
    now: () => currentTime,
  }, store);
  const access = async (
    identity: VerifiedIdentity,
    input: AccessRequest = { action: "read", resourceIds: ["task-a"] },
  ) =>
    await auth.withAuthorization(identity, input, (principal) => {
      store.callbacks++;
      return Promise.resolve(principal);
    });
  return {
    store,
    auth,
    access,
    advance: (seconds: number) => {
      currentTime += seconds;
    },
  };
}
async function connector(auth: ReturnType<typeof createAuthenticator>) {
  return await auth.authenticate(
    request(await token({ client_id: CLIENT, session_id: CONNECTOR_SESSION })),
  );
}

Deno.test("ES256 and RS256 actually signed tokens verify and derive owner identity", async () => {
  for (const alg of ["ES256", "RS256"] as const) {
    const { auth, access, store } = await setup();
    const principal = await access(
      await auth.authenticate(request(await token({}, alg))),
    );
    equal(principal.subjectUserId, A);
    equal(principal.actorKind, "owner");
    equal(principal.workspaceId, "workspace-a");
    equal(store.localIdentities, [{
      subjectUserId: A,
      workspaceId: "workspace-a",
    }]);
  }
});
Deno.test("signature tampering cannot reach an authorized callback", async () => {
  const { auth, store } = await setup();
  const attack = await token({}, "ES256", true);
  await denies(() => auth.authenticate(request(attack)), "invalid_token", 401);
  equal(store.callbacks, 0);
});

for (
  const [name, overrides] of [
    ["wrong issuer", { iss: "https://attacker.example.invalid/auth/v1" }],
    ["wrong audience", { aud: "another-service" }],
    ["expired token", { exp: NOW }],
    ["future not-before", { nbf: NOW + 1 }],
    ["future issued-at", { iat: NOW + 1 }],
    ["overlong lifetime", { exp: NOW + 7200 }],
    ["non-user service role", { role: "service_role" }],
    ["malformed user subject", { sub: "workspace-b" }],
    ["missing session identity", { session_id: undefined }],
  ] as const
) {
  Deno.test(`${name} is denied before database context`, async () => {
    const { auth, store } = await setup();
    await denies(
      async () => auth.authenticate(request(await token(overrides))),
      "invalid_token",
      401,
    );
    equal(store.localIdentities.length, 0);
  });
}
Deno.test("unknown signing key is not selected by token URL or fallback", async () => {
  const { auth } = await setup();
  await denies(
    async () =>
      auth.authenticate(
        request(await token({}, "ES256", false, "unknown-kid")),
      ),
    "invalid_token",
    401,
  );
});
Deno.test("unsigned and malformed authorization headers are denied", async () => {
  const { auth } = await setup();
  for (
    const value of [
      "",
      "Bearer a.b.",
      "Basic abc",
      "Bearer a.b.c, Bearer d.e.f",
    ]
  ) {
    await denies(
      () =>
        auth.authenticate(
          new Request("https://api.example.invalid", {
            headers: { authorization: value },
          }),
        ),
      "invalid_token",
      401,
    );
  }
});
Deno.test("two users can read own tasks but cannot select each other's account or entity", async () => {
  const { auth, access } = await setup();
  const a = await auth.authenticate(request(await token()));
  const b = await auth.authenticate(
    request(await token({ sub: B, session_id: OTHER_SESSION })),
  );
  equal((await access(a)).workspaceId, "workspace-a");
  equal(
    (await access(b, { action: "read", resourceIds: ["task-b"] })).workspaceId,
    "workspace-b",
  );
  await denies(
    () => access(a, { action: "read", resourceIds: ["task-b"] }),
    "forbidden",
    403,
  );
  await denies(
    () => access(b, { action: "read", resourceIds: ["task-a"] }),
    "forbidden",
    403,
  );
  await denies(
    () =>
      access(a, {
        action: "read",
        resourceIds: ["task-a"],
        selectedWorkspaceId: "workspace-b",
      }),
    "forbidden",
    403,
  );
});
Deno.test("forged body account IDs and actor kind never derive the principal", async () => {
  const { auth, store } = await setup();
  const route = auth.protect(
    () => ({ action: "read", resourceIds: ["task-a"] }),
    (_request, principal) => Response.json(principal),
  );
  const response = await route(
    request(await token(), {
      accountId: B,
      workspaceId: "workspace-b",
      actorKind: "owner",
    }),
  );
  const principal = await response.json();
  equal(response.status, 200);
  equal(principal.subjectUserId, A);
  equal(principal.workspaceId, "workspace-a");
  const identity = await auth.authenticate(request(await token()));
  await denies(
    () =>
      auth.withAuthorization(
        identity,
        {
          action: "read",
          resourceIds: ["task-a"],
          accountId: B,
        } as unknown as AccessRequest,
        () => Promise.resolve(null),
      ),
    "invalid_request",
    400,
  );
  equal(store.localIdentities[0], {
    subjectUserId: A,
    workspaceId: "workspace-a",
  });
});
Deno.test("plain caller objects cannot impersonate a verified context", async () => {
  const { auth, access } = await setup();
  const legitimate = await auth.authenticate(request(await token()));
  await denies(
    () => access(JSON.parse(JSON.stringify(legitimate)) as VerifiedIdentity),
    "unverified_identity",
    401,
  );
});
Deno.test("session revocation and expiry deny read and write with a previously verified JWT", async () => {
  for (const action of ["read", "routine_write"] as const) {
    const { auth, access, store } = await setup();
    const identity = await auth.authenticate(request(await token()));
    store.sessions.get(OWNER_SESSION)!.revokedAt = "2026-11-04T00:00:00Z";
    await denies(
      () => access(identity, { action, resourceIds: ["task-a"] }),
      "session_revoked",
      401,
    );
    equal(store.callbacks, 0);
  }
  const { auth, access, store } = await setup();
  const identity = await auth.authenticate(request(await token()));
  store.sessions.get(OWNER_SESSION)!.expiresAt = NOW;
  await denies(() => access(identity), "session_revoked", 401);
});
Deno.test("token expiry is rechecked at transaction time", async () => {
  const { auth, access, advance } = await setup();
  const identity = await auth.authenticate(request(await token()));
  advance(301);
  await denies(() => access(identity), "invalid_token", 401);
});
Deno.test("URL-shaped OAuth client IDs stay connector identities and cannot spoof owner", async () => {
  const { auth, access } = await setup();
  const identity = await auth.authenticate(
    request(
      await token({
        client_id: CLIENT,
        session_id: CONNECTOR_SESSION,
        actorKind: "owner",
      }),
    ),
  );
  const principal = await access(identity);
  equal(principal.actorKind, "connector");
  equal(principal.connectionId, "connection-a");
  await denies(
    () => access(identity, { action: "owner" }),
    "owner_required",
    403,
  );
});
Deno.test("session client binding cannot be removed or switched in a signed claim set", async () => {
  const { auth, access } = await setup();
  const missing = await auth.authenticate(
    request(await token({ session_id: CONNECTOR_SESSION })),
  );
  await denies(() => access(missing), "session_revoked", 401);
  const switched = await auth.authenticate(
    request(
      await token({
        session_id: CONNECTOR_SESSION,
        client_id: "another-client",
      }),
    ),
  );
  await denies(() => access(switched), "session_revoked", 401);
});
Deno.test("revoked grants deny read write proposal and receipt-replay authorization", async () => {
  for (const action of ["read", "routine_write", "submit_proposals"] as const) {
    const { auth, access, store } = await setup();
    const identity = await connector(auth);
    await access(identity, { action, resourceIds: ["task-a"] });
    store.connection.status = "revoked";
    store.connection.revokedAt = "2026-11-04T00:00:00Z";
    await denies(
      () => access(identity, { action, resourceIds: ["task-a"] }),
      "grant_revoked",
      403,
    );
    // Receipt handlers use the same live read gate, not a cached successful authorization.
    await denies(
      () => access(identity, { action: "read", resourceIds: ["task-a"] }),
      "grant_revoked",
      403,
    );
    equal(store.callbacks, 1);
  }
});
Deno.test("grant narrowing and capability changes apply to existing identities", async () => {
  const { auth, access, store } = await setup();
  const identity = await connector(auth);
  equal((await access(identity)).grantVersion, 1);
  store.connection.capabilities = ["read"];
  store.connection.grantVersion = 2;
  equal((await access(identity)).grantVersion, 2);
  await denies(
    () =>
      access(identity, { action: "routine_write", resourceIds: ["task-a"] }),
    "forbidden",
    403,
  );
  await denies(
    () =>
      access(identity, { action: "submit_proposals", resourceIds: ["task-a"] }),
    "forbidden",
    403,
  );
  store.connection.projectIds = ["project-a2"];
  await denies(() => access(identity), "forbidden", 403);
});
Deno.test("both source and destination project rights are required for moves", async () => {
  const { auth, access, store } = await setup();
  const identity = await connector(auth);
  await denies(
    () =>
      access(identity, {
        action: "routine_write",
        resourceIds: ["task-a"],
        destinationProjectId: "project-a2",
      }),
    "forbidden",
    403,
  );
  store.connection.projectIds = ["project-a2"];
  await denies(
    () =>
      access(identity, {
        action: "routine_write",
        resourceIds: ["task-a"],
        destinationProjectId: "project-a2",
      }),
    "forbidden",
    403,
  );
  store.connection.projectIds = ["project-a", "project-a2"];
  await access(identity, {
    action: "routine_write",
    resourceIds: ["task-a"],
    destinationProjectId: "project-a2",
  });
  await denies(
    () =>
      access(identity, {
        action: "routine_write",
        resourceIds: ["task-a"],
        destinationProjectId: "project-b",
      }),
    "forbidden",
    403,
  );
});
Deno.test("Inbox is explicit for reads and new task destinations", async () => {
  const { auth, access, store } = await setup();
  const identity = await connector(auth);
  await denies(
    () => access(identity, { action: "read", resourceIds: ["task-inbox"] }),
    "forbidden",
    403,
  );
  await denies(
    () => access(identity, { action: "routine_write", newTaskProjectId: null }),
    "forbidden",
    403,
  );
  store.connection.includeInbox = true;
  await access(identity, { action: "read", resourceIds: ["task-inbox"] });
  await access(identity, { action: "routine_write", newTaskProjectId: null });
});
Deno.test("session scope comes from actual parent task not a forged project hint", async () => {
  const { auth, access } = await setup();
  const identity = await connector(auth);
  await denies(
    () =>
      access(identity, {
        action: "routine_write",
        resourceIds: ["session-a2"],
      }),
    "forbidden",
    403,
  );
});
Deno.test("list reads return only current explicit server scope without requiring a write plan", async () => {
  const { auth, access } = await setup();
  const identity = await connector(auth);
  const principal = await access(identity, { action: "list" });
  equal(principal.projectScope, {
    allOwned: false,
    projectIds: ["project-a"],
    includeInbox: false,
  });
  await denies(
    () => access(identity, { action: "list", listProjectId: "project-a2" }),
    "forbidden",
    403,
  );
});
Deno.test("authorization failures emit no credentials claims or token fragments", async () => {
  const { auth } = await setup();
  const jwt = await token({}, "ES256", true);
  const route = auth.protect(
    () => ({ action: "list" }),
    () => Promise.resolve(new Response("should not run")),
  );
  const response = await route(request(jwt));
  const body = await response.text();
  equal(JSON.parse(body).code, "unauthenticated");
  equal(response.status, 401);
  assert(!body.includes(jwt));
  assert(!body.includes(A));
  equal(response.headers.get("cache-control"), "no-store");
});
Deno.test("store outage fails closed without invoking a domain callback", async () => {
  const broken: AuthStore = {
    transaction: () =>
      Promise.reject(new Error("synthetic private diagnostics")),
  };
  const auth = createAuthenticator({
    issuer: ISSUER,
    audiences: ["authenticated"],
    keyResolver: (await signingKeys).resolver,
    now: () => NOW,
  }, broken);
  const identity = await auth.authenticate(request(await token()));
  const error = await denies(
    () =>
      auth.withAuthorization(
        identity,
        { action: "list" },
        () => Promise.resolve("never"),
      ),
    "authorization_unavailable",
    503,
  );
  assert(!error.message.includes("private diagnostics"));
});

Deno.test("symmetric algorithm and token-supplied key headers are rejected", async () => {
  const { auth } = await setup();
  const claims = {
    iss: ISSUER,
    aud: "authenticated",
    sub: A,
    role: "authenticated",
    session_id: OWNER_SESSION,
    iat: NOW - 5,
    exp: NOW + 300,
  };
  const hmac = await new SignJWT(claims).setProtectedHeader({
    alg: "HS256",
    kid: "ec-current",
  }).sign(crypto.getRandomValues(new Uint8Array(32)));
  await denies(() => auth.authenticate(request(hmac)), "invalid_token", 401);

  const ecKey = (await signingKeys).ec.privateKey;
  const ecPublicJwk = await exportJWK((await signingKeys).ec.publicKey);
  const forbiddenHeaders: Record<string, unknown> = {
    jku: "https://attacker.example.invalid/jwks",
    x5u: "https://attacker.example.invalid/cert.pem",
    x5c: ["MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA"],
    jwk: ecPublicJwk,
  };

  for (const [key, value] of Object.entries(forbiddenHeaders)) {
    const injectedToken = await new SignJWT(claims).setProtectedHeader({
      alg: "ES256",
      kid: "ec-current",
      [key]: value,
    }).sign(ecKey);
    await denies(
      () => auth.authenticate(request(injectedToken)),
      "invalid_token",
      401,
    );
  }
});
Deno.test("unknown sessions and inconsistent connection ownership fail closed", async () => {
  const { auth, access, store } = await setup();
  const missing = await auth.authenticate(
    request(
      await token({ session_id: "99999999-9999-4999-8999-999999999999" }),
    ),
  );
  await denies(() => access(missing), "session_revoked", 401);
  const identity = await connector(auth);
  store.connection.workspaceId = "workspace-b";
  await denies(() => access(identity), "grant_revoked", 403);
  store.connection.workspaceId = "workspace-a";
  store.connection.revokedAt = "2026-11-04T00:00:00Z";
  await denies(() => access(identity), "grant_revoked", 403);
});

Deno.test("HTTP errors use frozen public contract codes and hide store details", async () => {
  const broken: AuthStore = {
    transaction: () => Promise.reject(new Error("private store diagnostics")),
  };
  const auth = createAuthenticator({
    issuer: ISSUER,
    audiences: ["authenticated"],
    keyResolver: (await signingKeys).resolver,
    now: () => NOW,
  }, broken);
  const route = auth.protect(
    () => ({ action: "list" }),
    () => new Response("never"),
  );
  const response = await route(request(await token()));
  equal(response.status, 503);
  equal(await response.json(), {
    code: "temporarily_unavailable",
    message: "Authorization unavailable",
    retryable: true,
  });
});

Deno.test("expiry while waiting for resource authorization cannot start a domain callback", async () => {
  for (const sessionExpiresFirst of [false, true]) {
    const { auth, access, store, advance } = await setup();
    if (sessionExpiresFirst) {
      store.sessions.get(OWNER_SESSION)!.expiresAt = NOW + 1;
    }
    const identity = await auth.authenticate(request(await token()));
    const original = store.transaction.bind(store);
    store.transaction = <T>(body: (tx: AuthTransaction) => Promise<T>) =>
      original((tx) =>
        body({
          ...tx,
          getResource: async (id) => {
            const record = await tx.getResource(id);
            advance(sessionExpiresFirst ? 2 : 301);
            return record;
          },
        })
      );
    await denies(
      () => access(identity),
      sessionExpiresFirst ? "session_revoked" : "invalid_token",
      401,
    );
    equal(store.callbacks, 0);
  }
});
