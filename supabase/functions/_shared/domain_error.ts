/** Expected domain failures must roll back before the HTTP layer renders them. */
export class DomainError extends Error {
  constructor(readonly status: number, readonly body: Record<string, unknown>) {
    super(String(body.code));
    this.name = "DomainError";
  }
}

export function invalid(code = "invalid_request"): never {
  throw new DomainError(400, {
    code,
    message: "Invalid mutation request",
    retryable: false,
  });
}
