import { gateway } from "./client.js";

export function planningControls(config, token, connection) {
  const box = document.createElement("details");
  const path = "/planning-access?connection=" +
    encodeURIComponent(connection.id);
  function add(tag, text) {
    const element = document.createElement(tag);
    element.textContent = text;
    box.append(element);
    return element;
  }
  add("summary", "ChatGPT planning · " + connection.clientId.slice(-6));
  const status = add("p", "");
  box.ontoggle = async () => {
    if (!box.open) return;
    box.ontoggle = null;
    status.textContent = "Loading…";
    try {
      const data = await gateway(config, token, path);
      const s = data.settings;
      status.textContent =
        "Read only. Existing task permissions stay unchanged. Clear all choices and save to withdraw extra access.";
      function field(text, value) {
        const label = add("label", text + " ");
        const input = document.createElement("input");
        if (typeof value === "boolean") {
          input.type = "checkbox";
          input.checked = value;
          label.prepend(input);
        } else {
          input.value = value;
          label.append(input);
        }

        return input;
      }
      add("h3", "Project creation and workspace management");
      const createProjects = field(
        "Allow ChatGPT to create new projects",
        Boolean(s.createProjects),
      );
      const manageCreatedProjects = field(
        "Allow ChatGPT to manage projects it creates (edit details and read/create/update tasks inside them)",
        Boolean(s.manageCreatedProjects),
      );
      const assistantCreated = new Set(data.assistantCreatedIds ?? []);
      const revokedAssistantIds = new Set();
      if (assistantCreated.size) {
        add("p", "Projects created by ChatGPT (uncheck to revoke assistant management for a project):");
        for (const p of data.projects.filter((q) => assistantCreated.has(q.id))) {
          const keep = field(
            p.name + (p.target ? " · " + p.target : "") + " · assistant-created",
            true,
          );
          keep.onchange = () => {
            if (keep.checked) revokedAssistantIds.delete(p.id);
            else revokedAssistantIds.add(p.id);
          };
        }
      }
      add("h3", "Share project names and targets");
      const base = new Set(connection.grant.projects.projectIds);
      const projects = data.projects.filter((p) => !base.has(p.id) && !(s.manageCreatedProjects && assistantCreated.has(p.id))).map(
        (p) => [
          p.id,
          field(
            p.name + (p.target ? " · " + p.target : "") +
              (data.projects.some((q) => q.id !== p.id && q.name === p.name)
                ? " · " + p.id
                : ""),
            s.projects.includes(p.id),
          ),
        ],
      );
      for (const p of data.projects.filter((p) => base.has(p.id))) {
        add("p", p.name + " · already shared through existing task access");
      }
      const details = field(
        "Share session and deadline details in the Inbox if granted, existing project grants and selected projects",
        s.details,
      );
      const availability = field(
        "Share hours and anonymous busy times across all projects, including private work",
        s.availability,
      );
      add("h3", "Hosted availability");
      add(
        "p",
        "These hours are for ChatGPT only. Gaps protect breaks. Leave empty for unknown hours.",
      );
      const zone = field(
        "Time zone",
        data.version
          ? s.timeZone
          : Intl.DateTimeFormat().resolvedOptions().timeZone,
      );
      const format = (hours) => hours.map((pair) => pair.join("-")).join(", ");
      const hours = field("Daily hours", format(s.hours));
      hours.placeholder = "09:00-12:00, 13:00-17:00";
      add(
        "p",
        "Optional exceptions, one per line. For example, 2026-12-18 09:00-12:00 or a date alone for a day off.",
      );
      const overrides = add("textarea", "");
      overrides.setAttribute("aria-label", "Date overrides");
      overrides.value = Object.entries(s.overrides).map(([date, h]) =>
        date + " " + format(h)
      ).join("\n");
      const off = field(
        "Use Next only. Ignore Apple Calendar when showing openings.",
        s.calendar === "off",
      );
      add(
        "p",
        "Otherwise openings are unknown without a fresh, authorized Calendar snapshot. Offline edits may be missing.",
      );
      const save = add("button", "Save ChatGPT planning permissions");
      const result = add("p", "");
      result.setAttribute("role", "status");
      const parse = (text) =>
        text.trim()
          ? text.split(",").map((pair) => pair.trim().split("-"))
          : [];
      save.onclick = async () => {
        save.disabled = true;
        try {
          const exceptions = {};
          for (
            const line of overrides.value.split("\n").filter((l) => l.trim())
          ) {
            const [date, ...times] = line.trim().split(/\s+/);
            if (
              !/^\d{4}-\d\d-\d\d$/.test(date) || Object.hasOwn(exceptions, date)
            ) throw new Error();
            exceptions[date] = parse(times.join(" "));
          }
          const settings = {
            projects: projects.filter(([, input]) => input.checked).map((
              [id],
            ) => id),
            details: details.checked,
            availability: availability.checked,
            timeZone: zone.value.trim(),
            hours: parse(hours.value),
            overrides: exceptions,
            calendar: off.checked ? "off" : "unknown",
            createProjects: createProjects.checked,
            manageCreatedProjects: manageCreatedProjects.checked,
          };
          if (
            !off.checked && availability.checked && s.snapshot &&
            s.calendar === "snapshot"
          ) {
            settings.calendar = "snapshot";
            settings.snapshot = s.snapshot;
          }
          const saved = await gateway(config, token, path, {
            version: data.version,
            grantVersion: data.grantVersion,
            settings,
            ...(revokedAssistantIds.size ? { revokeAssistantProjectIds: [...revokedAssistantIds] } : {}),
          });
          data.version = saved.version;

          Object.assign(s, {
            snapshot: settings.snapshot,
            calendar: settings.calendar,
          });
          result.textContent =
            "Saved. Changes apply to the next ChatGPT request.";
        } catch (error) {
          result.textContent = error.status === 409
            ? "Access changed. Reload before saving."
            : "Could not confirm the change. Check dates, time zone and ordered hours, or reload and sign in again.";
        } finally {
          save.disabled = false;
        }
      };
    } catch {
      status.textContent =
        "Planning settings unavailable. Reload and sign in again.";
    }
  };
  return box;
}

