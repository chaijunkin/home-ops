# Recyclarr

**Description:** Syncs TRaSH Guides settings into Sonarr/Radarr.
**Category:** downloads

---

## Resources
- **Project Repository:** [Recyclarr Source Code](https://github.com/recyclarr/recyclarr)
- **Helm/Manifest Source:** `kubernetes/apps/downloads/recyclarr/app` (app-template, CronJob `0 0 * * *` UTC = 08:00 MYT)

---

## Related Links
- [Documentation](https://recyclarr.dev)
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/application/recyclarr)

## Notes
- **Sole owner of quality metadata.** Recyclarr is the only writer of custom formats and format
  scores in Sonarr/Radarr. Do not run profilarr alongside it — it was retired in #2739 on
  2026-12-13 for this reason.
- **Profiles recyclarr manages** (everything else is manual and it will not touch it):
  - Radarr: `[SQP] SQP-1 (1080p)` (`0896c29d74de619df168d23b98104b22`),
    `[SQP] SQP-1 (2160p)` (`5128baeb2b081b72126bc8482b2a86a0`)
  - Sonarr: `[Anime] Remux-1080p`, `WEB-1080p`, `WEB-2160p (Combined)`
  - A movie/series sitting on any *other* profile gets no quality preference at all.
- **The seven-month gap (2026-05-18 → 2026-12-13).** `ef3984b6e` ("fix: disable recylarr temp")
  commented `./recyclarr/ks.yaml` out of `../kustomization.yaml`, and nothing maintained quality
  for seven months. Symptom left behind: Radarr had two profile families — recyclarr's
  `[SQP] SQP-1 (…)` (ids 10/11, 38 and 48 scored formats, stale since May) and unscored
  `SQP-1 (…)` (ids 7/8, **zero** scored formats) which held most of the library. Check that
  library titles sit on the `[SQP]`-prefixed profiles after a sync.
- **`minSize` is a separate trap.** Radarr's per-quality `minSize` is **MB per minute of runtime**,
  so a wrong value silently blocks every release regardless of scores. See the Radarr README note
  and PR #2731. Scores choose *which* release wins; `minSize` decides whether any is eligible.
- **Watch the first run after a long gap** — `delete_old_custom_formats: true` plus
  `reset_unmatched_scores` rewrites the custom-format set on both apps.
- Verify a run:

  ```sh
  kubectl -n downloads get jobs -l app.kubernetes.io/name=recyclarr
  kubectl -n downloads logs -l app.kubernetes.io/name=recyclarr --tail=60
  ```

  Alerts: `RecyclarrJobFailed`, `RecyclarrSyncStale` (>26h without a run).
