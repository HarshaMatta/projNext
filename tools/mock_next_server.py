#!/usr/bin/env python3
"""Disposable Next V2 Mock Server for Connector Verification (NX-002).

Implements the Next V2 OpenAPI 3.1 specification and Model Context Protocol (MCP)
tool interfaces using only the Python standard library.

Zero third-party dependencies: runs on any standard Python 3.9+ installation.
"""

from __future__ import annotations

import argparse
import base64
from datetime import datetime, timedelta, timezone
import hashlib
import http.server
import json
import os
import signal
import socket
import sys
import threading
from typing import Any, Dict, List, Optional, Tuple, Type
import urllib.parse
import uuid

# -----------------------------------------------------------------------------
# 1. Constants & Schema Templates
# -----------------------------------------------------------------------------

DEFAULT_WORKSPACE_ID = "ws-synthetic-01"
DEFAULT_USER_ID = "00000000-0000-0000-0000-000000000001"
DEFAULT_ACTOR_ID = "actor-chatgpt-01"
DEFAULT_CONNECTION_ID = "conn-chatgpt-01"
DEFAULT_CLIENT_ID = "client-chatgpt-web"


def utc_now_iso() -> str:
    """Return current timestamp formatted as ISO-8601 UTC string."""
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def compute_payload_sha256(payload: Dict[str, Any]) -> str:
    """Calculate canonical SHA-256 hash conforming to Next V2 specifications."""
    canonical_json = json.dumps(payload, sort_keys=True, separators=(',', ':'))
    return hashlib.sha256(canonical_json.encode("utf-8")).hexdigest()


# -----------------------------------------------------------------------------
# 2. Thread-Safe In-Memory State Store
# -----------------------------------------------------------------------------

