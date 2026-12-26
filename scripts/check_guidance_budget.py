#!/usr/bin/env python3
"""Agent guidance stays inside the context Claude Code actually delivers.

    python3 scripts/check_guidance_budget.py
    python3 scripts/check_guidance_budget.py --self-test

A path-scoped rule in .claude/rules is injected whole every time a matching file is touched, and the
injection is cut near 150,000 characters with no warning. AGENTS.md loads at the start of every session,
for Claude Code and Codex alike. So:

- every rule stays under HARD_CAP, well below the truncation point, and the sum of all rules whose
  `paths:` match any single tracked file stays under CUMULATIVE_CAP (splitting a rule across two files
  with identical `paths:` does not avoid truncation);
- no `.claude/rules/*.md` file uses a stem that collides case-insensitively with `AGENTS.md`/`CLAUDE.md`
  on macOS APFS (`agents.md`, `claude.md`);
- a rule over TARGET may not grow past the ceiling recorded below, which only ever moves down;
- AGENTS.md (and any file recorded in CEILINGS) may not grow past its ceiling;
- a ceiling whose file is gone fails, so the table cannot go stale;
- every `paths:` glob of a rule matches at least one tracked file, or the rule is never injected;
- every `.claude/rules/*.md` and `.claude/references/*.md` file is named in backticks in AGENTS.md;
- every .agents/skills entry is a symlink that resolves, or Codex loses that skill.

A new fact goes first into a test or gate, then into a .claude/references file behind a one-line trigger
in AGENTS.md, and only last into a rule. Lower a ceiling in the same commit that shrinks its file; raising
one needs the maintainer's approval in that turn. Sizes are Python string lengths, the unit the injection
limit was measured in.
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HARD_CAP = 140_000
CUMULATIVE_CAP = 140_000
TARGET = 60_000
CEILINGS: dict[str, int] = {
    "AGENTS.md": 22_644,
    ".claude/rules/clean.md": 36_266,
    ".claude/rules/uninstall.md": 22_387,
}


def glob_regex(pattern: str) -> re.Pattern[str]:
    out = ""
    i = 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out += "(?:.*/)?"
            i += 3
        elif pattern.startswith("**", i):
            out += ".*"
            i += 2
        elif pattern[i] == "*":
            out += "[^/]*"
            i += 1
        elif pattern[i] == "?":
            out += "[^/]"
            i += 1
        elif pattern[i] == "{" and "}" in pattern[i:]:
            j = pattern.index("}", i)
            out += "(?:" + "|".join(re.escape(p) for p in pattern[i + 1 : j].split(",")) + ")"
            i = j + 1
        else:
            out += re.escape(pattern[i])
            i += 1
    return re.compile(out + r"\Z")


def rule_paths(text: str) -> list[str]:
    if not text.startswith("---\n"):
        return []
    end = text.find("\n---", 4)
    if end == -1:
        return []
    paths = []
    in_paths = False
    for line in text[4:end].splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if not line[0].isspace() and not line.startswith("- "):
            in_paths = bool(re.fullmatch(r"paths:\s*(?:#.*)?", line))
        elif in_paths:
            item = re.fullmatch(r'\s*-\s*"([^"]+)"\s*(?:#.*)?', line)
            if item:
                paths.append(item.group(1))
    return paths


def tracked_files() -> list[str] | None:
    try:
        result = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z"], capture_output=True, text=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        return None
    return [name for name in result.stdout.split("\0") if name]


def check(root: Path, tracked: list[str] | None, ceilings: dict[str, int]) -> list[str]:
    failures = []
    rules = sorted((root / ".claude" / "rules").glob("*.md"))
    checked_paths = rules + [root / "AGENTS.md"] + [
        root / rel for rel in ceilings if rel != "AGENTS.md" and not rel.startswith(".claude/rules/")
    ]
    for path in checked_paths:
        if not path.exists():
            continue
        rel = path.relative_to(root).as_posix()
        size = len(path.read_text(encoding="utf-8"))
        ceiling = ceilings.get(rel)
        is_rule = rel.startswith(".claude/rules/")
        if is_rule and path.stem.lower() in {"agents", "claude"}:
            failures.append(f"{rel}: collides case-insensitively with AGENTS.md/CLAUDE.md on macOS APFS; rename it")
        if is_rule and size > HARD_CAP:
            failures.append(f"{rel}: {size} chars, over the {HARD_CAP} hard cap (injection is cut near 150,000)")
        elif ceiling is not None and size > ceiling:
            failures.append(f"{rel}: {size} chars, grew past its ceiling {ceiling}")
        elif ceiling is None and is_rule and size > TARGET:
            failures.append(f"{rel}: {size} chars, over the {TARGET} target with no recorded ceiling")
    for rel in ceilings:
        if not (root / rel).exists():
            failures.append(f"{rel}: has a ceiling but no file; drop the entry")

    if tracked is None:
        failures.append("git ls-files failed; cannot check that rule paths match tracked files")
    else:
        rule_specs: list[tuple[str, int, list[re.Pattern[str]]]] = []
        for path in rules:
            rel = path.relative_to(root).as_posix()
            text = path.read_text(encoding="utf-8")
            globs = rule_paths(text)
            if not globs:
                failures.append(f"{rel}: no paths: frontmatter, so Claude Code never injects it")
            regexes = []
            for pattern in globs:
                regex = glob_regex(pattern)
                regexes.append(regex)
                if not any(regex.match(name) for name in tracked):
                    failures.append(f"{rel}: paths glob {pattern!r} matches no tracked file")
            rule_specs.append((rel, len(text), regexes))

        if rule_specs:
            worst_total, worst_file, worst_rules = 0, "", []
            for tracked_file in tracked:
                matched = [
                    (rel, size)
                    for rel, size, regexes in rule_specs
                    if any(rx.match(tracked_file) for rx in regexes)
                ]
                total = sum(size for _, size in matched)
                if total > worst_total:
                    worst_total, worst_file, worst_rules = total, tracked_file, [rel for rel, _ in matched]
            if worst_total > CUMULATIVE_CAP and len(worst_rules) > 1:
                failures.append(
                    f"{worst_file}: {worst_total} chars across {len(worst_rules)} overlapping rules "
                    f"({', '.join(worst_rules)}), over cumulative cap {CUMULATIVE_CAP}"
                )

    agents_path = root / "AGENTS.md"
    if agents_path.exists():
        agents = agents_path.read_text(encoding="utf-8")
        for path in rules + sorted((root / ".claude" / "references").glob("*.md")):
            rel = path.relative_to(root).as_posix()
            if f"`{rel}`" not in agents:
                failures.append(f"{rel}: not named in AGENTS.md; add a one-line trigger so Codex can reach it")

    skills = root / ".agents" / "skills"
    if skills.is_dir():
        for entry in sorted(skills.iterdir()):
            rel = entry.relative_to(root).as_posix()
            if not entry.is_symlink():
                failures.append(f"{rel}: not a symlink; link it to the canonical .claude/skills copy")
            elif not (entry / "SKILL.md").is_file():
                failures.append(f"{rel}: symlink does not resolve to a skill with SKILL.md")
    return failures


CEILINGS_EXTRA: dict[str, int] = {}


def self_test() -> int:
    tracked = tracked_files()
    if tracked is None:
        print("guidance budget self-test failed: git ls-files failed")
        return 1
    base = dict(CEILINGS)
    if (ROOT / "AGENTS.md").exists():
        base.setdefault("AGENTS.md", len((ROOT / "AGENTS.md").read_text(encoding="utf-8")))

    def copy() -> Path:
        tmp = Path(tempfile.mkdtemp(prefix="guidance-budget-"))
        for rel in [r for r in base if not r.startswith(".claude/")] + ["AGENTS.md"]:
            if (ROOT / rel).exists():
                (tmp / rel).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(ROOT / rel, tmp / rel)
        for sub in (".claude/rules", ".claude/references"):
            if (ROOT / sub).is_dir():
                shutil.copytree(ROOT / sub, tmp / sub)
        (tmp / ".claude" / "skills" / "ok").mkdir(parents=True)
        (tmp / ".claude" / "skills" / "ok" / "SKILL.md").write_text("ok\n", encoding="utf-8")
        (tmp / ".agents" / "skills").mkdir(parents=True)
        (tmp / ".agents" / "skills" / "ok").symlink_to("../../.claude/skills/ok")
        return tmp

    def rule(tmp: Path, name: str, body: str, frontmatter: str = '---\npaths:\n  - "AGENTS.md"\n---\n') -> None:
        (tmp / ".claude" / "rules").mkdir(parents=True, exist_ok=True)
        (tmp / ".claude" / "rules" / name).write_text(frontmatter + body, encoding="utf-8")
        with open(tmp / "AGENTS.md", "a", encoding="utf-8") as f:
            f.write(f"\n- `.claude/rules/{name}`\n")

    def overlapping_rules(tmp: Path) -> None:
        half = (CUMULATIVE_CAP // 2) + 100
        rule(tmp, "zz-overlap-a.md", "a" * half)
        rule(tmp, "zz-overlap-b.md", "b" * half)
        CEILINGS_EXTRA[".claude/rules/zz-overlap-a.md"] = half + 100
        CEILINGS_EXTRA[".claude/rules/zz-overlap-b.md"] = half + 100

    def grow_guide(tmp: Path) -> None:
        guide = tmp / "AGENTS.md"
        text = guide.read_text(encoding="utf-8")
        needed = max(10, base["AGENTS.md"] - len(text) + 1)
        guide.write_text(text + ("x" * needed), encoding="utf-8")

    cases = {
        "rule over the hard cap": (lambda t: rule(t, "zz-huge.md", "x" * (HARD_CAP + 1)), "hard cap"),
        "overlapping rules over cumulative cap": (overlapping_rules, "over cumulative cap"),
        "rule collides with AGENTS.md on APFS": (lambda t: rule(t, "agents.md", "body\n"), "collides case-insensitively"),
        "rule over target without a ceiling": (lambda t: rule(t, "zz-big.md", "x" * (TARGET + 1)), "target with no recorded ceiling"),
        "guide grew past its ceiling": (grow_guide, ("AGENTS.md: ", "grew past its ceiling")),
        "ceiling for a missing file": (lambda t: CEILINGS_EXTRA.update({"gone/AGENTS.md": 1}), "has a ceiling but no file"),
        "rule without paths": (lambda t: rule(t, "zz-nopaths.md", "body\n", frontmatter=""), "no paths: frontmatter"),
        "dead paths glob": (
            lambda t: rule(t, "zz-dead.md", "body\n", '---\npaths:\n  - "no/such/dir/**"\n---\n'),
            "'no/such/dir/**' matches no tracked file",
        ),
        "unrouted reference": (
            lambda t: (t / ".claude" / "references").mkdir(parents=True, exist_ok=True)
            or (t / ".claude" / "references" / "zz-orphan.md").write_text("x\n", encoding="utf-8"),
            "zz-orphan.md: not named in AGENTS.md",
        ),
        "non-symlink skill entry": (lambda t: (t / ".agents" / "skills" / "copied").mkdir(), "not a symlink"),
        "broken skill symlink": (
            lambda t: (t / ".agents" / "skills" / "broken").symlink_to("../../.claude/skills/missing"),
            "does not resolve to a skill with SKILL.md",
        ),
    }
    bad = []
    clean = copy()
    if check(clean, tracked, base):
        bad.append("a clean copy fails: " + "; ".join(check(clean, tracked, base)))
    shutil.rmtree(clean)
    for name, (inject, expected) in cases.items():
        CEILINGS_EXTRA.clear()
        tmp = copy()
        inject(tmp)
        failures = check(tmp, tracked, {**base, **CEILINGS_EXTRA})
        needles = expected if isinstance(expected, tuple) else (expected,)
        if not any(all(n in line for n in needles) for line in failures):
            bad.append(f"not caught by its own check: {name}")
        shutil.rmtree(tmp)
    if bad:
        print("guidance budget self-test failed:")
        for line in bad:
            print(f"  {line}")
        return 1
    print(f"guidance-budget-self-test-ok ({len(cases)} defects each caught by their own check, clean copy passes)")
    return 0


def main() -> int:
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    failures = check(ROOT, tracked_files(), CEILINGS)
    if failures:
        print("guidance budget or routing check failed; move detail to .claude/references or a test:")
        for line in failures:
            print(f"  {line}")
        return 1
    print("guidance-budget-ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
