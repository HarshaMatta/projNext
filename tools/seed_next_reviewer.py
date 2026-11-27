#!/usr/bin/env python3
"""Provision, verify, or reset isolated Next Connect reviewer demo workspaces via the public V2 API.

Reads credentials strictly from environment variables and never logs passwords or access tokens.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid

DEFAULT_SUPABASE_URL = "https://qccanuremdtywpaelcwm.supabase.co"
DEFAULT_GATEWAY_URL = "https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2"
DEFAULT_PUBLISHABLE_KEY = "sb_publishable_S9A3ka8A7h9Z5qyEamnfAA__c8ul2nV"

REVIEWER_A_FIXTURES = [
    {"title": "Sample: draft weekly update", "status": "open"},
    {"title": "Sample: completed review task", "status": "completed"},
    {"title": "Sample: follow up", "status": "open"},
    {"title": "Sample: follow up", "status": "open"},
]

REVIEWER_B_FIXTURES = [
    {"title": "Sample: isolated second account task", "status": "open"},
]


def http_json(url: str, method: str = "GET", headers: dict[str, str] | None = None, body: dict | None = None) -> dict | list:
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            raw = resp.read().decode("utf-8")
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as exc:
        raise RuntimeError(f"HTTP {exc.code} on {urllib.parse.urlparse(url).path}") from exc


def sign_in(supabase_url: str, publishable_key: str, email: str, password: str) -> str:
    resp = http_json(
        supabase_url.rstrip("/") + "/auth/v1/token?grant_type=password",
        method="POST",
        headers={"apikey": publishable_key, "Content-Type": "application/json"},
        body={"email": email.strip(), "password": password},
    )
    if not isinstance(resp, dict) or not isinstance(resp.get("access_token"), str) or not resp["access_token"]:
        raise RuntimeError("Authentication response missing access token")
    return resp["access_token"]


def auth_headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}


def fetch_snapshot_tasks(gateway_url: str, token: str, workspace_id: str) -> list[dict]:
    records: list[dict] = []
    page_token: str | None = None
    while True:
        qs = urllib.parse.urlencode(
            {"workspaceId": workspace_id, **({"pageToken": page_token} if page_token else {})}
        )
        page = http_json(
            f"{gateway_url.rstrip('/')}/snapshot?{qs}",
            headers=auth_headers(token),
        )
        if not isinstance(page, dict):
            raise RuntimeError("Invalid snapshot response")
        records.extend(page.get("records", []))
        page_token = page.get("nextPageToken")
        if not page_token:
            break
    return records


def apply_mutation(gateway_url: str, token: str, payload: dict) -> dict:
    res = http_json(
        f"{gateway_url.rstrip('/')}/mutations",
        method="POST",
        headers=auth_headers(token),
        body=payload,
    )
    return res if isinstance(res, dict) else {}


def plan_workspace_sync(
    workspace_id: str, existing_records: list[dict], fixtures: list[dict], reset_extras: bool
) -> list[dict]:
    """Compute valid, idempotent mutations converging workspace_id Inbox tasks to fixtures.

    Matches by (title, status) in Inbox using fresh unique entityIds so deleted fixtures never
    trigger 409 entity_id_conflict during the 30-day soft-delete tombstone window.
    """
    remaining = list(existing_records)
    mutations: list[dict] = []
    unmatched_fixtures: list[dict] = []

    # 1. Exact Inbox (title, status) matches stay untouched.
    for item in fixtures:
        idx = next(
            (
                i for i, r in enumerate(remaining)
                if r.get("projectId") is None and r.get("title") == item["title"] and r.get("status") == item["status"]
            ),
            None,
        )
        if idx is not None:
            remaining.pop(idx)
        else:
            unmatched_fixtures.append(item)

    # 2. Inbox same-title matches with drifted status use explicit complete_task / reopen_task.
    still_needed: list[dict] = []
    for item in unmatched_fixtures:
        idx = next(
            (
                i for i, r in enumerate(remaining)
                if r.get("projectId") is None and r.get("title") == item["title"]
            ),
            None,
        )
        if idx is not None:
            rec = remaining.pop(idx)
            mutations.append({
                "mutationId": f"seed-status-{uuid.uuid4()}",
                "workspaceId": workspace_id,
                "entityId": rec["id"],
                "action": "complete_task" if item["status"] == "completed" else "reopen_task",
                "expectedRevision": int(rec["revision"]),
            })
        else:
            still_needed.append(item)

    # 3. Create remaining missing fixtures with fresh IDs; mark completed using complete_task.
    for item in still_needed:
        entity_id = f"seed-{uuid.uuid4()}"
        mutations.append({
            "mutationId": f"seed-create-{uuid.uuid4()}",
            "workspaceId": workspace_id,
            "entityId": entity_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": item["title"], "projectId": None},
        })
        if item["status"] == "completed":
            mutations.append({
                "mutationId": f"seed-complete-{uuid.uuid4()}",
                "workspaceId": workspace_id,
                "entityId": entity_id,
                "action": "complete_task",
                "expectedRevision": 1,
            })

    # 4. On reset, soft-delete any remaining non-fixture tasks cleanly.
    if reset_extras:
        for rec in sorted(remaining, key=lambda r: r["id"]):
            mutations.append({
                "mutationId": f"reset-del-{uuid.uuid4()}",
                "workspaceId": workspace_id,
                "entityId": rec["id"],
                "action": "delete_task",
                "expectedRevision": int(rec["revision"]),
            })

    return mutations


def revoke_active_connections(gateway_url: str, token: str, workspace_id: str) -> int:
    revoked = 0
    page_token: str | None = None
    while True:
        params = {"workspaceId": workspace_id, "limit": 500}
        if page_token:
            params["pageToken"] = page_token
        qs = urllib.parse.urlencode(params)
        res = http_json(f"{gateway_url.rstrip('/')}/connections?{qs}", headers=auth_headers(token))
        if not isinstance(res, dict):
            break
        for conn in res.get("items", []):
            if conn.get("status") != "active":
                continue
            http_json(
                f"{gateway_url.rstrip('/')}/connections/{urllib.parse.quote(conn['id'], safe='')}",
                method="DELETE",
                headers=auth_headers(token),
                body={
                    "mutationId": f"reset-conn-{uuid.uuid4()}",
                    "workspaceId": workspace_id,
                    "entityId": conn["id"],
                    "action": "revoke_connection",
                    "expectedRevision": int(conn.get("revision", 1)),
                },
            )
            revoked += 1
        page_token = res.get("nextPageToken")
        if not page_token:
            break
    return revoked


def clear_remembered_oauth_grants(supabase_url: str, publishable_key: str, token: str) -> int:
    headers = {"apikey": publishable_key, "Authorization": f"Bearer {token}"}
    grants = http_json(f"{supabase_url.rstrip('/')}/auth/v1/user/oauth/grants", headers=headers)
    if not isinstance(grants, list):
        return 0
    cleared = 0
    seen_clients: set[str] = set()
    for grant in grants:
        client_id = grant.get("client", {}).get("id") if isinstance(grant, dict) else None
        if isinstance(client_id, str) and client_id and client_id not in seen_clients:
            seen_clients.add(client_id)
            qs = urllib.parse.urlencode({"client_id": client_id})
            http_json(
                f"{supabase_url.rstrip('/')}/auth/v1/user/oauth/grants?{qs}",
                method="DELETE",
                headers=headers,
            )
            cleared += 1
    return cleared


def process_account(
    supabase_url: str,
    gateway_url: str,
    publishable_key: str,
    email: str,
    password: str,
    fixtures: list[dict],
    mode: str,
) -> dict:
    token = sign_in(supabase_url, publishable_key, email, password)
    me = http_json(f"{gateway_url.rstrip('/')}/me", headers=auth_headers(token))
    if not isinstance(me, dict):
        raise RuntimeError("Invalid /me response")
    workspace_id = me["workspace"]["id"]
    records = fetch_snapshot_tasks(gateway_url, token, workspace_id)

    if mode == "verify":
        pending_ops = plan_workspace_sync(workspace_id, records, fixtures, reset_extras=False)
        return {
            "workspaceId": workspace_id,
            "taskCount": len(records),
            "ready": len(pending_ops) == 0,
            "missingOperations": len(pending_ops),
        }

    revoked_count = revoke_active_connections(gateway_url, token, workspace_id) if mode == "reset" else 0
    cleared_grants = clear_remembered_oauth_grants(supabase_url, publishable_key, token) if mode == "reset" else 0
    mutations = plan_workspace_sync(workspace_id, records, fixtures, reset_extras=(mode == "reset"))
    for mutation in mutations:
        apply_mutation(gateway_url, token, mutation)

    updated = fetch_snapshot_tasks(gateway_url, token, workspace_id)
    return {
        "workspaceId": workspace_id,
        "appliedMutations": len(mutations),
        "revokedConnections": revoked_count,
        "clearedOAuthGrants": cleared_grants,
        "tasks": [{"id": r["id"], "title": r["title"], "status": r["status"], "revision": r["revision"]} for r in updated],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Seed, verify, or reset Next reviewer demo accounts.")
    parser.add_argument("mode", choices=["setup", "verify", "reset"], help="Operation to run against reviewer accounts")
    args = parser.parse_args(argv)

    supabase_url = os.environ.get("NEXT_SUPABASE_URL", DEFAULT_SUPABASE_URL)
    gateway_url = os.environ.get("NEXT_GATEWAY_URL", DEFAULT_GATEWAY_URL)
    publishable_key = os.environ.get("NEXT_PUBLISHABLE_KEY", DEFAULT_PUBLISHABLE_KEY)
    email_a = os.environ.get("NEXT_REVIEWER_EMAIL", "").strip()
    password_a = os.environ.get("NEXT_REVIEWER_PASSWORD", "")
    if not email_a or not password_a:
        print("Set NEXT_REVIEWER_EMAIL and NEXT_REVIEWER_PASSWORD in environment (never commit credentials).", file=sys.stderr)
        return 2

    email_b = os.environ.get("NEXT_REVIEWER_B_EMAIL", "").strip()
    password_b = os.environ.get("NEXT_REVIEWER_B_PASSWORD", "")
    if bool(email_b) != bool(password_b):
        print("Set both NEXT_REVIEWER_B_EMAIL and NEXT_REVIEWER_B_PASSWORD together, or omit both.", file=sys.stderr)
        return 2

    report: dict[str, object] = {
        "mode": args.mode,
        "accountA": process_account(supabase_url, gateway_url, publishable_key, email_a, password_a, REVIEWER_A_FIXTURES, args.mode),
    }

    if email_b and password_b:
        report["accountB"] = process_account(
            supabase_url, gateway_url, publishable_key, email_b, password_b, REVIEWER_B_FIXTURES, args.mode
        )

    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
