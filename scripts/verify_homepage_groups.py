#!/usr/bin/env python3
"""Verify Homepage dashboard group integrity from Git alone (no cluster needed).

Homepage matches groups by EXACT string, and renders a group on EVERY tab when its
`layout` entry declares no `tab` (docs/configs/settings.md: "If a group has no tab
specified (and tabs are set on other groups), services and bookmarks will be shown on
all tabs"). Both failure modes are silent: nothing errors, the dashboard simply grows
uncontrolled columns. PR #2752 repaired four instances of exactly this.

This is the pre-merge half of the check: everything provable from the manifests. The
live half — comparing against annotated HTTPRoutes, which is what Homepage discovers in
`mode: cluster` with `gateway: true` — needs a cluster and is deliberately not here.

Checks
  1  every gethomepage.dev/group value is an Approved Group, exact case
  2  no two group names collide once case-folded (annotations + layout + services.yaml)
  3  every group used by an annotation has a layout entry in settings.yaml
  4  every layout entry declares a tab
  5  every annotation that sets a group also sets `enabled` and `name`
  6  the layout block was found and read in the shape this script understands

Stdlib only, and the Approved Groups list is read from docs/ai-context/CONVENTIONS.md
rather than duplicated here, so the conventions capsule stays the single source of
truth. If the layout is written in a shape this script cannot read, it exits 2 rather
than reporting a silent pass.

Usage:
    python3 scripts/verify_homepage_groups.py [--root DIR]

Exit 0 = all pass, 1 = findings, 2 = could not read the repository as expected.
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import defaultdict
from pathlib import Path

CONFIGMAP = "kubernetes/apps/default/homepage/app/configmap.yaml"
CONVENTIONS = "docs/ai-context/CONVENTIONS.md"
ANNOTATION_RE = re.compile(r"(gethomepage\.dev/[a-z/]+):\s*[\"']?([^\"'\n]+)")


class LayoutShapeError(Exception):
    """The config is not written the way this script can read it."""


def block_scalar(text: str, key: str) -> str:
    """Body of a YAML block scalar (``key: |``), dedented to its own indentation."""
    lines = text.splitlines()
    key_re = re.compile(rf"^(\s*){re.escape(key)}:\s*[|>][-+]?\s*(#.*)?$")
    for i, line in enumerate(lines):
        m = key_re.match(line)
        if not m:
            continue
        key_indent = len(m.group(1))
        body: list[str] = []
        content_indent = None
        for following in lines[i + 1:]:
            if not following.strip():
                body.append("")
                continue
            indent = len(following) - len(following.lstrip())
            if indent <= key_indent:
                break
            if content_indent is None:
                content_indent = indent
            body.append(following[content_indent:] if len(following) > content_indent else "")
        return "\n".join(body).rstrip()
    raise LayoutShapeError(f"no block scalar for `{key}` found")


def parse_layout(settings: str) -> dict[str, dict[str, str]]:
    """`layout:` entries and their fields, block style only."""
    lines = settings.splitlines()
    start = None
    for i, line in enumerate(lines):
        m = re.match(r"^(\s*)layout:\s*(.*)$", line)
        if m:
            if m.group(2).strip():
                raise LayoutShapeError("`layout:` is not a block mapping; this script reads block style only")
            indent, start = len(m.group(1)), i
            break
    if start is None:
        raise LayoutShapeError("no `layout:` key inside settings.yaml")

    layout: dict[str, dict[str, str]] = {}
    current = None
    key_indent = None
    for line in lines[start + 1:]:
        if not line.strip() or line.strip().startswith("#"):
            continue
        ind = len(line) - len(line.lstrip())
        if ind <= indent:
            break  # out of the layout block
        stripped = line.strip()
        if current is not None and ind > key_indent:
            m = re.match(r"([\w-]+):\s*(.*)$", stripped)
            if not m:
                raise LayoutShapeError(f"unexpected field under `{current}`: {line!r}")
            layout[current][m.group(1)] = m.group(2).strip().strip("\"'")
            continue
        m = re.match(r"(.+):\s*$", stripped)
        if not m:
            raise LayoutShapeError(f"unexpected line in layout block: {line!r}")
        current = m.group(1).strip()
        key_indent = ind
        layout[current] = {}
    if not layout:
        raise LayoutShapeError("`layout:` block is empty")
    return layout


def parse_service_groups(services: str) -> set[str]:
    """Group names declared in services.yaml (`- Some Group:` list entries)."""
    return {m.group(1).strip() for m in re.finditer(r"^-\s+([^:\s][^:]*):\s*$", services, re.M)}


def approved_groups(root: Path) -> set[str]:
    """Bullet list of `Name` entries under the **Approved Groups** heading."""
    text = (root / CONVENTIONS).read_text()
    start = None
    for i, line in enumerate(text.splitlines()):
        if line.strip().startswith("**Approved Groups"):
            start = i + 1
            break
    if start is None:
        raise LayoutShapeError(f"{CONVENTIONS}: no 'Approved Groups' heading found")

    groups: set[str] = set()
    for line in text.splitlines()[start:]:
        stripped = line.strip()
        if not stripped:
            if groups:
                break
            continue
        m = re.match(r"^-\s+`([^`]+)`", stripped)
        if m:
            groups.add(m.group(1))
        elif groups:
            break
    if not groups:
        raise LayoutShapeError(f"{CONVENTIONS}: 'Approved Groups' heading has no `Name` bullets")
    return groups


def annotation_blocks(root: Path) -> list[tuple[Path, dict[str, str]]]:
    """One entry per annotation *block*, not per file.

    A manifest can describe several services (hermes + hermes-codeserver, garage's
    wiki-web and notes-web), and reading the file into a dict would collapse them.
    Annotation keys are written as adjacent lines, so matches are clustered by line
    proximity: a gap of more than two lines starts a new block.
    """
    blocks: list[tuple[Path, dict[str, str]]] = []
    for path in sorted(root.glob("kubernetes/apps/**/*.y*ml")):
        text = path.read_text()
        if "gethomepage.dev/" not in text:
            continue
        current: dict[str, str] = {}
        prev_line = None
        for m in ANNOTATION_RE.finditer(text):
            line = text.count("\n", 0, m.start()) + 1
            if prev_line is not None and line - prev_line > 2:
                if current:
                    blocks.append((path, current))
                current = {}
            current[m.group(1)] = m.group(2).strip()
            prev_line = line
        if current:
            blocks.append((path, current))
    return blocks


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=".", type=Path, help="repository root")
    args = ap.parse_args()
    root = args.root

    try:
        approved = approved_groups(root)
        raw = (root / CONFIGMAP).read_text()
        settings = block_scalar(raw, "settings.yaml")
        layout = parse_layout(settings)
        services_text = block_scalar(raw, "services.yaml")
    except (OSError, LayoutShapeError) as exc:
        print(f"cannot read the homepage config as expected: {exc}", file=sys.stderr)
        return 2

    declared = parse_service_groups(services_text)
    manifests = annotation_blocks(root)
    used: dict[str, list[Path]] = defaultdict(list)
    for path, anns in manifests:
        if "gethomepage.dev/group" in anns:
            used[anns["gethomepage.dev/group"]].append(path)

    failures: list[str] = []
    warnings: list[str] = []
    routes = sum(len(v) for v in used.values())
    print(f"homepage group gate: {len(used)} group value(s), {routes} annotated route blocks,"
          f" {len(layout)} layout entries, {len(approved)} approved groups")

    unapproved = {g: files for g, files in used.items() if g not in approved}
    print("\n 1. group values are Approved Groups (exact case)")
    for g, files in sorted(used.items()):
        mark = "ok" if g in approved else "NOT APPROVED -> " + ", ".join(str(f) for f in files)
        print(f"      {g:<26} {len(files):>2}  {mark}")
    if unapproved:
        failures.append(f"1: unapproved group(s): {sorted(unapproved)}")

    print(" 2. no case-folded collisions")
    folded: dict[str, set[str]] = defaultdict(set)
    for name in set(used) | set(layout) | declared:
        folded[name.lower().strip()].add(name)
    collisions = {k: sorted(v) for k, v in folded.items() if len(v) > 1}
    for key, names in sorted(collisions.items()):
        print(f"      {key}: {names} -> Homepage treats these as unrelated groups")
    if collisions:
        failures.append(f"2: case-colliding group names: {collisions}")
    else:
        print("      none")

    print(" 3. every group has a layout entry")
    missing_layout = sorted(set(used) - set(layout))
    for g in missing_layout:
        print(f"      {g} -> add it under `layout:` in {CONFIGMAP} (settings.yaml)")
    if missing_layout:
        failures.append(f"3: groups without a layout entry: {missing_layout}")
    else:
        print("      all present")

    print(" 4. every layout entry declares a tab")
    no_tab = sorted(k for k, v in layout.items() if not v.get("tab"))
    for k in no_tab:
        print(f"      {k} -> no `tab:`, Homepage renders this group on ALL tabs")
    if no_tab:
        failures.append(f"4: layout entries without a tab: {no_tab}")
    else:
        print("      all declare a tab")

    print(" 5. group annotations come with enabled + name")
    incomplete = []
    for path, anns in manifests:
        if "gethomepage.dev/group" in anns:
            lacking = [k for k in ("gethomepage.dev/enabled", "gethomepage.dev/name") if k not in anns]
            if lacking:
                incomplete.append((path, lacking))
            if "gethomepage.dev/icon" not in anns:
                warnings.append(f"{path} has no gethomepage.dev/icon")
    for path, lacking in incomplete:
        print(f"      {path} -> missing {', '.join(lacking)}")
    if incomplete:
        failures.append(f"5: incomplete annotation blocks: {len(incomplete)}")
    else:
        print("      all complete")

    print(" 6. layout block read in the expected shape")
    print(f"      ok ({len(layout)} entries, block style)")

    for note in warnings:
        print(f"\n note: {note} (renders without one; not enforced)")
    if failures:
        print(f"\nRESULT: FAIL ({len(failures)})")
        for f in failures:
            print(f"  - {f}")
        return 1
    print("\nRESULT: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
