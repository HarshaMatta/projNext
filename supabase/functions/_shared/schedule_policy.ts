// Schedule policy and DST engine for Next V2 (NX-040)
// Adheres strictly to contracts/policy-cases.json and openapi.draft.json.

export interface RunSchedule {
  owner: "next" | "provider";
  timeZoneId: string;
  localWindows: [string, string, string] | string[];
  enabled: boolean;
  missedRunPolicy: "record_missed_no_catchup_after_next_window";
  lastAttemptedAt?: string | null;
  lastSuccessfulAt?: string | null;
}

export interface ConnectionHealth {
  status: "healthy" | "degraded" | "stale" | "unconfigured";
  owner: "next" | "provider" | null;
  isHostManaged: boolean;
  isStale: boolean;
  staleAlert: string | null;
  lastAttemptedAt: string | null;
  lastSuccessfulAt: string | null;
  nextAttemptAt: string | null;
  nextOccurrenceKey: string | null;
  missedRunsCount: number;
}

export function isValidIanaTimeZone(timeZone: string): boolean {
  try {
    Intl.DateTimeFormat(undefined, { timeZone });
    return true;
  } catch {
    return false;
  }
}

function getLocalIso(date: Date, timeZone: string): string {
  const formatter = new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false,
  });
  const parts = formatter.formatToParts(date);
  const m: Record<string, string> = {};
  for (const p of parts) m[p.type] = p.value;
  let h = m.hour;
  if (h === "24") h = "00";
  return `${m.year}-${m.month}-${m.day}T${h}:${m.minute}:${m.second}`;
}

/**
 * Resolves a local ISO timestamp ("YYYY-MM-DDTHH:MM") to a UTC ISO string in the specified IANA timezone.
 *
 * DST Contract Policy:
 * 1. DST Gap (Spring Forward): Advances to the first valid local minute.
 * 2. DST Fold (Fall Back): Resolves to the earlier UTC instant.
 */
export function resolveLocalToUtcInstant(localIso: string, timeZoneId: string): string {
  if (!isValidIanaTimeZone(timeZoneId)) {
    throw new Error(`Invalid IANA timezone: ${timeZoneId}`);
  }

  const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$/.exec(localIso);
  if (!match) throw new Error(`Invalid local ISO format: ${localIso}`);
  const [, y, mon, d, h, min] = match;
  const sec = match[6] ?? "00";
  const targetExact = `${y}-${mon}-${d}T${h}:${min}:${sec}`;

  const baseUtcMs = Date.UTC(
    parseInt(y, 10),
    parseInt(mon, 10) - 1,
    parseInt(d, 10),
    parseInt(h, 10),
    parseInt(min, 10),
    parseInt(sec, 10),
  );

  // Estimate local offset
  const estDate = new Date(baseUtcMs);
  const estIso = getLocalIso(estDate, timeZoneId);
  const estMatch = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})$/.exec(estIso)!;
  const estLocalMs = Date.UTC(
    parseInt(estMatch[1], 10),
    parseInt(estMatch[2], 10) - 1,
    parseInt(estMatch[3], 10),
    parseInt(estMatch[4], 10),
    parseInt(estMatch[5], 10),
    parseInt(estMatch[6], 10),
  );
  const baseOffsetMinutes = Math.round((estLocalMs - baseUtcMs) / 60000);

  function findMatches(targetStr: string, targetMs: number): number[] {
    const hits: number[] = [];
    for (let off = baseOffsetMinutes - 180; off <= baseOffsetMinutes + 180; off += 1) {
      const candidateUtcMs = targetMs - off * 60000;
      if (getLocalIso(new Date(candidateUtcMs), timeZoneId) === targetStr) {
        if (!hits.includes(candidateUtcMs)) {
          hits.push(candidateUtcMs);
        }
      }
    }
    hits.sort((a, b) => a - b);
    return hits;
  }

  // 1. Try exact local match
  const exactHits = findMatches(targetExact, baseUtcMs);
  if (exactHits.length > 0) {
    // For fold, the earlier UTC instant is exactHits[0] (sorted ascending)
    return new Date(exactHits[0]).toISOString().replace(".000Z", "Z");
  }

  // 2. DST Gap: advance minute by minute until first valid local minute
  for (let advance = 1; advance <= 180; advance++) {
    const nextLocalMs = baseUtcMs + advance * 60000;
    const nextDate = new Date(nextLocalMs);
    const ny = String(nextDate.getUTCFullYear());
    const nm = String(nextDate.getUTCMonth() + 1).padStart(2, "0");
    const nd = String(nextDate.getUTCDate()).padStart(2, "0");
    const nh = String(nextDate.getUTCHours()).padStart(2, "0");
    const nmin = String(nextDate.getUTCMinutes()).padStart(2, "0");
    const targetAdvanced = `${ny}-${nm}-${nd}T${nh}:${nmin}:${sec}`;

    const gapHits = findMatches(targetAdvanced, nextLocalMs);
    if (gapHits.length > 0) {
      return new Date(gapHits[0]).toISOString().replace(".000Z", "Z");
    }
  }

  throw new Error(`Unable to resolve local time ${localIso} in timezone ${timeZoneId}`);
}

