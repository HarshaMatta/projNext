import schemas from "./mutation_contract.json" with { type: "json" };
import { invalid } from "./domain_error.ts";

export type Json = null | boolean | number | string | Json[] | {
  [key: string]: Json;
};
export type ObjectValue = { [key: string]: Json };

function validUnicode(value: string): boolean {
  for (let i = 0; i < value.length; i++) {
    const n = value.charCodeAt(i);
    if (n >= 0xd800 && n <= 0xdbff) {
      const next = value.charCodeAt(++i);
      if (!(next >= 0xdc00 && next <= 0xdfff)) return false;
    } else if (n >= 0xdc00 && n <= 0xdfff) return false;
  }
  return true;
}

/** Parse before JSONB/JSON.parse can discard duplicate keys or round unsafe integers. */
export function strictJson(source: string): Json {
  let at = 0;
  const space = () => {
    while (/[\x20\t\r\n]/.test(source[at] ?? "") && at < source.length) at++;
  };
  const string = (): string => {
    const start = at++;
    while (at < source.length) {
      const ch = source[at++];
      if (ch === "\\") at++;
      else if (ch === '"') {
        let result: string;
        try {
          result = JSON.parse(source.slice(start, at));
        } catch {
          invalid();
        }
        if (!validUnicode(result)) invalid();
        return result;
      }
    }
    invalid();
  };
  const value = (depth: number): Json => {
    if (depth > 64) invalid();
    space();
    const ch = source[at];
    if (ch === '"') return string();
    if (ch === "{") {
      at++;
      space();
      const result: ObjectValue = Object.create(null);
      if (source[at] === "}") {
        at++;
        return result;
      }
      for (;;) {
        space();
        if (source[at] !== '"') invalid();
        const key = string();
        if (Object.hasOwn(result, key)) invalid();
        space();
        if (source[at++] !== ":") invalid();
        result[key] = value(depth + 1);
        space();
        const end = source[at++];
        if (end === "}") return result;
        if (end !== ",") invalid();
      }
    }
    if (ch === "[") {
      at++;
      space();
      const result: Json[] = [];
      if (source[at] === "]") {
        at++;
        return result;
      }
      for (;;) {
        result.push(value(depth + 1));
        space();
        const end = source[at++];
        if (end === "]") return result;
        if (end !== ",") invalid();
      }
    }
    for (
      const [word, result] of [["true", true], ["false", false], [
        "null",
        null,
      ]] as const
    ) {
      if (source.startsWith(word, at)) {
        at += word.length;
        return result;
      }
    }
    const match = /^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/.exec(
      source.slice(at),
    );
    if (!match) invalid();
    at += match[0].length;
    const result = Number(match[0]);
    if (
      !Number.isFinite(result) ||
      (Number.isInteger(result) && !Number.isSafeInteger(result))
    ) invalid();
    return result;
  };
  const parsed = value(0);
  space();
  if (at !== source.length) invalid();
  return parsed;
}

/** RFC 8785: ECMAScript number/string serialization, UTF-16 key ordering, no normalization. */
export function canonicalJson(value: Json): string {
  if (value === null || typeof value !== "object") return JSON.stringify(value);
  if (Array.isArray(value)) {
    return "[" + value.map(canonicalJson).join(",") + "]";
  }
  return "{" +
    Object.keys(value).sort().map((key) =>
      JSON.stringify(key) + ":" + canonicalJson(value[key])
    ).join(",") + "}";
}

export async function payloadHash(value: Json): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(canonicalJson(value)),
  );
  return Array.from(
    new Uint8Array(digest),
    (n) => n.toString(16).padStart(2, "0"),
  ).join("");
}

export function object(value: Json): ObjectValue {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    invalid();
  }
  return value;
}

