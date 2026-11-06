"""Project the Next tracker onto GitHub Projects using an authenticated gh CLI."""
import argparse
import json
import os
import subprocess
import re


def gh(*args):
    return subprocess.check_output(["gh", *map(str, args)], text=True)


def data(*args):
    return json.loads(gh(*args))


def read_file(repo, path, ref):
    return json.loads(gh("api", "-H", "Accept: application/vnd.github.raw+json",
                         f"repos/{repo}/contents/{path}?ref={ref}"))


def cards(repo, catalog, state, pulls):
    definitions = {item["id"]: item for item in catalog["tasks"]}
    if set(definitions) != set(state["tasks"]):
        raise ValueError("Tracker and catalog task IDs differ")
    for key, item in state["tasks"].items():
        marker = f"<!-- next-project:{repo}:{key} -->"
        links = list(dict.fromkeys(item.get("evidence", [])))
        related = [p for p in pulls if p["url"] in links or
                   re.search(r"(?<![\w-])" + re.escape(key) + r"(?![\w-])", p["title"])]
        status = item["status"]
        column = {"planned": "Todo", "claimed": "In Progress", "in_progress": "In Progress",
                  "blocked": "In Progress", "in_review": "In Progress", "done": "Done"}[status]
        lines = [marker, f"Tracker status: **{status}**", f"Owner: {item.get('owner') or 'unassigned'}",
                 f"Dependencies: {', '.join(definitions[key]['depends_on']) or 'none'}",
                 f"Next: {item.get('next_action') or '—'}", f"Blocker: {item.get('blocker') or '—'}",
                 "", "Pull requests:"]
        for p in related:
            lines.append(f"- [{p['title']}]({p['url']}) · {p['state']} · [checks]({p['url']}/checks)")
        lines.extend(["", "Evidence:", *[f"- {link}" for link in links]])
        yield marker, f"{key} · {definitions[key]['title']}", "\n".join(lines), column


def sync(args):
    repo, owner, number = args.repo, args.owner, args.number
    catalog = read_file(repo, "planning/next-v2/tasks.json", "main")
    state = read_file(repo, "coordination/next-v2/state.json", "coordination/next-v2")
    # --paginate --slurp preserves all pages, including merged/closed PRs.
    pages = data("api", "--paginate", "--slurp", f"repos/{repo}/pulls?state=all&per_page=100")
    pulls = [dict(title=p["title"], url=p["html_url"], state="MERGED" if p["merged_at"] else p["state"].upper())
             for page in pages for p in page]
    project = data("project", "view", number, "--owner", owner, "--format", "json")
    fields = data("project", "field-list", number, "--owner", owner, "--format", "json")["fields"]
    status = next(f for f in fields if f["name"] == "Status")
    opts = {o["name"]: o["id"] for o in status["options"]}
    if not {"Todo", "In Progress", "Done"} <= opts.keys():
        raise ValueError("Board needs Todo, In Progress and Done Status options")
    items = data("project", "item-list", number, "--owner", owner, "--limit", "10000", "--format", "json")
    if items["totalCount"] != len(items["items"]):
        raise ValueError("Incomplete board inventory; refusing to create duplicate items")
    existing = {}
    for i in items["items"]:
        if i.get("content", {}).get("type") != "DraftIssue":
            continue
        first = (i.get("content", {}).get("body") or "").splitlines()[:1]
        if first and first[0].startswith(f"<!-- next-project:{repo}:"):
            if first[0] in existing:
                raise ValueError("Duplicate managed card: " + first[0])
            existing[first[0]] = i
    for marker, title, body, column in cards(repo, catalog, state, pulls):
        item = existing.get(marker)
        if not item:
            item = data("project", "item-create", number, "--owner", owner, "--title", title,
                        "--body", body, "--format", "json")
        elif item["title"] != title or item["content"]["body"] != body:
            gh("project", "item-edit", "--id", item["id"], "--title", title, "--body", body)
        if item.get("status") != column:
            gh("project", "item-edit", "--id", item["id"], "--project-id", project["id"],
               "--field-id", status["id"], "--single-select-option-id", opts[column])
    print(f"Synced {len(state['tasks'])} tasks at revision {state['revision']} to {project['url']}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=os.getenv("GITHUB_REPOSITORY", "HarshaMatta/projNext"))
    parser.add_argument("--owner", required=True)
    parser.add_argument("--number", required=True, type=int)
    sync(parser.parse_args())
