import importlib.util
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("board", Path(__file__).resolve().parents[1] / "project_board.py")
board = importlib.util.module_from_spec(spec)
spec.loader.exec_module(board)


class BoardTests(unittest.TestCase):
    def test_merged_pr_does_not_complete_task_and_existing_card_is_reused(self):
        task = {"id": "NX-012", "title": "Receipts", "depends_on": []}
        catalog = {"tasks": [task]}
        state = {"revision": 8, "tasks": {"NX-012": {"status": "in_review", "evidence": []}}}
        pr = {"title": "NX-012: receipts", "html_url": "https://github.com/a/b/pull/2", "merged_at": "today"}
        item_list = {"items": [], "totalCount": 0}
        writes = []
        def data(*args):
            if args[0] == "api": return [[pr]]
            if args[1] == "view": return {"id": "p", "url": "test-project"}
            if args[1] == "field-list":
                return {"fields": [{"id": "s", "name": "Status", "options": [
                    {"id": x, "name": x} for x in ("Todo", "In Progress", "Done")]}]}
            if args[1] == "item-list": return item_list
            if args[1] == "item-create":
                card = {"id": "card", "title": args[args.index("--title")+1],
                        "content": {"type": "DraftIssue", "body": args[args.index("--body")+1]}}
                item_list.update(items=[card], totalCount=1)
                writes.append("create")
                return card
            self.fail(args)
        def gh(*args):
            self.assertEqual(args[-1], "In Progress")
            item_list["items"][0]["status"] = args[-1]
            writes.append("status")
        with patch.object(board, "read_file", side_effect=[catalog,state,catalog,state]), \
             patch.object(board, "data", side_effect=data), patch.object(board, "gh", side_effect=gh):
            for _ in range(2): board.sync(SimpleNamespace(owner="a", number=1, repo="a/b"))
        self.assertEqual(writes, ["create", "status"])
        body = item_list["items"][0]["content"]["body"]
        self.assertIn("MERGED", body)
        self.assertIn("in_review", body)
        self.assertIn("pull/2/checks", body)
