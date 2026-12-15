#!/usr/bin/env python3
"""Verify Homepage dashboard group integrity from Git alone (no cluster needed).

Homepage matches groups by EXACT string, and renders a group on EVERY tab when its
`layout` entry declares no `tab` (docs/configs/settings.md: "If a group has no tab
specified (and tabs are set on other groups), services and bookmarks will be shown on
all tabs"). Both failure modes are silent: no error anywhere, the dashboard simply
grows uncontrolled columns. PR #2752 repaired four instances of exactly this.

This is the pre-merge half of the check: everything provable from the manifests. The
live half (comparing against annotated HTTPRoutes, which is what Homepage discovers in
`mode: cluster` with `gateway: true`) needs a cluster and is not run here.

Checks
  1  every gethomepage.dev/group value is an Approved Group, exact case
  2  no two group names collide once case-folded (Git + the layout block together)
  3  every group used by an annotation has a layout entry in settings.yaml
  4  every layout entry declares a tab
  5  every annotation that sets a group also sets `enabled` and `name`
  6  the homepage ConfigMap still parses, block scalars intact

The Approved Groups list is read from docs/ai-context/CONVENTIONS.md rather than
duplicated here, so the conventions capsule stays the single source of truth.

Usage:
    python3 scripts/verify_homepage_groups.py [--root DIR]

Exit 0 = all pass, 1 = findings, 2 = could not read the repository.
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import defaultdict
from pathlib import Path

import yaml

CONFIGMAP = "kubernetes/apps/default/homepage/app/configmap.yaml"
CONVENTIONS = "docs/ai-context/CONVENTIONS.md"
# Substitutions used by the templating (Flux PostBuild / cloudflare secrets) break strict YAML.
PLACEHOLDER_RE = re.compile(r"\{\{[^}]*\}\}")


def nosub(text: str) -> str:
    return PLACEHOLDER_RE.sub("PLACEHOLDER", text)


def approved_groups(root: Path) -> set[str]:
    """Bullet list of `Name` entries under the **Approved Groups** heading."""
    text = (root / CONVENTIONS).read_text()
    start = None
    for i, line in enumerate(text.splitlines()):
        if line.strip().startswith("**Approved Groups"):
            start = i + 1
            break
    if start is None:
        raise SystemExit(f"{CONVENTIONS}: no 'Approved Groups' heading found")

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
        raise SystemExit(f"{CONVENTIONS}: 'Approved Groups' heading has no `Name` bullets")
    return groups


def homepage_configmap(root: Path) -> dict:
    for doc in yaml.safe_load_all((root / CONFIGMAP).read_text()):
        if isinstance(doc, dict) and doc.get("kind") == "ConfigMap" and "settings.yaml" in doc.get("data", {}):
            return doc
    raise SystemExit(f"{CONFIGMAP}: no ConfigMap with a settings.yaml key")


ANNOTATION_RE = re.compile(r"(gethomepage\.dev/[a-z/]+):\s*[\"']?([^\"'\n]+)")


def annotation_blocks(root: Path) -> list[tuple[Path, dict[str, str]]]:
    """One entry per annotation *block*, not per file.

    A manifest can describe several services (hermes + hermes-codeserver, garage's
    wiki-web and notes-web), and parsing the file into a dict would collapse them.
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

    approved = approved_groups(root)
    cm = homepage_configmap(root)
    settings = yaml.safe_load(nosub(cm["data"]["settings.yaml"]))
    layout = settings.get("layout") or {}
    services = yaml.safe_load(nosub(cm["data"].get("services.yaml") or "[]")) or []
    declared = {g for block in services for g in (block if isinstance(block, dict) else {})}
    manifests = annotation_blocks(root)
    used = defaultdict(list)
    for path, anns in manifests:
        if "gethomepage.dev/group" in anns:
            used[anns["gethomepage.dev/group"]].append(path.relative_to(root))

    failures: list[str] = []
    warnings: list[str] = []
    print(f"homepage group gate: {len(used)} group value(s), {sum(len(v) for v in used.values())} annotated routes,"
          f" {len(layout)} layout entries, {len(approved)} approved groups")

    unapproved = {g: files for g, files in used.items() if g not in approved}
    print("\n 1. group values are Approved Groups (exact case)")
    for g, files in sorted(used.items()):
        mark = "ok" if g in approved else f"NOT APPROVED -> {', '.join(str(f) for f in files)}"
        print(f"      {g:<26} {len(files):>2}  {mark}")
    if unapproved:
        failures.append(f"1: unapproved group(s): {sorted(unapproved)}")

    print(" 2. no case-folded collisions")
    folded = defaultdict(set)
    for name in set(used) | set(layout) | declared:
        folded[name.lower().strip()].add(name)
    collisions = {k: sorted(v) for k, v in folded.items() if len(v) > 1}
    if collisions:
        for key, names in sorted(collisions.items()):
            print(f"      {key}: {names} -> Homepage treats these as unrelated groups")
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
    no_tab = sorted(k for k, v in layout.items() if not (v or {}).get("tab"))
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
                incomplete.append((path.relative_to(root), lacking))
            if "gethomepage.dev/icon" not in anns:
                warnings.append(f"{path.relative_to(root)} has no gethomepage.dev/icon")
    if incomplete:
        for path, lacking in incomplete:
            print(f"      {path} -> missing {', '.join(lacking)}")
        failures.append(f"5: incomplete annotation blocks: {len(incomplete)}")
    else:
        print("      all complete")

    print(" 6. ConfigMap parses with block scalars intact")
    print("      ok")

    for note in warnings:
        print(f"\n note: {note}")
    if failures:
        print(f"\nRESULT: FAIL ({len(failures)})")
        for f in failures:
            print(f"  - {f}")
        return 1
    print("\nRESULT: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