export function calculateDailySlotInstants(
  dateStr: string,
  timeZoneId: string,
  localWindows: string[],
): Array<{ slot: string; instantUtc: string }> {
  const results: Array<{ slot: string; instantUtc: string }> = [];
  for (const slot of localWindows) {
    const instantUtc = resolveLocalToUtcInstant(`${dateStr}T${slot}`, timeZoneId);
    results.push({ slot, instantUtc });
  }
  results.sort((a, b) => a.instantUtc.localeCompare(b.instantUtc));
  return results;
}

export function computeNextScheduledAttempt(
  schedule: RunSchedule,
  referenceDate: Date = new Date(),
): { nextAttemptAt: string; occurrenceKey: string; slot: string } | null {
  if (!schedule.enabled) return null;

  const refIso = referenceDate.toISOString();
  // Get reference date string in schedule's timezone
  const refLocal = getLocalIso(referenceDate, schedule.timeZoneId);
  const refDateStr = refLocal.slice(0, 10);

  // Compute slots for today, tomorrow, and day after tomorrow to be safe
  const candidateDates: string[] = [refDateStr];
  const [y, m, d] = refDateStr.split("-").map(Number);
  const nextDay = new Date(Date.UTC(y, m - 1, d + 1));
  candidateDates.push(nextDay.toISOString().slice(0, 10));
  const dayAfter = new Date(Date.UTC(y, m - 1, d + 2));
  candidateDates.push(dayAfter.toISOString().slice(0, 10));

  for (const dateStr of candidateDates) {
    const slots = calculateDailySlotInstants(dateStr, schedule.timeZoneId, schedule.localWindows);
    for (const item of slots) {
      if (item.instantUtc > refIso) {
        const occurrenceKey = `occ-${dateStr}-${item.slot.replace(":", "")}`;
        return {
          nextAttemptAt: item.instantUtc,
          occurrenceKey,
          slot: item.slot,
        };
      }
    }
  }

  return null;
}

export function evaluateConnectionHealth(
  schedule: RunSchedule | null,
  lastAttemptedAt: string | null,
  lastSuccessfulAt: string | null,
  recentRuns: Array<{ status: string; started_at?: string; error_code?: string | null }> = [],
  referenceDate: Date = new Date(),
): ConnectionHealth {
  if (!schedule || !schedule.enabled) {
    return {
      status: "unconfigured",
      owner: schedule?.owner ?? null,
      isHostManaged: schedule?.owner === "provider",
      isStale: false,
      staleAlert: null,
      lastAttemptedAt,
      lastSuccessfulAt,
      nextAttemptAt: null,
      nextOccurrenceKey: null,
      missedRunsCount: 0,
    };
  }

  const isHostManaged = schedule.owner === "provider";
  const nextInfo = computeNextScheduledAttempt(schedule, referenceDate);

  // Evaluate staleness and failures
  let consecutiveFailures = 0;
  for (const run of recentRuns) {
    if (run.status === "failed") {
      consecutiveFailures++;
    } else if (run.status === "succeeded") {
      break;
    }
  }

  let isStale = false;
  let staleAlert: string | null = null;

  if (lastAttemptedAt && !lastSuccessfulAt) {
    // Has attempted runs but never succeeded
    const hoursSinceAttempt = (referenceDate.getTime() - new Date(lastAttemptedAt).getTime()) / (1000 * 3600);
    if (hoursSinceAttempt > 24 || consecutiveFailures >= 3) {
      isStale = true;
      staleAlert = "No successful sync recorded; consecutive failures detected";
    }
  } else if (lastSuccessfulAt) {
    const hoursSinceSuccess = (referenceDate.getTime() - new Date(lastSuccessfulAt).getTime()) / (1000 * 3600);
    if (hoursSinceSuccess > 24) {
      isStale = true;
      staleAlert = `No successful sync in ${Math.floor(hoursSinceSuccess)} hours`;
    }
  }

  let status: "healthy" | "degraded" | "stale" = "healthy";
  if (isStale) {
    status = "stale";
  } else if (consecutiveFailures > 0 || (recentRuns.length > 0 && recentRuns[0].status === "failed")) {
    status = "degraded";
    if (!staleAlert) {
      staleAlert = "Recent sync attempt failed";
    }
  }

  return {
    status,
    owner: schedule.owner,
    isHostManaged,
    isStale,
    staleAlert,
    lastAttemptedAt,
    lastSuccessfulAt,
    nextAttemptAt: nextInfo?.nextAttemptAt ?? null,
    nextOccurrenceKey: nextInfo?.occurrenceKey ?? null,
    missedRunsCount: consecutiveFailures,
  };
}