type Schema = { [key: string]: unknown };
const contract = schemas as Record<string, Schema>;
export function conforms(value: Json, schema: Schema): boolean {
  if (schema.$ref) {
    return conforms(value, contract[String(schema.$ref).split("/").pop()!]);
  }
  if (schema.anyOf) {
    return (schema.anyOf as Schema[]).some((s) => conforms(value, s));
  }
  if (schema.oneOf) {
    return (schema.oneOf as Schema[]).filter((s) => conforms(value, s))
      .length === 1;
  }
  if (Object.hasOwn(schema, "const") && value !== schema.const) return false;
  if (schema.enum && !(schema.enum as Json[]).includes(value)) return false;
  if (schema.type === "null") return value === null;
  if (schema.type === "boolean") return typeof value === "boolean";
  if (schema.type === "integer") {
    return typeof value === "number" && Number.isSafeInteger(value) &&
      (schema.minimum === undefined || value >= Number(schema.minimum)) &&
      (schema.maximum === undefined || value <= Number(schema.maximum));
  }
  if (schema.type === "string") {
    if (
      typeof value !== "string" || !validUnicode(value) ||
      value.includes("\u0000")
    ) return false;
    const length = [...value].length;
    if (
      (schema.minLength !== undefined && length < Number(schema.minLength)) ||
      (schema.maxLength !== undefined && length > Number(schema.maxLength)) ||
      (schema.pattern && !new RegExp(String(schema.pattern)).test(value))
    ) return false;
    if (schema.format === "date") {
      return /^\d{4}-\d{2}-\d{2}$/.test(value) &&
        Number.isFinite(Date.parse(value)) &&
        new Date(value).toISOString().slice(0, 10) === value &&
        !value.startsWith("0000");
    }
    if (schema.format === "date-time") {
      const match =
        /^(\d{4}-\d{2}-\d{2})T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/i
          .exec(value);
      return !!match &&
        conforms(match[1], { type: "string", format: "date" }) &&
        Number.isFinite(Date.parse(value));
    }
    if (schema.format === "uri") {
      try {
        new URL(value);
      } catch {
        return false;
      }
    }
    return true;
  }
  if (schema.type === "array") {
    if (
      !Array.isArray(value) ||
      (schema.minItems !== undefined &&
        value.length < Number(schema.minItems)) ||
      (schema.maxItems !== undefined && value.length > Number(schema.maxItems))
    ) return false;
    if (
      schema.uniqueItems &&
      new Set(value.map(canonicalJson)).size !== value.length
    ) return false;
    return value.every((v) => conforms(v, schema.items as Schema));
  }
  if (schema.type === "object") {
    if (!value || typeof value !== "object" || Array.isArray(value)) {
      return false;
    }
    const properties = schema.properties as Record<string, Schema>;
    if (
      (schema.required as string[] ?? []).some((k) => !Object.hasOwn(value, k))
    ) return false;
    if (
      schema.minProperties !== undefined &&
      Object.keys(value).length < Number(schema.minProperties)
    ) return false;
    return Object.entries(value).every(([k, v]) =>
      Object.hasOwn(properties, k)
        ? conforms(v, properties[k])
        : schema.additionalProperties !== false
    );
  }
  return true;
}

export function validateSchema(value: Json, name: string): ObjectValue {
  if (!contract[name] || !conforms(value, contract[name])) invalid();
  return object(value);
}

const actions: Record<string, string> = {
  create_project: "CreateProject",
  update_project: "UpdateProject",
  delete_project: "DeleteProject",
  restore_project: "RestoreProject",
  create_session: "CreateSession",
  update_session: "UpdateSession",
  delete_session: "DeleteSession",
  restore_session: "RestoreSession",
  create_task: "CreateTask",
  update_task: "UpdateTask",
  complete_task: "CompleteTask",
  reopen_task: "ReopenTask",
  set_field_protection: "SetFieldProtection",
  delete_task: "DeleteTask",
  add_source_reference: "AddSourceReference",
};
export function validateMutation(value: Json): ObjectValue {
  const request = object(value);
  return validateSchema(request, actions[String(request.action)]);
}

export function validatePlan(value: Json): ObjectValue {
  const plan = object(value);
  if (
    Object.keys(plan).some((k) =>
      !["workspaceId", "effects", "mutationId", "planId", "expectedRevision"]
        .includes(k)
    ) ||
    Object.keys(plan).length !== 5 || plan.expectedRevision !== 0 ||
    !Array.isArray(plan.effects) ||
    plan.effects.length < 1 || plan.effects.length > 100
  ) invalid();
  for (const key of ["workspaceId", "mutationId", "planId"]) {
    if (!conforms(plan[key], contract.Id)) invalid();
  }
  const ids = new Set([String(plan.mutationId)]);
  for (const effect of plan.effects) {
    const item = validateMutation(effect);
    if (
      item.workspaceId !== plan.workspaceId ||
      ids.has(String(item.mutationId)) || item.entityId === plan.planId
    ) invalid();
    ids.add(String(item.mutationId));
  }
  return plan;
}
