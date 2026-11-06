export interface PendingOAuthRequest {
  readonly authorizationRequestId: string;
  readonly ownerUserId: string;
  readonly clientId: string;
  readonly clientName: string;
  readonly registeredRedirectUri: string;
  readonly requestedOAuthScopes: readonly string[];
  readonly createdAt: number;
  readonly expiresAt: number;
}

export interface ConsentRecord {
  readonly authorizationRequestId: string;
  readonly ownerUserId: string;
  readonly workspaceId: string;
  readonly clientId: string;
  readonly clientName: string;
  readonly registeredRedirectUri: string;
  readonly requestedOAuthScopes: readonly string[];
  readonly consentNonce: string;
  readonly createdAt: number;
  readonly expiresAt: number;
  consumed: boolean;
  consumedAt?: number;
}

export interface ConsentStore {
  registerPendingRequest(params: {
    authorizationRequestId: string;
    ownerUserId: string;
    clientId: string;
    clientName: string;
    registeredRedirectUri: string;
    requestedOAuthScopes: readonly string[];
    lifetimeMs?: number;
  }): Promise<PendingOAuthRequest>;

  getPendingRequest(
    authorizationRequestId: string,
    ownerUserId: string,
  ): Promise<PendingOAuthRequest | null>;

  createConsentNonce(params: {
    authorizationRequestId: string;
    ownerUserId: string;
    workspaceId: string;
    lifetimeMs?: number;
  }): Promise<ConsentRecord>;

  consumeConsentNonce(params: {
    nonce: string;
    authorizationRequestId: string;
    ownerUserId: string;
    clientId: string;
  }): Promise<ConsentRecord | null>;
}

export const DEFAULT_CONSENT_LIFETIME_MS = 10 * 60 * 1000; // 10 minutes (600,000 ms)

export class MemoryConsentStore implements ConsentStore {
  #requests = new Map<string, PendingOAuthRequest>();
  #nonces = new Map<string, ConsentRecord>();

  constructor(private readonly now: () => number = () => Date.now()) {}

  registerPendingRequest(params: {
    authorizationRequestId: string;
    ownerUserId: string;
    clientId: string;
    clientName: string;
    registeredRedirectUri: string;
    requestedOAuthScopes: readonly string[];
    lifetimeMs?: number;
  }): Promise<PendingOAuthRequest> {
    const time = this.now();
    const expiresAt = time + (params.lifetimeMs ?? DEFAULT_CONSENT_LIFETIME_MS);
    const req: PendingOAuthRequest = Object.freeze({
      authorizationRequestId: params.authorizationRequestId,
      ownerUserId: params.ownerUserId,
      clientId: params.clientId,
      clientName: params.clientName,
      registeredRedirectUri: params.registeredRedirectUri,
      requestedOAuthScopes: Object.freeze([...params.requestedOAuthScopes]),
      createdAt: time,
      expiresAt,
    });
    this.#requests.set(params.authorizationRequestId, req);
    return Promise.resolve(req);
  }

  getPendingRequest(
    authorizationRequestId: string,
    ownerUserId: string,
  ): Promise<PendingOAuthRequest | null> {
    const time = this.now();
    const req = this.#requests.get(authorizationRequestId);
    if (!req) return Promise.resolve(null);
    if (req.ownerUserId !== ownerUserId) return Promise.resolve(null);
    if (req.expiresAt <= time) {
      this.#requests.delete(authorizationRequestId);
      return Promise.resolve(null);
    }
    return Promise.resolve(req);
  }

  async createConsentNonce(params: {
    authorizationRequestId: string;
    ownerUserId: string;
    workspaceId: string;
    lifetimeMs?: number;
  }): Promise<ConsentRecord> {
    const pending = await this.getPendingRequest(
      params.authorizationRequestId,
      params.ownerUserId,
    );
    if (!pending) {
      throw new Error("Invalid or expired authorization request");
    }

    const time = this.now();
    const expiresAt = time + (params.lifetimeMs ?? DEFAULT_CONSENT_LIFETIME_MS);
    const consentNonce = crypto.randomUUID();

    const record: ConsentRecord = {
      authorizationRequestId: pending.authorizationRequestId,
      ownerUserId: params.ownerUserId,
      workspaceId: params.workspaceId,
      clientId: pending.clientId,
      clientName: pending.clientName,
      registeredRedirectUri: pending.registeredRedirectUri,
      requestedOAuthScopes: pending.requestedOAuthScopes,
      consentNonce,
      createdAt: time,
      expiresAt,
      consumed: false,
    };

    this.#nonces.set(consentNonce, record);
    return record;
  }

  consumeConsentNonce(params: {
    nonce: string;
    authorizationRequestId: string;
    ownerUserId: string;
    clientId: string;
  }): Promise<ConsentRecord | null> {
    const time = this.now();
    const record = this.#nonces.get(params.nonce);
    if (!record) return Promise.resolve(null);

    // Verify all cryptographic bindings
    if (
      record.authorizationRequestId !== params.authorizationRequestId ||
      record.ownerUserId !== params.ownerUserId ||
      record.clientId !== params.clientId
    ) {
      return Promise.resolve(null);
    }

    // Check expiration
    if (record.expiresAt <= time) {
      this.#nonces.delete(params.nonce);
      return Promise.resolve(null);
    }

    // Check single-use
    if (record.consumed) {
      return Promise.resolve(null);
    }

    // Mark atomically consumed
    record.consumed = true;
    record.consumedAt = time;
    return Promise.resolve(record);
  }
}
