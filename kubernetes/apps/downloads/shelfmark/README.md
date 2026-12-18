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
- **An empty search page is the metadata provider, not the download source.** Universal-mode search is two layers:
  `/api/metadata/search` (Hardcover / OpenLibrary / Google Books) picks the book, then `/api/releases` asks the
  download sources for files. If the metadata layer returns nothing the page is simply empty, and it returns
  **HTTP 200 with `{"books":[],"total_found":0}`** — the provider's own failure is swallowed, so there is no error
  banner. Check this layer first; `curl`ing the sources proves nothing if no book was ever selected.
- **Hardcover tokens need the `read:catalog` scope.** A scope-less PAT authenticates but is refused per-query:
  `403 insufficient_scope / Missing scopes: read:catalog` (`www-authenticate: Bearer realm="hardcover"`), which
  surfaces in the UI as the empty search above. This bit us on 2026-12-18 with a token that previously worked —
  Hardcover introduced required scopes under an existing credential. Fix is a re-issued token with that scope in
  the Bitwarden item behind `shelfmark-secret`; until then `METADATA_PROVIDER` stays on `openlibrary` (upstream
  default, keyless, verified 32-40 results per query). Note PR #2673 fixed a `401` on the same surface — `401` means
  no key reached the API, `403` means the key is fine and its scopes are not.
- **Do not env-pin `METADATA_PROVIDER`.** It is a UI preference (`user_overridable=True`), so a HelmRelease `env`
  entry would silently override anything chosen in Settings later. The source-layer keys above *are* pinned on
  purpose; this one is not. Per-user overrides live in `/config/users.db` (`user_settings`), currently empty.

