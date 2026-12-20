#!/usr/bin/env python3
"""Verify Envoy Gateway SecurityPolicy targetRefs resolve to real objects, from the offline render.

`ai/opencode-oidc` targeted HTTPRoute "opencode" for 59 days while app-template had actually
created "opencode-app" (routes are named <release>-<routeKey>). A SecurityPolicy whose targetRefs
do not resolve is silently inert: Envoy Gateway applies nothing, writes no status condition, and
neither kubectl nor a dashboard shows a problem -- the hostname was simply served from the
internet without OIDC. Evidence: ai-sandbox/hermes-devbox-2026-12 (results/018, results/024).

Route names that only exist after Helm rendering cannot be checked against raw Git, so this
consumes flate's offline render of the Flux tree, which resolves charts and components exactly
as Flux does:

    mise exec "github:home-operations/flate" -- \\
      flate build -p ./kubernetes/apps -o json > /tmp/rendered.json
    python3 scripts/verify_securitypolicy_targets.py /tmp/rendered.json

Stdlib only, house style cf. verify_homepage_groups.py: the CI runner has no PyYAML and pip
trips PEP 668, and nothing here needs either.

Exit 0 = every targetRef resolves. 1 = dangling or unverifiable refs found. 2 = input unreadable
or contained no SecurityPolicy/HTTPRoute objects -- refuses to report a silent pass.
"""

from __future__ import annotations

import difflib
import json
import sys

# Kinds a SecurityPolicy targetRef may name. Anything else is reported as unverifiable
# rather than skipped, so a new kind cannot slip through as a silent pass.
KNOWN_KINDS = ("HTTPRoute", "GRPCRoute", "Service", "Gateway")


def load_docs(path: str) -> list[dict] | None:
    try:
        if path == "-":
            raw = sys.stdin.read()
        else:
            with open(path, encoding="utf-8") as fh:
                raw = fh.read()
        data = json.loads(raw)
    except (OSError, json.JSONDecodeError) as exc:
        print(f"cannot read render input {path!r}: {exc}", file=sys.stderr)
        return None
    docs = data if isinstance(data, list) else [data]
    return [d for d in docs if isinstance(d, dict) and d.get("kind")]


def main() -> int:
    path = sys.argv[1] if len(sys.argv) > 1 else "-"
    docs = load_docs(path)
    if docs is None:
        return 2

    pools: dict[str, dict[str, set[str]]] = {}
    for d in docs:
        kind = d["kind"]
        if kind not in KNOWN_KINDS:
            continue
        meta = d.get("metadata") or {}
        pools.setdefault(kind, {}).setdefault(meta.get("namespace", ""), set()).add(
            meta.get("name", "")
        )

    policies = [d for d in docs if d["kind"] == "SecurityPolicy"]
    if not policies:
        print(
            "no SecurityPolicy objects in the render -- refusing to report a silent pass",
            file=sys.stderr,
        )
        return 2
    if "HTTPRoute" not in pools:
        print(
            "no HTTPRoute objects in the render -- refusing to report a silent pass",
            file=sys.stderr,
        )
        return 2

    findings: list[str] = []
    checked = 0
    for policy in policies:
        meta = policy.get("metadata") or {}
        pid = f"{meta.get('namespace', '?')}/{meta.get('name', '?')}"
        refs = (policy.get("spec") or {}).get("targetRefs") or []
        if not refs:
            findings.append(f"{pid}: SecurityPolicy has no targetRefs (applies to nothing)")
            continue
        for ref in refs:
            kind = ref.get("kind") or "HTTPRoute"
            ns = ref.get("namespace") or meta.get("namespace", "")
            name = ref.get("name", "")
            if kind not in KNOWN_KINDS:
                findings.append(
                    f"{pid}: targetRef kind {kind!r} is not checked by this script "
                    f"(knows: {', '.join(KNOWN_KINDS)}) -- verify by hand"
                )
                continue
            checked += 1
            if name in pools.get(kind, {}).get(ns, set()):
                continue
            close = difflib.get_close_matches(
                name, sorted(pools.get(kind, {}).get(ns, ())), n=3, cutoff=0.5
            )
            hint = (
                f"; closest {kind} names in namespace {ns!r}: {', '.join(close)}"
                if close
                else f"; no {kind} named {name!r} in namespace {ns!r}"
            )
            findings.append(
                f"{pid}: targetRef {kind}/{ns}/{name} does not resolve {hint}"
            )

    if findings:
        print(f"FAIL: {len(findings)} finding(s):")
        for finding in findings:
            print(f"  - {finding}")
        print(
            "\nA SecurityPolicy with unresolved targetRefs is silently inert: Envoy Gateway\n"
            "applies nothing and writes no status condition. Fix the name (app-template routes\n"
            "are <release>-<routeKey>) or delete the policy."
        )
        return 1

    print(
        f"PASS: {checked} targetRef(s) across {len(policies)} SecurityPolicy object(s) resolve."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
