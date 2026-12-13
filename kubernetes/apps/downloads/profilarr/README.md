# Profilarr

**Status:** **RETIRED 2026-12-13** (#2739) — commented out of `../kustomization.yaml`; recyclarr owns quality again.
**Description:** Quality-profile and custom-format management for *arr apps.
**Category:** downloads

---

## Resources
- **Project Repository:** [Profilarr Source Code](https://github.com/Dictionarry-Hub/profilarr)
- **Helm/Manifest Source:** `kubernetes/apps/downloads/profilarr/app`

---

## Related Links
- [Documentation](https://github.com/Dictionarry-Hub/profilarr)
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/application/profilarr)

## Notes
- **Why it was retired.** It was configured on **2026-05-18** — the same day
  (`ef3984b6e`, "fix: disable recylarr temp") that recyclarr was disabled — but the migration was
  never finished. From its own SQLite state on the PVC:

  | Table | Rows | Meaning |
  | --- | --- | --- |
  | `arr_instances` | 2 | Radarr + Sonarr were registered (`http://radarr.downloads:80`, `http://sonarr:80`) |
  | `arr_sync_quality_profiles` | **0** | no quality profile was ever selected for sync |
  | `arr_sync_quality_profiles_config` | **0** | no sync configuration at all |
  | `arr_sync_media_management` | 2 | `trigger=manual`, `should_sync=0`, `last_synced_at=NULL` |
  | `job_runs` | **0** | profile sync never ran once |
  | `upgrade_configs` / `upgrade_runs` | **0 / 0** | no quality-upgrade automation either |

  Across the whole `job_run_history` window **2026-05-18 → 2026-12-13** (the same seven months
  recyclarr was disabled) the only job types that ever ran were `announcements.fetch` (9,475),
  `pcd.sync` (5,295 skipped / 164 success), `backup.create` (200), `logs.cleanup`,
  `backup.cleanup`, and 7 `arr.version.check` calls on 2026-11-05/21 — the last time anyone was in
  the UI. There is no quality-profile sync job type in the history at all. The UI was healthy;
  nothing was ever pushed to the *arrs. That, not a bad recyclarr config, is why custom formats
  had no scores.
- **Rollback.** Uncomment the line in `../kustomization.yaml`. Re-enabling starts from an empty
  instance: the `profilarr` PVC was deleted on 2026-12-13 (nothing referenced it; it held 30 daily
  `backup-*.tar.gz` files and a clone of `Dictionarry-Hub/database`), so there is no instance data to
  come back. Re-enabling would not restore profile sync either — that has to be configured in the UI,
  which is exactly what was missed the first time.
- **Retirement closed a plaintext-credential surface.** `arr_instances` held the Radarr and Sonarr API
  keys unencrypted in `/config/data/profilarr.db`, and both were compared against `*_AUTH__APIKEY` and
  found identical to the keys in active use. Readable by anything with node-local access to the OpenEBS
  path for the whole window 2026-05-18 → 2026-12-13, which is the argument for rotating both keys even
  though the volume is now gone: `docs/security-improvements/arr-api-key-rotation.md`.
- **"It never ran" is the wrong summary — it ran and did nothing.** From the same DB's
  `job_run_history`: `announcements.fetch` 9,493 runs and `pcd.sync` 5,459 runs between 2026-05-18 and
  **2026-12-13T10:44Z** (the minute it was removed), plus 200 nightly `backup.create`. There is no
  profile-sync job type in the history at all, and `arr.version.check` appears exactly 7 times
  (2026-11-05, 2026-11-21) — the fingerprint of someone opening the UI. A deployed, healthy, scheduling
  app that was never pointed at the thing it was for.
- `docs/services-list.md` is generated (`scripts/sync_service_docs.py`); `profilarr.cloudjur.com`
  disappears from it on the next run.
