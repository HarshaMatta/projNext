import { invalid } from "./domain_error.ts";
import { object, type ObjectValue, validateMutation } from "./mutation_json.ts";

export const PLANNING_VERSION_HEADER = "X-Next-Content-Version";

export function requestsPlanning(request: Request): boolean {
  const version = request.headers.get(PLANNING_VERSION_HEADER);
  if (version === null) return false;
  if (version !== "1") invalid("unsupported_content_version");
  return true;
}

export function planningPatch(command: ObjectValue): ObjectValue | null {
  if (command.action !== "update_task" && command.action !== "update_project") return null;
  const data = object(command.data);
  if (!Object.hasOwn(data, "planning")) return null;
  const patch = object(data.planning);
  if (Object.keys(data).length !== 1 || patch.version !== 1) invalid("invalid_planning");
  // Reuse the established command envelope validation. The opted-in patch has
  // its own exact shape, leaving the legacy mutation contract untouched.
  validateMutation({ ...command, data: { title: "Planning" } });
  if (command.action === "update_project") {
    const { startDate, targetDate } = patch;
    if (Object.keys(patch).length !== 3 || !validDate(startDate) || !validDate(targetDate) ||
        (startDate !== null && targetDate !== null && startDate > targetDate)) invalid("invalid_project_dates");
  } else {
    const { state, remainingSeconds, creditSeconds, creditBasis } = patch;
    if (Object.keys(patch).length !== 5 || typeof state !== "string" || typeof creditBasis !== "string" ||
        !["backlog", "todo", "in_progress", "completed"].includes(state) ||
        !["none", "unknown", "historical", "estimate", "manual"].includes(creditBasis) ||
        !validSeconds(remainingSeconds) || !validSeconds(creditSeconds) ||
        (creditSeconds === null) !== (creditBasis === "none" || creditBasis === "unknown") ||
        (state === "completed" && creditBasis === "none")) invalid("invalid_ticket_planning");
  }
  return patch;
}

export function validProjectDate(value: unknown): value is string | null {
  if (value === null) return true;
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000")) return false;
  const instant = Date.parse(value + "T00:00:00Z");
  return Number.isFinite(instant) && new Date(instant).toISOString().slice(0, 10) === value;
}

export function validateProjectDates(startDate: unknown, targetDate: unknown): { startDate: string | null; targetDate: string | null } {
  if (!validProjectDate(startDate) || !validProjectDate(targetDate) ||
      (startDate !== null && targetDate !== null && startDate > targetDate)) {
    invalid("invalid_project_dates");
  }
  return { startDate, targetDate };
}

function validDate(value: unknown): value is string | null {
  return validProjectDate(value);
}

function validSeconds(value: unknown): boolean {
  return value === null || (typeof value === "number" && value >= 0 && Number.isSafeInteger(value));
}