class MockNextStore:
    """Thread-safe in-memory store for Next V2 entities, revisions, and receipts."""

    def __init__(self, workspace_id: str = DEFAULT_WORKSPACE_ID, record_path: Optional[str] = None):
        self.lock = threading.RLock()
        self.workspace_id = workspace_id
        self.record_path = record_path

        # Identity
        self.user_id = DEFAULT_USER_ID
        self.actor_id = DEFAULT_ACTOR_ID
        self.connection_id = DEFAULT_CONNECTION_ID
        self.client_id = DEFAULT_CLIENT_ID

        # Storage
        self.workspace = {
            "id": self.workspace_id,
            "ownerUserId": self.user_id,
            "kind": "personal",
            "createdAt": utc_now_iso()
        }
        self.principal = {
            "kind": "owner",
            "subjectUserId": self.user_id,
            "workspaceId": self.workspace_id,
            "connectionId": self.connection_id,
            "clientId": self.client_id,
            "actorId": self.actor_id
        }
        self.tasks: Dict[str, Dict[str, Any]] = {}
        self.receipts: Dict[str, Dict[str, Any]] = {}            # mutationId -> receipt
        self.payload_hashes: Dict[str, str] = {}                 # mutationId -> sha256
        self.runs: Dict[str, Dict[str, Any]] = {}                # runId -> Run
        self.runs_by_occurrence: Dict[str, str] = {}             # conn:occ -> runId
        self.receipts_by_run: Dict[str, Dict[str, Any]] = {}     # conn:occ -> receipt
        self.history: List[Dict[str, Any]] = []                  # chronological receipts
        self.sequence: int = 0

    def reset(self) -> None:
        """Reset store to pristine state."""
        with self.lock:
            self.tasks.clear()
            self.receipts.clear()
            self.payload_hashes.clear()
            self.runs.clear()
            self.runs_by_occurrence.clear()
            self.receipts_by_run.clear()
            self.history.clear()
            self.sequence = 0

    def record_receipt(self, receipt: Dict[str, Any]) -> None:
        """Append receipt to in-memory history and optional record file on disk."""
        self.history.append(receipt)
        if self.record_path:
            try:
                os.makedirs(os.path.dirname(os.path.abspath(self.record_path)), exist_ok=True)
                with open(self.record_path, "w", encoding="utf-8") as f:
                    json.dump(self.history, f, indent=2)
            except Exception as e:
                sys.stderr.write(f"Warning: Failed to persist receipt to {self.record_path}: {e}\n")

    # -------------------------------------------------------------------------
    # Profile & Read Queries
    # -------------------------------------------------------------------------

    def get_profile(self, requested_workspace_id: Optional[str] = None) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if requested_workspace_id and requested_workspace_id != self.workspace_id:
                return 403, {
                    "code": "permission_denied",
                    "message": "Cross-workspace access denied; unauthorized context boundary.",
                    "retryable": False
                }
            return 200, {
                "principal": dict(self.principal),
                "workspace": dict(self.workspace)
            }

    def list_tasks(
        self,
        requested_workspace_id: Optional[str] = None,
        project_id: Optional[str] = None,
        status: Optional[str] = None,
        limit: int = 50,
        page_token: Optional[str] = None
    ) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if requested_workspace_id and requested_workspace_id != self.workspace_id:
                return 403, {
                    "code": "permission_denied",
                    "message": "Cross-workspace access denied; unauthorized context boundary.",
                    "retryable": False
                }

            # Filter live tasks
            live_tasks = [t for t in self.tasks.values() if t.get("deletedAt") is None]

            if project_id is not None:
                live_tasks = [t for t in live_tasks if t.get("projectId") == project_id]
            if status is not None:
                live_tasks = [t for t in live_tasks if t.get("status") == status]

            # Sort deterministically by createdAt, id
            live_tasks.sort(key=lambda x: (x.get("createdAt", ""), x.get("id", "")))

            # Pagination offset
            offset = 0
            if page_token:
                try:
                    offset = int(base64.b64decode(page_token).decode("utf-8"))
                except Exception:
                    offset = 0

            slice_items = live_tasks[offset : offset + limit]
            next_offset = offset + limit
            next_token = (
                base64.b64encode(str(next_offset).encode("utf-8")).decode("utf-8")
                if next_offset < len(live_tasks)
                else None
            )

            return 200, {
                "items": slice_items,
                "nextPageToken": next_token
            }

    def get_task(self, task_id: str, requested_workspace_id: Optional[str] = None) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if requested_workspace_id and requested_workspace_id != self.workspace_id:
                return 403, {
                    "code": "permission_denied",
                    "message": "Cross-workspace access denied; unauthorized context boundary.",
                    "retryable": False
                }

            if task_id not in self.tasks:
                return 404, {
                    "code": "not_found",
                    "message": f"Task '{task_id}' not found.",
                    "retryable": False
                }

            task = self.tasks[task_id]
            if task.get("deletedAt") is not None:
                return 410, {
                    "code": "content_purged",
                    "entityId": task_id,
                    "message": "Task has been deleted.",
                    "retryable": False
                }

            return 200, dict(task)

    # -------------------------------------------------------------------------
    # Atomic Mutation Engine
    # -------------------------------------------------------------------------

    def apply_mutation(self, req: Dict[str, Any], actor_id: Optional[str] = None) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if not isinstance(req, dict):
                return 400, {
                    "code": "invalid_request",
                    "message": "Expected JSON object request body.",
                    "retryable": False
                }

            actor = actor_id or self.actor_id
            mut_id = req.get("mutationId")
            ws_id = req.get("workspaceId")
            entity_id = req.get("entityId")
            action = req.get("action")
            expected_rev = req.get("expectedRevision")

            # 1. Validation of required envelope fields
            if not all([mut_id, ws_id, entity_id, action is not None, expected_rev is not None]):
                return 400, {
                    "code": "invalid_request",
                    "message": "Missing required mutation fields (mutationId, workspaceId, entityId, action, expectedRevision).",
                    "retryable": False
                }

            # Validate 'data' payload type
            if "data" in req:
                if not isinstance(req["data"], dict):
                    return 400, {
                        "code": "invalid_request",
                        "message": "Field 'data' must be a JSON object.",
                        "retryable": False
                    }
                data = req["data"]
            elif action in ("create_task", "update_task"):
                return 400, {
                    "code": "invalid_request",
                    "message": "Field 'data' must be a JSON object.",
                    "retryable": False
                }
            else:
                data = {}

            # 2. Cross-workspace boundary check
            if ws_id != self.workspace_id:
                return 403, {
                    "code": "permission_denied",
                    "message": "Cross-workspace access denied; unauthorized context boundary.",
                    "retryable": False
                }

            payload_hash = compute_payload_sha256(req)

            # 3. Idempotency Check
            if mut_id in self.receipts:
                if self.payload_hashes[mut_id] != payload_hash:
                    return 409, {
                        "code": "idempotency_payload_mismatch",
                        "mutationId": mut_id,
                        "message": f"Mutation ID {mut_id} already committed with differing payload SHA-256 digest.",
                        "retryable": False
                    }
                # Exact replay: return original receipt without state mutation
                return 200, self.receipts[mut_id]

            now = utc_now_iso()
            before_rev: int = 0
            after_rev: int = 1

            # 4. Action Handlers
            if action == "create_task":
                if expected_rev != 0:
                    return 409, {
                        "code": "revision_conflict",
                        "mutationId": mut_id,
                        "entityId": entity_id,
                        "expectedRevision": expected_rev,
                        "currentRevision": 0,
                        "message": "create_task requires expectedRevision=0.",
                        "retryable": False
                    }
                if entity_id in self.tasks:
                    return 409, {
                        "code": "entity_id_conflict",
                        "mutationId": mut_id,
                        "entityId": entity_id,
                        "message": "Entity ID already exists in workspace.",
                        "retryable": False
                    }
                title = data.get("title")
                if not title or not title.strip():
                    return 400, {
                        "code": "invalid_request",
                        "message": "Task title is required and cannot be blank.",
                        "retryable": False
                    }

                new_task = {
                    "id": entity_id,
                    "workspaceId": ws_id,
                    "revision": 1,
                    "createdAt": now,
                    "updatedAt": now,
                    "deletedAt": None,
                    "projectId": data.get("projectId"),
                    "parentId": data.get("parentId"),
                    "sortKey": data.get("sortKey", "a0"),
                    "title": title,
                    "descriptionMarkdown": data.get("descriptionMarkdown", ""),
                    "status": "open",
                    "completedAt": None,
                    "due": data.get("due"),
                    "priority": data.get("priority"),
                    "estimateSeconds": data.get("estimateSeconds"),
                    "spentSeconds": 0,
                    "tags": data.get("tags", []),
                    "links": data.get("links", []),
                    "recurrence": None,
                    "fieldStates": [],
                    "purgeAfter": None
                }
                self.tasks[entity_id] = new_task
                before_rev = 0
                after_rev = 1

            elif action in ("update_task", "complete_task", "reopen_task", "delete_task"):
                if entity_id not in self.tasks:
                    return 400, {
                        "code": "not_found",
                        "message": f"Task '{entity_id}' not found.",
                        "retryable": False
                    }
                task = self.tasks[entity_id]

                if task.get("deletedAt") is not None:
                    return 409, {
                        "code": "entity_deleted",
                        "mutationId": mut_id,
                        "entityId": entity_id,
                        "deletedRevision": task["revision"],
                        "message": "Deleted task cannot be recreated by stale update.",
                        "retryable": False
                    }

                if task["revision"] != expected_rev:
                    return 409, {
                        "code": "revision_conflict",
                        "mutationId": mut_id,
                        "entityId": entity_id,
                        "expectedRevision": expected_rev,
                        "currentRevision": task["revision"],
                        "message": f"Target entity {entity_id} has advanced to revision {task['revision']}; mutation expected revision {expected_rev}.",
                        "retryable": False
                    }

                before_rev = task["revision"]
                after_rev = before_rev + 1
                task["revision"] = after_rev
                task["updatedAt"] = now

                if action == "update_task":
                    patch_fields = (
                        "title", "descriptionMarkdown", "projectId", "parentId",
                        "due", "priority", "estimateSeconds", "spentSeconds",
                        "tags", "links", "sortKey"
                    )
                    for k in patch_fields:
                        if k in data:
                            task[k] = data[k]

                elif action == "complete_task":
                    task["status"] = "completed"
                    task["completedAt"] = now

                elif action == "reopen_task":
                    task["status"] = "open"
                    task["completedAt"] = None

                elif action == "delete_task":
                    task["deletedAt"] = now
                    # 30 day purge window
                    purge_time = datetime.now(timezone.utc) + timedelta(days=30)
                    task["purgeAfter"] = purge_time.strftime("%Y-%m-%dT%H:%M:%SZ")

            else:
                return 400, {
                    "code": "invalid_request",
                    "message": f"Unsupported mutation action '{action}'.",
                    "retryable": False
                }

            # 5. Commit Receipt
            self.sequence += 1
            receipt = {
                "receiptId": f"rcpt-{uuid.uuid4().hex[:12]}",
                "mutationId": mut_id,
                "workspaceId": ws_id,
                "actorId": actor,
                "action": action,
                "entityType": "task",
                "entityId": entity_id,
                "beforeRevision": before_rev,
                "afterRevision": after_rev,
                "changeId": f"chg-{self.sequence}",
                "sequence": self.sequence,
                "committedAt": now,
                "outcome": "applied",
                "payloadSha256": payload_hash
            }

            self.receipts[mut_id] = receipt
            self.payload_hashes[mut_id] = payload_hash
            self.record_receipt(receipt)

            return 200, receipt

    # -------------------------------------------------------------------------
    # Automation Run Lifecycle (`/v2/runs`)
    # -------------------------------------------------------------------------

    def start_run(self, req: Dict[str, Any]) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if not isinstance(req, dict):
                return 400, {
                    "code": "invalid_request",
                    "message": "Expected JSON object request body.",
                    "retryable": False
                }

            conn_id = req.get("connectionId") or self.connection_id
            occ_key = req.get("occurrenceKey")
            sched_for = req.get("scheduledFor") or utc_now_iso()
            action = req.get("action")
            mut_id = req.get("mutationId") or f"mut-run-{uuid.uuid4().hex[:12]}"
            run_id = req.get("runId") or f"run-{uuid.uuid4().hex[:12]}"
            expected_rev = req.get("expectedRevision")

            if not occ_key:
                return 400, {
                    "code": "invalid_request",
                    "message": "Missing required field 'occurrenceKey'.",
                    "retryable": False
                }

            ws_id = req.get("workspaceId")
            if ws_id != self.workspace_id:
                return 403, {
                    "code": "permission_denied",
                    "message": "Forbidden",
                    "retryable": False
                }

            payload_hash = compute_payload_sha256(req)

            # Duplicate mutationId idempotency verification
            if mut_id in self.receipts:
                if self.payload_hashes.get(mut_id) != payload_hash:
                    return 409, {
                        "code": "idempotency_payload_mismatch",
                        "message": "Mutation key reused with conflicting payload.",
                        "retryable": False
                    }
                lookup_key = f"{conn_id}:{occ_key}"
                if lookup_key in self.runs_by_occurrence:
                    existing_run_id = self.runs_by_occurrence[lookup_key]
                    existing_receipt = self.receipts_by_run.get(lookup_key) or self.receipts.get(mut_id)
                    return 200, {
                        "record": self.runs[existing_run_id],
                        "receipt": existing_receipt
                    }

            lookup_key = f"{conn_id}:{occ_key}"

            # Idempotency / Deduplication check
            if lookup_key in self.runs_by_occurrence:
                existing_run_id = self.runs_by_occurrence[lookup_key]
                existing_receipt = self.receipts_by_run.get(lookup_key) or self.receipts.get(mut_id, {
                    "receiptId": f"rcpt-dedup-{existing_run_id}",
                    "mutationId": mut_id,
                    "workspaceId": self.workspace_id,
                    "actorId": self.actor_id,
                    "action": "create_task" if action == "recurring_sync" else "start_run",
                    "entityType": "task" if action == "recurring_sync" else "run",
                    "entityId": existing_run_id,
                    "beforeRevision": 0,
                    "afterRevision": 1,
                    "changeId": f"chg-{self.sequence}",
                    "sequence": self.sequence,
                    "committedAt": utc_now_iso(),
                    "outcome": "applied",
                    "payloadSha256": payload_hash
                })
                return 200, {
                    "record": self.runs[existing_run_id],
                    "receipt": existing_receipt
                }

            now = utc_now_iso()

            # Handle scheduled recurring sync action
            if action == "recurring_sync":
                # Synthesize a recurring sync task and receipt
                sync_task_id = f"task-sync-{uuid.uuid4().hex[:8]}"
                self.tasks[sync_task_id] = {
                    "id": sync_task_id,
                    "workspaceId": self.workspace_id,
                    "revision": 1,
                    "createdAt": now,
                    "updatedAt": now,
                    "deletedAt": None,
                    "projectId": "proj-general",
                    "parentId": None,
                    "sortKey": "a0",
                    "title": f"Scheduled Sync ({occ_key})",
                    "descriptionMarkdown": "Automated recurring sync task executed unattended.",
                    "status": "open",
                    "completedAt": None,
                    "due": None,
                    "priority": "P2",
                    "estimateSeconds": None,
                    "spentSeconds": 0,
                    "tags": ["automated-sync"],
                    "links": [],
                    "recurrence": None,
                    "fieldStates": [],
                    "purgeAfter": None
                }

                self.sequence += 1
                receipt = {
                    "receiptId": f"rcpt-{uuid.uuid4().hex[:12]}",
                    "mutationId": mut_id,
                    "workspaceId": self.workspace_id,
                    "actorId": self.actor_id,
                    "action": "create_task",
                    "entityType": "task",
                    "entityId": sync_task_id,
                    "beforeRevision": 0,
                    "afterRevision": 1,
                    "changeId": f"chg-{self.sequence}",
                    "sequence": self.sequence,
                    "committedAt": now,
                    "outcome": "applied",
                    "payloadSha256": payload_hash
                }

                run_record = {
                    "id": run_id,
                    "workspaceId": self.workspace_id,
                    "revision": 1,
                    "createdAt": now,
                    "updatedAt": now,
                    "deletedAt": None,
                    "connectionId": conn_id,
                    "occurrenceKey": occ_key,
                    "scheduledFor": sched_for,
                    "startedAt": now,
                    "finishedAt": now,
                    "status": "completed",
                    "effectPlanId": None,
                    "counts": {
                        "observed": 1,
                        "applied": 1,
                        "proposed": 0,
                        "rejected": 0
                    },
                    "errorCode": None,
                    "sourceHealth": "healthy"
                }

                self.runs[run_id] = run_record
                self.runs_by_occurrence[lookup_key] = run_id
                self.receipts[mut_id] = receipt
                self.receipts_by_run[lookup_key] = receipt
                self.payload_hashes[mut_id] = payload_hash
                self.record_receipt(receipt)

                return 200, {
                    "record": run_record,
                    "receipt": receipt
                }

            # Standard start_run behavior
            if expected_rev is not None and expected_rev != 0:
                return 409, {
                    "code": "revision_conflict",
                    "mutationId": mut_id,
                    "entityId": run_id,
                    "expectedRevision": expected_rev,
                    "currentRevision": 0,
                    "message": "start_run requires expectedRevision=0.",
                    "retryable": False
                }

            run_record = {
                "id": run_id,
                "workspaceId": self.workspace_id,
                "revision": 1,
                "createdAt": now,
                "updatedAt": now,
                "deletedAt": None,
                "connectionId": conn_id,
                "occurrenceKey": occ_key,
                "scheduledFor": sched_for,
                "startedAt": now,
                "finishedAt": None,
                "status": "running",
                "effectPlanId": None,
                "counts": {
                    "observed": 0,
                    "applied": 0,
                    "proposed": 0,
                    "rejected": 0
                },
                "errorCode": None,
                "sourceHealth": "healthy"
            }

            self.sequence += 1
            receipt = {
                "receiptId": f"rcpt-{uuid.uuid4().hex[:12]}",
                "mutationId": mut_id,
                "workspaceId": self.workspace_id,
                "actorId": self.actor_id,
                "action": "start_run",
                "entityType": "run",
                "entityId": run_id,
                "beforeRevision": 0,
                "afterRevision": 1,
                "changeId": f"chg-{self.sequence}",
                "sequence": self.sequence,
                "committedAt": now,
                "outcome": "applied",
                "payloadSha256": payload_hash
            }

            self.runs[run_id] = run_record
            self.runs_by_occurrence[lookup_key] = run_id
            self.receipts[mut_id] = receipt
            self.receipts_by_run[lookup_key] = receipt
            self.payload_hashes[mut_id] = payload_hash
            self.record_receipt(receipt)

            return 200, {
                "record": run_record,
                "receipt": receipt
            }

    def report_run_outcome(self, run_id: str, req: Dict[str, Any]) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if run_id not in self.runs:
                return 404, {
                    "code": "not_found",
                    "message": f"Run '{run_id}' not found.",
                    "retryable": False
                }

            run = self.runs[run_id]
            expected_rev = req.get("expectedRevision")
            status = req.get("status")
            effect_plan_id = req.get("effectPlanId")
            receipt_ids = req.get("receiptIds", [])
            error_code = req.get("errorCode")
            source_health = req.get("sourceHealth", "healthy")
            mut_id = req.get("mutationId")

            if not all([expected_rev is not None, status, mut_id]):
                return 400, {
                    "code": "invalid_request",
                    "message": "Missing required RunOutcomeData fields.",
                    "retryable": False
                }

            payload_hash = compute_payload_sha256(req)
            if mut_id in self.receipts:
                if self.payload_hashes[mut_id] != payload_hash:
                    return 409, {
                        "code": "idempotency_payload_mismatch",
                        "mutationId": mut_id,
                        "message": "Outcome report payload mismatch.",
                        "retryable": False
                    }
                return 200, {
                    "record": run,
                    "receipt": self.receipts[mut_id]
                }

            if run["revision"] != expected_rev:
                return 409, {
                    "code": "revision_conflict",
                    "mutationId": mut_id,
                    "entityId": run_id,
                    "expectedRevision": expected_rev,
                    "currentRevision": run["revision"],
                    "message": "Run revision conflict.",
                    "retryable": False
                }

            now = utc_now_iso()
            before_rev = run["revision"]
            after_rev = before_rev + 1

            run["revision"] = after_rev
            run["updatedAt"] = now
            run["status"] = status
            run["effectPlanId"] = effect_plan_id
            run["errorCode"] = error_code
            run["sourceHealth"] = source_health
            if status in ("succeeded", "partial", "failed", "cancelled", "missed"):
                run["finishedAt"] = now

            # Derive applied counts
            applied_count = len(receipt_ids)
            run["counts"] = {
                "observed": applied_count,
                "applied": applied_count,
                "proposed": 0,
                "rejected": 0 if status == "succeeded" else 1
            }

            self.sequence += 1
            receipt = {
                "receiptId": f"rcpt-{uuid.uuid4().hex[:12]}",
                "mutationId": mut_id,
                "workspaceId": self.workspace_id,
                "actorId": self.actor_id,
                "action": "report_run_outcome",
                "entityType": "run",
                "entityId": run_id,
                "beforeRevision": before_rev,
                "afterRevision": after_rev,
                "changeId": f"chg-{self.sequence}",
                "sequence": self.sequence,
                "committedAt": now,
                "outcome": "applied",
                "payloadSha256": payload_hash
            }

            self.receipts[mut_id] = receipt
            self.payload_hashes[mut_id] = payload_hash
            self.record_receipt(receipt)

            return 200, {
                "record": run,
                "receipt": receipt
            }

    def list_runs(self, requested_workspace_id: Optional[str] = None, limit: int = 50) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if requested_workspace_id and requested_workspace_id != self.workspace_id:
                return 403, {
                    "code": "permission_denied",
                    "message": "Forbidden",
                    "retryable": False
                }
            items = list(self.runs.values())
            return 200, {
                "items": items[:limit],
                "nextPageToken": None
            }

    def get_run(self, run_id: str, requested_workspace_id: Optional[str] = None) -> Tuple[int, Dict[str, Any]]:
        with self.lock:
            if requested_workspace_id and requested_workspace_id != self.workspace_id:
                return 403, {
                    "code": "permission_denied",
                    "message": "Forbidden",
                    "retryable": False
                }
            if run_id not in self.runs:
                return 404, {"code": "not_found", "message": f"Run '{run_id}' not found.", "retryable": False}
            return 200, dict(self.runs[run_id])


