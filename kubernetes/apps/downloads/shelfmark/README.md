# Shelfmark

**Description:** Automated ebook sourcing feeding Calibre-Web.
**Category:** downloads

---

## Resources
- **Project Repository:** [Shelfmark Source Code](https://github.com/calibrain/shelfmark)
- **Helm/Manifest Source:** `Unknown`

---

## Related Links
- [Documentation]() <!-- Add link to upstream docs -->
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/application/shelfmark)

## Notes
- **Anna's Archive is gone (2026-12-16).** It was this app's only enabled direct-download provider, so ebook
  sourcing stopped returning results. OceanofPDF is now declared in `app/helmrelease.yaml` as the replacement —
  in v1.8.0 it is the *only* other provider that searches on its own. Z-Library and Welib are download-only there:
  their URL templates are `{base}/md5/{md5}`, keyed by an md5 that used to come from an AA search hit. Revisit both
  once upstream ships the promised Welib parser (calibrain/shelfmark#1881).
- **Settings live in two places.** `/config/settings.json` plus per-plugin `/config/plugins/*.json`, none of which
  Flux reconciles. Deployment ENV wins over both (`core/config.py get_for_user`), which is why the mirror list,
  `SOURCE_PRIORITY` and `EXT_BYPASSER_TIMEOUT` are set here rather than left as UI clicks.
- **OceanofPDF needs ~75-80s of Cloudflare solve time**, so `EXT_BYPASSER_TIMEOUT` is raised from the 60000 default;
  at the default every search dies with `Error solving the challenge. Timeout after 60.0 seconds.` FlareSolverr
  solves other sites comfortably inside 60s, so this is site-specific, not a broken solver.
