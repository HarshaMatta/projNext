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
    {"id": "sample-weekly-update", "title": "Sample: draft weekly update", "status": "open"},
    {"id": "sample-completed-item", "title": "Sample: completed review task", "status": "completed"},
    {"id": "sample-follow-up-a", "title": "Sample: follow up", "status": "open"},
    {"id": "sample-follow-up-b", "title": "Sample: follow up", "status": "open"},
]

REVIEWER_B_FIXTURES = [
    {"id": "sample-account-b-only", "title": "Sample: isolated second account task", "status": "open"},
]


def http_json(url: str, method: str = "GET", headers: dict[str, str] | None = None, body: dict | None = None) -> dict:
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
    token = resp.get("access_token")
    if not isinstance(token, str) or not token:
        raise RuntimeError("Authentication response missing access token")
    return token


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
        records.extend(page.get("records", []))
        page_token = page.get("nextPageToken")
        if not page_token:
            break
    return records


def apply_mutation(gateway_url: str, token: str, payload: dict) -> dict:
    return http_json(
        f"{gateway_url.rstrip('/')}/mutations",
        method="POST",
        headers=auth_headers(token),
        body=payload,
    )


def plan_workspace_sync(
    workspace_id: str, existing_records: list[dict], fixtures: list[dict], reset_extras: bool
) -> list[dict]:
    """Compute idempotent create/update/delete mutations to converge workspace_id to fixtures."""
    by_id = {r["id"]: r for r in existing_records}
    fixture_ids = {f["id"] for f in fixtures}
    mutations: list[dict] = []

    if reset_extras:
        for rec in sorted(existing_records, key=lambda r: r["id"]):
            if rec["id"] not in fixture_ids:
                mutations.append({
                    "mutationId": f"reset-del-{uuid.uuid4()}",
                    "workspaceId": workspace_id,
                    "entityId": rec["id"],
                    "action": "delete_task",
                    "expectedRevision": int(rec["revision"]),
                })

    for item in fixtures:
        current = by_id.get(item["id"])
        if current is None:
            mutations.append({
                "mutationId": f"seed-create-{uuid.uuid4()}",
                "workspaceId": workspace_id,
                "entityId": item["id"],
                "action": "create_task",
                "expectedRevision": 0,
                "data": {"title": item["title"], "projectId": None},
            })
            if item["status"] == "completed":
                mutations.append({
                    "mutationId": f"seed-complete-{uuid.uuid4()}",
                    "workspaceId": workspace_id,
                    "entityId": item["id"],
                    "action": "update_task",
                    "expectedRevision": 1,
                    "data": {"status": "completed"},
                })
        else:
            patch: dict[str, object] = {}
            if current.get("title") != item["title"]:
                patch["title"] = item["title"]
            if current.get("status") != item["status"]:
                patch["status"] = item["status"]
            if current.get("projectId") is not None:
                patch["projectId"] = None
            if patch:
                mutations.append({
                    "mutationId": f"seed-upd-{uuid.uuid4()}",
                    "workspaceId": workspace_id,
                    "entityId": item["id"],
                    "action": "update_task",
                    "expectedRevision": int(current["revision"]),
                    "data": patch,
                })
    return mutations


def revoke_active_connections(gateway_url: str, token: str, workspace_id: str) -> int:
    qs = urllib.parse.urlencode({"workspaceId": workspace_id, "limit": 500})
    res = http_json(f"{gateway_url.rstrip('/')}/connections?{qs}", headers=auth_headers(token))
    revoked = 0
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
    return revoked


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
    workspace_id = me["workspace"]["id"]
    records = fetch_snapshot_tasks(gateway_url, token, workspace_id)

    if mode == "verify":
        by_id = {r["id"]: r for r in records}
        missing = [f["id"] for f in fixtures if f["id"] not in by_id]
        mismatched = [
            f["id"] for f in fixtures
            if f["id"] in by_id and (by_id[f["id"]].get("title") != f["title"] or by_id[f["id"]].get("status") != f["status"])
        ]
        return {"workspaceId": workspace_id, "taskCount": len(records), "missing": missing, "mismatched": mismatched}

    revoked_count = revoke_active_connections(gateway_url, token, workspace_id) if mode == "reset" else 0
    mutations = plan_workspace_sync(workspace_id, records, fixtures, reset_extras=(mode == "reset"))
    for mutation in mutations:
        apply_mutation(gateway_url, token, mutation)

    updated = fetch_snapshot_tasks(gateway_url, token, workspace_id)
    return {
        "workspaceId": workspace_id,
        "appliedMutations": len(mutations),
        "revokedConnections": revoked_count,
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

    report: dict[str, object] = {
        "mode": args.mode,
        "accountA": process_account(supabase_url, gateway_url, publishable_key, email_a, password_a, REVIEWER_A_FIXTURES, args.mode),
    }

    email_b = os.environ.get("NEXT_REVIEWER_B_EMAIL", "").strip()
    password_b = os.environ.get("NEXT_REVIEWER_B_PASSWORD", "")
    if email_b and password_b:
        report["accountB"] = process_account(
            supabase_url, gateway_url, publishable_key, email_b, password_b, REVIEWER_B_FIXTURES, args.mode
        )

    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
