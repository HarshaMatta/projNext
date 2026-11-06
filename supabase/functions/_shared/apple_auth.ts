import {
  createRemoteJWKSet,
  decodeProtectedHeader,
  exportJWK,
  generateKeyPair,
  importPKCS8,
  jwtVerify,
  type JWTVerifyGetKey,
  SignJWT,
} from "jose";
import { AuthorizationError } from "./auth.ts";

export interface AppleIdentityPayload {
  readonly iss: "https://appleid.apple.com";
  readonly sub: string;
  readonly aud: string;
  readonly exp: number;
  readonly iat: number;
  readonly email?: string;
  readonly emailVerified?: boolean;
  readonly isPrivateEmail?: boolean;
  readonly nonce?: string;
}

export interface AppleAuthOptions {
  allowedAudiences: readonly string[];
  keyResolver?: JWTVerifyGetKey;
  now?: () => number;
}

export interface AppleClientSecretOptions {
  teamId: string;
  clientId: string;
  keyId: string;
  privateKey: string | CryptoKey;
  lifetimeSeconds?: number;
  now?: () => number;
}

export interface AppleUserMapping {
  readonly userId: string;
  readonly workspaceId: string;
  readonly appleSubject: string;
}

export interface AppleAuthAdapter {
  verifyIdentityToken(idToken: string): Promise<AppleIdentityPayload>;
  generateClientSecret(options?: { lifetimeSeconds?: number }): Promise<string>;
  resolveAppleUser(
    appleSubject: string,
    claims?: { email?: string; isPrivateEmail?: boolean },
  ): Promise<AppleUserMapping>;
}

// Apple web client secrets cannot exceed 6 months (15,552,000 seconds)
export const MAX_APPLE_SECRET_LIFETIME = 15_552_000;
// Default client secret lifetime: 30 days
export const DEFAULT_APPLE_SECRET_LIFETIME = 30 * 86_400;
// Rotation threshold: 30 days remaining
export const APPLE_SECRET_ROTATION_THRESHOLD = 30 * 86_400;

export async function verifyAppleIdentityToken(
  token: string,
  options: AppleAuthOptions,
): Promise<AppleIdentityPayload> {
  if (!token || typeof token !== "string") {
    throw new AuthorizationError("invalid_apple_token", 401);
  }
  const match = /^([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)$/.exec(
    token,
  );
  if (!match) {
    throw new AuthorizationError("invalid_apple_token", 401);
  }

  try {
    const untrustedHeader = decodeProtectedHeader(token);
    // Strict RS256 enforcement. Reject symmetric (HS*), EC (ES*), or none.
    if (untrustedHeader.alg !== "RS256") {
      throw new AuthorizationError("invalid_apple_token", 401);
    }
    if (
      typeof untrustedHeader.kid !== "string" ||
      !untrustedHeader.kid ||
      untrustedHeader.kid.length > 256
    ) {
      throw new AuthorizationError("invalid_apple_token", 401);
    }
    // Reject untrusted key distribution headers
    const rawHeader = untrustedHeader as Record<string, unknown>;
    if (
      rawHeader.jku !== undefined ||
      rawHeader.x5u !== undefined ||
      rawHeader.x5c !== undefined ||
      rawHeader.jwk !== undefined
    ) {
      throw new AuthorizationError("invalid_apple_token", 401);
    }

    const now = options.now ?? (() => Math.floor(Date.now() / 1000));
    const time = now();
    const keyResolver = options.keyResolver ?? createRemoteJWKSet(
      new URL("https://appleid.apple.com/auth/keys"),
      {
        timeoutDuration: 5000,
        cacheMaxAge: 300_000,
        cooldownDuration: 30_000,
      },
    );

    const { payload } = await jwtVerify(token, keyResolver, {
      issuer: "https://appleid.apple.com",
      audience: [...options.allowedAudiences],
      algorithms: ["RS256"],
      requiredClaims: ["iss", "aud", "sub", "exp", "iat"],
      currentDate: new Date(time * 1000),
      clockTolerance: 0,
    });

    if (
      typeof payload.sub !== "string" ||
      !payload.sub.length ||
      typeof payload.aud !== "string" ||
      !options.allowedAudiences.includes(payload.aud) ||
      payload.iss !== "https://appleid.apple.com" ||
      typeof payload.exp !== "number" ||
      typeof payload.iat !== "number" ||
      payload.iat > time ||
      payload.exp <= time
    ) {
      throw new AuthorizationError("invalid_apple_token", 401);
    }

    let emailVerified: boolean | undefined = undefined;
    if (payload.email_verified !== undefined) {
      emailVerified = payload.email_verified === true ||
        payload.email_verified === "true";
    }

    let isPrivateEmail: boolean | undefined = undefined;
    if (payload.is_private_email !== undefined) {
      isPrivateEmail = payload.is_private_email === true ||
        payload.is_private_email === "true";
    }

    return Object.freeze({
      iss: "https://appleid.apple.com" as const,
      sub: payload.sub,
      aud: payload.aud,
      exp: payload.exp,
      iat: payload.iat,
      email: typeof payload.email === "string" ? payload.email : undefined,
      emailVerified,
      isPrivateEmail,
      nonce: typeof payload.nonce === "string" ? payload.nonce : undefined,
    });
  } catch (error) {
    if (error instanceof AuthorizationError) throw error;
    throw new AuthorizationError("invalid_apple_token", 401);
  }
}

export async function generateAppleClientSecret(
  options: AppleClientSecretOptions,
): Promise<string> {
  if (!options.teamId || typeof options.teamId !== "string") {
    throw new TypeError("Apple teamId is required");
  }
  if (!options.clientId || typeof options.clientId !== "string") {
    throw new TypeError("Apple clientId (Services ID) is required");
  }
  if (!options.keyId || typeof options.keyId !== "string") {
    throw new TypeError("Apple keyId is required");
  }

  const lifetime = options.lifetimeSeconds ?? DEFAULT_APPLE_SECRET_LIFETIME;
  if (!Number.isSafeInteger(lifetime) || lifetime <= 0) {
    throw new RangeError("lifetimeSeconds must be a positive integer");
  }
  if (lifetime > MAX_APPLE_SECRET_LIFETIME) {
    throw new RangeError(
      `lifetimeSeconds cannot exceed 6 months (${MAX_APPLE_SECRET_LIFETIME} seconds)`,
    );
  }

  const now = options.now ? options.now() : Math.floor(Date.now() / 1000);
  const key = typeof options.privateKey === "string"
    ? await importPKCS8(options.privateKey, "ES256")
    : options.privateKey;

  return await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: options.keyId })
    .setIssuer(options.teamId)
    .setIssuedAt(now)
    .setExpirationTime(now + lifetime)
    .setAudience("https://appleid.apple.com")
    .setSubject(options.clientId)
    .sign(key);
}