class NextMockState(MockNextStore):
    """Compatibility subclass for NextMockState."""
    pass


# -----------------------------------------------------------------------------
# 3. Model Context Protocol (MCP) Tool Bridge
# -----------------------------------------------------------------------------

class MCPHandler:
    """Dispatches JSON-RPC 2.0 MCP tool calls to the store."""

    def __init__(self, store: MockNextStore):
        self.store = store

    def get_tool_definitions(self) -> List[Dict[str, Any]]:
        return [
            {
                "name": "list_tasks",
                "description": "List active tasks in the Next V2 workspace with optional project and status filters.",
                "category": "read",
                "sensitivity": "read",
                "inputSchema": {
                    "type": "object",
                    "properties": {
                        "projectId": {"type": "string"},
                        "status": {"type": "string", "enum": ["open", "completed"]},
                        "limit": {"type": "integer", "default": 50}
                    }
                }
            },
            {
                "name": "get_task",
                "description": "Retrieve full details and current revision of a specific task.",
                "category": "read",
                "sensitivity": "read",
                "inputSchema": {
                    "type": "object",
                    "properties": {
                        "taskId": {"type": "string"}
                    },
                    "required": ["taskId"]
                }
            },
            {
                "name": "create_task",
                "description": "Atomically create a new task in the Next workspace.",
                "category": "ordinary_write",
                "sensitivity": "ordinary_write",
                "inputSchema": {
                    "type": "object",
                    "properties": {
                        "mutationId": {"type": "string"},
                        "entityId": {"type": "string"},
                        "title": {"type": "string"},
                        "descriptionMarkdown": {"type": "string"},
                        "priority": {"type": "string", "enum": ["P1", "P2", "P3", "P4"]}
                    },
                    "required": ["mutationId", "entityId", "title"]
                }
            },
            {
                "name": "update_task",
                "description": "Atomically update fields of an existing task using its expected revision.",
                "category": "ordinary_write",
                "sensitivity": "ordinary_write",
                "inputSchema": {
                    "type": "object",
                    "properties": {
                        "mutationId": {"type": "string"},
                        "entityId": {"type": "string"},
                        "expectedRevision": {"type": "integer"},
                        "patch": {"type": "object"}
                    },
                    "required": ["mutationId", "entityId", "expectedRevision", "patch"]
                }
            },
            {
                "name": "complete_task",
                "description": "Atomically mark an existing task as completed.",
                "category": "ordinary_write",
                "sensitivity": "ordinary_write",
                "inputSchema": {
                    "type": "object",
                    "properties": {
                        "mutationId": {"type": "string"},
                        "entityId": {"type": "string"},
                        "expectedRevision": {"type": "integer"}
                    },
                    "required": ["mutationId", "entityId", "expectedRevision"]
                }
            },
            {
                "name": "delete_task",
                "description": "Permanently delete an existing task from the workspace. Requires explicit user confirmation.",
                "category": "sensitive_write",
                "sensitivity": "sensitive_write",
                "inputSchema": {
                    "type": "object",
                    "properties": {
                        "mutationId": {"type": "string"},
                        "entityId": {"type": "string"},
                        "expectedRevision": {"type": "integer"}
                    },
                    "required": ["mutationId", "entityId", "expectedRevision"]
                }
            }
        ]

    def handle_call(self, name: str, args: Dict[str, Any]) -> Tuple[bool, Any]:
        ws_id = self.store.workspace_id

        if name == "list_tasks":
            status, res = self.store.list_tasks(
                requested_workspace_id=ws_id,
                project_id=args.get("projectId"),
                status=args.get("status"),
                limit=args.get("limit", 50)
            )
            return status == 200, res

        elif name == "get_task":
            status, res = self.store.get_task(args.get("taskId", ""), requested_workspace_id=ws_id)
            return status == 200, res

        elif name == "create_task":
            mut_req = {
                "mutationId": args.get("mutationId", f"mut-{uuid.uuid4().hex[:8]}"),
                "workspaceId": ws_id,
                "entityId": args.get("entityId", f"task-{uuid.uuid4().hex[:8]}"),
                "action": "create_task",
                "expectedRevision": 0,
                "data": {
                    "title": args.get("title", ""),
                    "descriptionMarkdown": args.get("descriptionMarkdown", ""),
                    "priority": args.get("priority")
                }
            }
            status, res = self.store.apply_mutation(mut_req)
            return status == 200, res

        elif name == "update_task":
            mut_req = {
                "mutationId": args.get("mutationId", f"mut-{uuid.uuid4().hex[:8]}"),
                "workspaceId": ws_id,
                "entityId": args.get("entityId"),
                "action": "update_task",
                "expectedRevision": args.get("expectedRevision"),
                "data": args.get("patch", {})
            }
            status, res = self.store.apply_mutation(mut_req)
            return status == 200, res

        elif name == "complete_task":
            mut_req = {
                "mutationId": args.get("mutationId", f"mut-{uuid.uuid4().hex[:8]}"),
                "workspaceId": ws_id,
                "entityId": args.get("entityId"),
                "action": "complete_task",
                "expectedRevision": args.get("expectedRevision")
            }
            status, res = self.store.apply_mutation(mut_req)
            return status == 200, res

        elif name == "delete_task":
            mut_req = {
                "mutationId": args.get("mutationId", f"mut-{uuid.uuid4().hex[:8]}"),
                "workspaceId": ws_id,
                "entityId": args.get("entityId"),
                "action": "delete_task",
                "expectedRevision": args.get("expectedRevision")
            }
            status, res = self.store.apply_mutation(mut_req)
            return status == 200, res

        return False, {"error": f"Unknown tool '{name}'"}


