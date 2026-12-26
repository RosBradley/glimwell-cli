"""Routing and budget checks for path-scoped guidance."""

import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import check_guidance_budget as budget


class RulePaths(unittest.TestCase):
    def test_misspelled_key_cannot_supply_paths(self):
        text = '---\npath:\n  - "tests/**"\n---\n'
        self.assertEqual(budget.rule_paths(text), [])

    def test_only_paths_items_are_checked(self):
        text = """---
tags:
  - "shell"
paths:
  - "lib/*.sh"
  - "tests/**"
owners:
  - "maintainers"
---
"""
        self.assertEqual(budget.rule_paths(text), ["lib/*.sh", "tests/**"])


class BudgetChecks(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="mole-guidance-test-"))
        (self.tmp / ".claude" / "rules").mkdir(parents=True)
        (self.tmp / ".claude" / "references").mkdir(parents=True)
        (self.tmp / "AGENTS.md").write_text("# Guide\n", encoding="utf-8")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def _add_rule(self, name: str, body: str, paths: list[str]) -> None:
        header = "---\npaths:\n" + "".join(f'  - "{p}"\n' for p in paths) + "---\n"
        (self.tmp / ".claude" / "rules" / name).write_text(header + body, encoding="utf-8")
        with open(self.tmp / "AGENTS.md", "a", encoding="utf-8") as handle:
            handle.write(f"- `.claude/rules/{name}`\n")

    def test_apfs_case_collision_rejected(self):
        self._add_rule("agents.md", "body\n", ["AGENTS.md"])
        failures = budget.check(self.tmp, ["AGENTS.md"], {"AGENTS.md": 1000})
        self.assertTrue(any("collides case-insensitively" in f for f in failures), failures)

    def test_cumulative_overlap_cap_rejected(self):
        half = (budget.CUMULATIVE_CAP // 2) + 100
        self._add_rule("overlap-a.md", "a" * half, ["lib/clean/user.sh"])
        self._add_rule("overlap-b.md", "b" * half, ["lib/clean/*.sh"])
        ceilings = {
            "AGENTS.md": 1000,
            ".claude/rules/overlap-a.md": half + 200,
            ".claude/rules/overlap-b.md": half + 200,
        }
        failures = budget.check(self.tmp, ["AGENTS.md", "lib/clean/user.sh"], ceilings)
        self.assertTrue(any("over cumulative cap" in f for f in failures), failures)

    def test_unrouted_reference_rejected(self):
        (self.tmp / ".claude" / "references" / "orphan.md").write_text("info\n", encoding="utf-8")
        failures = budget.check(self.tmp, ["AGENTS.md"], {"AGENTS.md": 1000})
        self.assertTrue(any("orphan.md: not named in AGENTS.md" in f for f in failures), failures)


if __name__ == "__main__":
    unittest.main()