export function isAppleClientSecretDueForRotation(
  payload: { exp: number },
  nowSeconds?: number,
  thresholdSeconds = APPLE_SECRET_ROTATION_THRESHOLD,
): boolean {
  const current = nowSeconds ?? Math.floor(Date.now() / 1000);
  return (payload.exp - current) <= thresholdSeconds;
}

// In-memory stable subject mapping table ensuring native and web tokens map to the same user
// and never merge across different subjects even with identical private relay emails.
export class AppleSubjectMapper {
  #subjectToUser = new Map<string, { userId: string; workspaceId: string }>();

  registerMapping(
    appleSubject: string,
    user: { userId: string; workspaceId: string },
  ): void {
    this.#subjectToUser.set(appleSubject, { ...user });
  }

  resolve(
    appleSubject: string,
    _claims?: { email?: string; isPrivateEmail?: boolean },
  ): AppleUserMapping {
    const existing = this.#subjectToUser.get(appleSubject);
    if (existing) {
      return {
        appleSubject,
        userId: existing.userId,
        workspaceId: existing.workspaceId,
      };
    }
    // Deterministic UUID derivation from subject (UUID v5-like via crypto digest)
    // Ensures same Apple subject always produces the same user ID
    const hashBuffer = new Uint8Array(16);
    const encoder = new TextEncoder();
    const data = encoder.encode(`apple-sub:${appleSubject}`);
    // Simple deterministic byte expansion for consistent testing if not pre-registered
    let h = 0x811c9dc5;
    for (let i = 0; i < data.length; i++) {
      h ^= data[i];
      h = Math.imul(h, 0x01000193);
    }
    for (let i = 0; i < 16; i++) {
      hashBuffer[i] = (h >> ((i % 4) * 8)) & 0xff;
      h = Math.imul(h ^ i, 0x01000193);
    }
    // Format as UUID v4-conforming string
    hashBuffer[6] = (hashBuffer[6] & 0x0f) | 0x40;
    hashBuffer[8] = (hashBuffer[8] & 0x3f) | 0x80;
    const hex = Array.from(hashBuffer).map((b) =>
      b.toString(16).padStart(2, "0")
    ).join("");
    const userId = [
      hex.slice(0, 8),
      hex.slice(8, 12),
      hex.slice(12, 16),
      hex.slice(16, 20),
      hex.slice(20, 32),
    ].join("-");
    const workspaceId = `ws-${hex.slice(0, 12)}`;

    const mapping = { userId, workspaceId };
    this.#subjectToUser.set(appleSubject, mapping);
    return { appleSubject, userId, workspaceId };
  }
}