# -----------------------------------------------------------------------------
# 4. HTTP Request Handler
# -----------------------------------------------------------------------------

class NextMockHTTPHandler(http.server.BaseHTTPRequestHandler):
    """HTTP 1.1 Request Handler dispatching Next V2 REST routes and simulation levers."""

    custom_store: Optional[MockNextStore] = None
    custom_mcp: Optional[MCPHandler] = None

    @property
    def store(self) -> MockNextStore:
        if self.custom_store is not None:
            return self.custom_store
        if hasattr(self.server, "store"):
            return getattr(self.server, "store")
        raise RuntimeError("No store configured on server or handler")

    @property
    def mcp(self) -> MCPHandler:
        if self.custom_mcp is not None:
            return self.custom_mcp
        if hasattr(self.server, "mcp"):
            return getattr(self.server, "mcp")
        return MCPHandler(self.store)

    def send_json(self, status: int, data: Any, extra_headers: Optional[Dict[str, str]] = None) -> None:
        """Send JSON response with standard headers."""
        body = json.dumps(data, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def read_json_body(self) -> Tuple[bool, Any]:
        """Read and parse JSON request body."""
        content_length = int(self.headers.get("Content-Length", 0))
        if content_length == 0:
            return False, {"code": "invalid_request", "message": "Missing request body.", "retryable": False}
        try:
            raw_data = self.rfile.read(content_length)
            data = json.loads(raw_data.decode("utf-8"))
            if not isinstance(data, dict):
                return False, {
                    "code": "invalid_request",
                    "message": "Expected JSON object request body.",
                    "retryable": False
                }
            return True, data
        except Exception as e:
            return False, {"code": "invalid_request", "message": f"Malformed JSON: {e}", "retryable": False}

    def check_authorization(self, is_write: bool = False) -> bool:
        """Verify simulated authorization grant and scopes."""
        auth_header = self.headers.get("Authorization", "")
        if "token-revoked" in auth_header or "revoked-token" in auth_header:
            self.send_json(403, {
                "code": "token_revoked",
                "message": "Authorization grant has been revoked.",
                "retryable": False
            })
            return False

        if is_write and "token-read-only" in auth_header:
            self.send_json(403, {
                "code": "insufficient_scope",
                "message": "Token has read-only scope and cannot perform write operations.",
                "retryable": False
            })
            return False

        return True

    def check_context_boundary(self) -> bool:
        """Verify simulated context scope boundary."""
        context_scope = self.headers.get("X-Context-Scope", "")
        if context_scope in ("private-unshared", "private-unshared-chat", "personal-chat-private"):
            self.send_json(403, {
                "code": "inaccessible_context",
                "message": "Access to unshared conversation context is denied.",
                "retryable": False
            })
            return False
        return True

    def simulate_drop_connection(self) -> None:
        """Close connection abruptly to simulate lost HTTP response after commit."""
        try:
            self.connection.shutdown(socket.SHUT_RDWR)
        except Exception:
            pass
        try:
            self.connection.close()
        except Exception:
            pass
        self.close_connection = True

    # -------------------------------------------------------------------------
    # GET Routing
    # -------------------------------------------------------------------------

    def do_GET(self) -> None:
        if not self.check_authorization(is_write=False):
            return

        if not self.check_context_boundary():
            return

        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        query = urllib.parse.parse_qs(parsed.query)

        # Simulation: Drop response lever
        if self.headers.get("X-Simulate-Drop") == "true" or query.get("simulate_drop", [""])[0] == "true":
            self.simulate_drop_connection()
            return

        # /v2/me
        if path == "/v2/me":
            ws_param = query.get("workspaceId", [None])[0]
            status, res = self.store.get_profile(requested_workspace_id=ws_param)
            self.send_json(status, res)
            return

        # /v2/tasks
        if path == "/v2/tasks":
            ws_param = query.get("workspaceId", [None])[0]
            proj_param = query.get("projectId", [None])[0]
            status_param = query.get("status", [None])[0]
            limit_param = int(query.get("limit", [50])[0])
            token_param = query.get("pageToken", [None])[0]

            status, res = self.store.list_tasks(
                requested_workspace_id=ws_param,
                project_id=proj_param,
                status=status_param,
                limit=limit_param,
                page_token=token_param
            )
            self.send_json(status, res)
            return

        # /v2/tasks/{taskId}
        if path.startswith("/v2/tasks/"):
            task_id = path[len("/v2/tasks/") :]
            ws_param = query.get("workspaceId", [None])[0]
            status, res = self.store.get_task(task_id, requested_workspace_id=ws_param)
            self.send_json(status, res)
            return

        # /v2/runs
        if path == "/v2/runs":
            ws_param = query.get("workspaceId", [None])[0]
            status, res = self.store.list_runs(requested_workspace_id=ws_param)
            self.send_json(status, res)
            return

        # /v2/runs/{runId}
        if path.startswith("/v2/runs/"):
            run_id = path[len("/v2/runs/") :]
            ws_param = query.get("workspaceId", [None])[0]
            status, res = self.store.get_run(run_id, requested_workspace_id=ws_param)
            self.send_json(status, res)
            return

        # /debug/receipts
        if path == "/debug/receipts":
            self.send_json(200, {
                "count": len(self.store.history),
                "receipts": self.store.history
            })
            return

        self.send_json(404, {"code": "not_found", "message": f"Endpoint '{path}' not found."})

    # -------------------------------------------------------------------------
    # POST Routing
    # -------------------------------------------------------------------------

    def do_POST(self) -> None:
        if not self.check_authorization(is_write=True):
            return

        if not self.check_context_boundary():
            return

        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        query = urllib.parse.parse_qs(parsed.query)

        # Simulation Lever: Denied Approval / Sensitive Write Check
        sim_approval = self.headers.get("X-Simulate-Approval") or query.get("simulate_approval", [""])[0]
        if sim_approval == "deny":
            self.send_json(403, {
                "code": "approval_denied",
                "message": "User denied confirmation / approval rejected.",
                "retryable": False
            })
            return
        if sim_approval == "prompt" or (self.headers.get("X-Write-Sensitivity") == "sensitive" and sim_approval != "approved"):
            self.send_json(403, {
                "code": "approval_required",
                "message": "Sensitive write requires interactive user approval.",
                "retryable": False
            })
            return

        ok, body = self.read_json_body()
        if not ok:
            self.send_json(400, body)
            return

        # /v2/mutations
        if path == "/v2/mutations":
            # Simulation Lever: Forced Stale Revision
            if self.headers.get("X-Simulate-Stale") == "true" or query.get("simulate_stale", [""])[0] == "true":
                self.send_json(409, {
                    "code": "revision_conflict",
                    "mutationId": body.get("mutationId"),
                    "entityId": body.get("entityId"),
                    "expectedRevision": body.get("expectedRevision"),
                    "currentRevision": (body.get("expectedRevision", 0) or 1) + 1,
                    "message": "Simulated concurrent modification: Task changed.",
                    "retryable": False
                })
                return

            # Apply mutation to in-memory store
            status, res = self.store.apply_mutation(body)

            # Simulation Lever: Lost Response after commit
            if self.headers.get("X-Simulate-Drop") == "true" or query.get("simulate_drop", [""])[0] == "true":
                self.simulate_drop_connection()
                return

            self.send_json(status, res)
            return

        # /v2/runs
        if path == "/v2/runs":
            status, res = self.store.start_run(body)
            self.send_json(status, res)
            return

        # /mcp (MCP JSON-RPC Tool Dispatcher)
        if path == "/mcp":
            jsonrpc_method = body.get("method")
            msg_id = body.get("id")

            if jsonrpc_method == "tools/list":
                tools = self.mcp.get_tool_definitions()
                self.send_json(200, {"jsonrpc": "2.0", "id": msg_id, "result": {"tools": tools}})
                return

            elif jsonrpc_method == "tools/call":
                params = body.get("params", {})
                tool_name = params.get("name")
                tool_args = params.get("arguments", {})
                success, tool_res = self.mcp.handle_call(tool_name, tool_args)
                self.send_json(200, {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "result": {
                        "content": [{"type": "text", "text": json.dumps(tool_res)}],
                        "isError": not success
                    }
                })
                return

            self.send_json(400, {"jsonrpc": "2.0", "id": msg_id, "error": {"code": -32601, "message": "Method not found"}})
            return

        # /debug/reset
        if path == "/debug/reset":
            self.store.reset()
            self.send_json(200, {"status": "reset_successful"})
            return

        self.send_json(404, {"code": "not_found", "message": f"Endpoint '{path}' not found."})

    # -------------------------------------------------------------------------
    # PATCH Routing
    # -------------------------------------------------------------------------

    def do_PATCH(self) -> None:
        if not self.check_authorization(is_write=True):
            return

        if not self.check_context_boundary():
            return

        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        ok, body = self.read_json_body()
        if not ok:
            self.send_json(400, body)
            return

        # /v2/runs/{runId}
        if path.startswith("/v2/runs/"):
            run_id = path[len("/v2/runs/") :]
            status, res = self.store.report_run_outcome(run_id, body)
            self.send_json(status, res)
            return

        self.send_json(404, {"code": "not_found", "message": f"Endpoint '{path}' not found."})

    def log_message(self, format: str, *args: Any) -> None:
        """Custom log format to allow quiet running."""
        quiet = getattr(self.server, "quiet", False)
        if not quiet:
            sys.stderr.write(f"[{utc_now_iso()}] {self.address_string()} - {format % args}\n")


# -----------------------------------------------------------------------------
# 5. Server Factory & Lifecycle
# -----------------------------------------------------------------------------

class ThreadingHTTPServer(http.server.ThreadingHTTPServer):
    """Threading HTTP Server with enlarged TCP listen backlog for macOS concurrency."""
    request_queue_size = 128


def create_request_handler(server_state: Optional[MockNextStore] = None) -> Type[NextMockHTTPHandler]:
    """Factory creating request handler bound to specified state store."""
    class BoundNextMockHTTPHandler(NextMockHTTPHandler):
        custom_store = server_state
        custom_mcp = MCPHandler(server_state) if server_state is not None else None
    return BoundNextMockHTTPHandler


class NextMockServer(ThreadingHTTPServer):
    """Threading HTTP Server container with store and MCP bridge."""
    request_queue_size = 128

    def __init__(
        self,
        server_address: Tuple[str, int],
        workspace_id: str = DEFAULT_WORKSPACE_ID,
        record_path: Optional[str] = None,
        quiet: bool = False
    ):
        self.store = NextMockState(workspace_id=workspace_id, record_path=record_path)
        self.mcp = MCPHandler(self.store)
        self.quiet = quiet
        handler_cls = create_request_handler(self.store)
        super().__init__(server_address, handler_cls)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Disposable Next V2 Mock Server for ChatGPT Connector Verification (NX-002)"
    )
    parser.add_argument("--host", default="127.0.0.1", help="Binding host (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8080, help="Binding port (default: 8080, use 0 for ephemeral)")
    parser.add_argument("--workspace", default=DEFAULT_WORKSPACE_ID, help="Primary workspace ID")
    parser.add_argument("--record", help="Path to write captured mutation receipts JSON file")
    parser.add_argument("--quiet", action="store_true", help="Suppress access logging")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    server = NextMockServer(
        (args.host, args.port),
        workspace_id=args.workspace,
        record_path=args.record,
        quiet=args.quiet
    )
    actual_port = server.server_address[1]

    def shutdown_signal_handler(signum: int, frame: Any) -> None:
        sys.stderr.write("\nShutting down Next V2 mock server...\n")
        server.shutdown()
        server.server_close()
        sys.exit(0)

    signal.signal(signal.SIGINT, shutdown_signal_handler)
    signal.signal(signal.SIGTERM, shutdown_signal_handler)

    sys.stderr.write(f"Next V2 Disposable Mock Server running at http://{args.host}:{actual_port}\n")
    sys.stderr.write(f"Bound Workspace: {args.workspace}\n")
    if args.record:
        sys.stderr.write(f"Recording Receipts to: {args.record}\n")

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