// Only single-task operations. The gateway checks the original plan digest,
// proposal revision, live grants and task revision again at decision time.
export function taskDecisions(config, token, connection) {
  const box = document.createElement("details");
  const title = document.createElement("summary");
  title.textContent = "Review pending ChatGPT task changes";
  box.append(title);
  box.ontoggle = async () => {
    if (!box.open) return;
    box.ontoggle = null;
    const message = document.createElement("p");
    box.append(message);
    message.textContent = "Checking for changes…";
    const params = new URLSearchParams({
      workspaceId: connection.workspaceId,
      connectionId: connection.id,
      status: "pending",
      view: "owner_task_review",
    });
    try {
      let count = 0;
      while (true) {
        const page = await gateway(config, token, "/proposals?" + params);
        for (const p of page.items) {
          const task = p.currentTask, effect = p.reviewedEffects?.[0];
          if (
            !task || p.sourceConnectionId !== connection.id ||
            p.reviewedEffects?.length !== 1 ||
            effect.entityId !== task.id ||
            effect.expectedRevision !== task.revision ||
            !["delete_task", "update_task", "complete_task", "reopen_task"]
              .includes(effect.action)
          ) continue;
          count++;
          const section = document.createElement("section");
          const description = document.createElement("p");
          description.textContent = [
            task.project ?? "Inbox",
            task.title,
            task.due,
            task.id,
          ].filter(Boolean).join(" · ");
          const changes = document.createElement("pre");
          const deleting = effect.action === "delete_task";
          changes.textContent = deleting
            ? "Move this task to Trash"
            : effect.action.replaceAll("_", " ") + " " +
              JSON.stringify(effect.data ?? {}, null, 2);
          const accept = document.createElement("button"),
            reject = document.createElement("button");
          accept.textContent = deleting ? "Move to Trash" : "Apply change";
          reject.textContent = "Reject";
          section.append(description, changes, accept, reject);
          box.append(section);
          async function decide(decision) {
            if (
              decision === "accept" &&
              !window.confirm(
                "Confirm this exact change?\n" + description.textContent +
                  "\n" + changes.textContent,
              )
            ) return;
            accept.disabled = reject.disabled = true;
            const body = {
              planId: p.planId,
              mutationId: crypto.randomUUID(),
              expectedRevision: p.revision,
              payloadSha256: p.payloadSha256,
              decision,
            };
            try {
              const result = await gateway(
                config,
                token,
                "/proposals/" + encodeURIComponent(p.id) + "/decision",
                body,
              );
              if (!result.receipt?.receiptId) throw new Error();
              section.textContent = decision === "accept"
                ? "Saved on the server. Devices will sync when online."
                : "Rejected.";
            } catch {
              section.textContent =
                "Decision unconfirmed. Reload and check the task before trying again.";
            }
          }
          accept.onclick = () => decide("accept");
          reject.onclick = () => decide("reject");
        }
        if (!page.nextPageToken) break;
        params.set("pageToken", page.nextPageToken);
      }
      message.textContent = count
        ? "Check the task and proposed change before approving."
        : "No current single-task changes to review.";
    } catch {
      message.textContent =
        "Could not load all changes. Reload and sign in again.";
    }
  };
  return box;
}