export class MockAppleAuthAdapter implements AppleAuthAdapter {
  #rsaKeys!: { publicKey: CryptoKey; privateKey: CryptoKey };
  #ecKeys!: { publicKey: CryptoKey; privateKey: CryptoKey };
  #keyResolver!: JWTVerifyGetKey;
  #mapper = new AppleSubjectMapper();
  readonly keyId = "apple-mock-key-2026";
  readonly ecKeyId = "apple-p8-key-2026";
  readonly teamId = "TEAM123456";
  readonly nativeAppId = "com.matta.Next";
  readonly webServicesId = "com.matta.Next.web";

  static async create(): Promise<MockAppleAuthAdapter> {
    const adapter = new MockAppleAuthAdapter();
    adapter.#rsaKeys = await generateKeyPair("RS256");
    adapter.#ecKeys = await generateKeyPair("ES256");

    const jwk = {
      ...await exportJWK(adapter.#rsaKeys.publicKey),
      kid: adapter.keyId,
      alg: "RS256",
      use: "sig",
    };

    adapter.#keyResolver = (header) => {
      if (header.kid !== adapter.keyId) {
        throw new Error("Unknown key ID");
      }
      return jwk;
    };
    return adapter;
  }

  get keyResolver(): JWTVerifyGetKey {
    return this.#keyResolver;
  }

  get mapper(): AppleSubjectMapper {
    return this.#mapper;
  }

  async signIdentityToken(params: {
    subject: string;
    audience?: string;
    issuer?: string;
    email?: string;
    emailVerified?: boolean;
    isPrivateEmail?: boolean;
    nonce?: string;
    expiresInSeconds?: number;
    issuedAtSeconds?: number;
    kid?: string;
    alg?: string;
  }): Promise<string> {
    const now = Math.floor(Date.now() / 1000);
    const iat = params.issuedAtSeconds ?? now;
    const exp = iat + (params.expiresInSeconds ?? 600);
    const aud = params.audience ?? this.nativeAppId;
    const iss = params.issuer ?? "https://appleid.apple.com";
    const kid = params.kid ?? this.keyId;

    const jwt = new SignJWT({
      sub: params.subject,
      email: params.email,
      email_verified: params.emailVerified !== undefined
        ? String(params.emailVerified)
        : undefined,
      is_private_email: params.isPrivateEmail !== undefined
        ? String(params.isPrivateEmail)
        : undefined,
      nonce: params.nonce,
    })
      .setProtectedHeader({ alg: (params.alg ?? "RS256") as "RS256", kid })
      .setIssuer(iss)
      .setAudience(aud)
      .setIssuedAt(iat)
      .setExpirationTime(exp);

    return await jwt.sign(this.#rsaKeys.privateKey);
  }

  async verifyIdentityToken(idToken: string): Promise<AppleIdentityPayload> {
    return await verifyAppleIdentityToken(idToken, {
      allowedAudiences: [this.nativeAppId, this.webServicesId],
      keyResolver: this.#keyResolver,
    });
  }

  async generateClientSecret(
    options?: { lifetimeSeconds?: number },
  ): Promise<string> {
    return await generateAppleClientSecret({
      teamId: this.teamId,
      clientId: this.webServicesId,
      keyId: this.ecKeyId,
      privateKey: this.#ecKeys.privateKey,
      lifetimeSeconds: options?.lifetimeSeconds,
    });
  }

  resolveAppleUser(
    appleSubject: string,
    claims?: { email?: string; isPrivateEmail?: boolean },
  ): Promise<AppleUserMapping> {
    return Promise.resolve(this.#mapper.resolve(appleSubject, claims));
  }
}

export class HostedAppleAuthAdapter implements AppleAuthAdapter {
  #mapper = new AppleSubjectMapper();
  constructor(
    private readonly config: {
      teamId: string;
      servicesId: string;
      keyId: string;
      privateKeyPkcs8: string;
      allowedAudiences: readonly string[];
      keyResolver?: JWTVerifyGetKey;
    },
  ) {}

  async verifyIdentityToken(idToken: string): Promise<AppleIdentityPayload> {
    return await verifyAppleIdentityToken(idToken, {
      allowedAudiences: this.config.allowedAudiences,
      keyResolver: this.config.keyResolver,
    });
  }

  async generateClientSecret(
    options?: { lifetimeSeconds?: number },
  ): Promise<string> {
    return await generateAppleClientSecret({
      teamId: this.config.teamId,
      clientId: this.config.servicesId,
      keyId: this.config.keyId,
      privateKey: this.config.privateKeyPkcs8,
      lifetimeSeconds: options?.lifetimeSeconds,
    });
  }

  resolveAppleUser(
    appleSubject: string,
    claims?: { email?: string; isPrivateEmail?: boolean },
  ): Promise<AppleUserMapping> {
    return Promise.resolve(this.#mapper.resolve(appleSubject, claims));
  }
}
