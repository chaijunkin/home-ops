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
- **Rollback.** Uncomment the line in `../kustomization.yaml`. The `profilarr` PVC carries no Flux
  GC labels (kopiur owns it), so the instance data should survive; re-enable does not restore any
  profile sync — that still has to be configured in the UI, which is exactly what was missed.
- **Retirement also closes a plaintext-credential surface:** `arr_instances` stored the Radarr and
  Sonarr API keys unencrypted in `/config/data/profilarr.db`.
- `docs/services-list.md` is generated (`scripts/sync_service_docs.py`); `profilarr.cloudjur.com`
  disappears from it on the next run.
