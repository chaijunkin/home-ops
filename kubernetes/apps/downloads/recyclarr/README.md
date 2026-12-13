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
- **Recyclarr owns quality definitions now — the Radarr UI is not durable.** Every run rewrites
  per-quality `minSize`/`maxSize` from guide data. A value changed in the UI silently reverts at
  the next run (08:00 MYT). Deviations belong in `resources/recyclarr.yml`:

  ```yaml
  radarr:
    movies:
      quality_definition:
        type: anime
        qualities:
          - name: Bluray-2160p
            min: 15          # MB per minute of runtime
            max: unlimited
  ```

- **Why `type: anime` and not `sqp-uhd`/`sqp-streaming`.** Radarr keeps a single global
  quality-definition table, so the choice is whole-instance. This library is anime films: `anime` is
  `min: 5` MB/min across every quality (nothing silently blocked) and is the guide's pairing for the
  anime profile; `sqp-uhd` sets `Bluray-2160p: 102` (12.85 GB floor at 129 min); `sqp-streaming`,
  which is what SQP-1 normally pairs with, *caps* sizes at 102–222 MB/min and would reject ordinary
  anime Remuxes. The `Bluray-2160p: 15` override is a deliberate scam-release floor (~1.9 GB at 129
  min, while a real 5.7 GB 4K encode is ~45 MB/min).

- **What the first run changed (2026-12-13, verified against the live API).** It adopted the
  existing custom-format sets by name (Radarr: 69 replaced / 1 created / 15 updated; Sonarr: 78
  replaced / 2 created / 12 updated) and rewrote scores on the managed profiles. One regression was
  introduced: `Bluray-2160p` `minSize` went **0.8 → 102** MB/min, i.e. a **12.85 GB** floor on a
  129-minute film, undoing the manual fix recorded in PR #2731. `Bluray-720p` and `Bluray-1080p`
  kept 0.8 (that is also the guide's SQP value). Fixed by switching to `type: anime` plus the
  `Bluray-2160p: 15` override above.
- **Ownership tracking is inside recyclarr, not in the *arr app.** Recyclarr keeps its state in
  `recyclarr.db` on the `recyclarr` PVC; Radarr/Sonarr's `customformat` API has no `trash_id`
  field at all. So "a CF has no trash_id" says nothing about who manages it — do not use that as
  evidence of drift. The real proof of the May–December gap was profilarr's own SQLite
  (`arr_sync_quality_profiles` = 0 rows, `job_runs` = 0) and the zero scored formats on profiles 1–8.
- **Sole owner of quality metadata.** Recyclarr is the only writer of custom formats and format
  scores in Sonarr/Radarr. Do not run profilarr alongside it — it was retired in #2739 on
  2026-12-13 for this reason.
- **Profiles recyclarr manages** (everything else is manual and it will not touch it):
  - Radarr: `[SQP] SQP-1 (1080p)` (`0896c29d74de619df168d23b98104b22`),
    `[SQP] SQP-1 (2160p)` (`5128baeb2b081b72126bc8482b2a86a0`),
    `[Anime] Remux-1080p` (`722b624f9af1e492284c4bc842153a38`, score set `anime-radarr`)
  - Sonarr: `[Anime] Remux-1080p`, `WEB-1080p`, `WEB-2160p (Combined)`
  - A movie/series sitting on any *other* profile gets no quality preference at all.
- **Seerr's default profiles are not in Git — check them whenever the profile set changes.** Seerr
  (`media` namespace) stores each server's default as a numeric `activeProfileId` *plus a cached
  name* in its own SQLite on the `seerr` PVC, and it does not repair that pair when the profile set
  is rewritten underneath it. Measured 2026-12-13: the Sonarr series default was stored as id 8 with
  the cached name `Remux - TV Profile`, a profile that no longer exists — live id 8 is `WEB-2160p`
  with zero scored formats. Expected values after the #2740 profile set:

  | Seerr setting | profile | id | scored formats |
  | --- | --- | --- | --- |
  | Radarr (movies) | `[Anime] Remux-1080p` | 12 | 28 |
  | Sonarr (series) | `WEB-1080p` | 7 | 37 |
  | Sonarr (anime) | `[Anime] Remux-1080p` | 10 | 50 |

  These have to be set in the UI (Settings → Services). The API key authenticates reads only: a
  mutating request answers `403 {"message":"invalid csrf token"}`, because writes are reserved for a
  logged-in session. Reading them requires a port-forward — the Seerr image ships no `curl` and
  Cilium blocks `seerr.media.svc` from other namespaces:

  ```sh
  kubectl -n media port-forward svc/seerr 15055:80   # the Service listens on 80, not 5055
  curl -s -H "X-Api-Key: $SEERR_API_KEY" http://127.0.0.1:15055/api/v1/settings/radarr
  ```
- **The seven-month gap (2026-05-18 → 2026-12-13).** `ef3984b6e` ("fix: disable recylarr temp")
  commented `./recyclarr/ks.yaml` out of `../kustomization.yaml`, and nothing maintained quality
  for seven months. Symptom left behind: Radarr had two profile families — recyclarr's
  `[SQP] SQP-1 (…)` (ids 10/11, 38 and 48 scored formats, stale since May) and unscored
  `SQP-1 (…)` (ids 7/8, **zero** scored formats) which held most of the library.
- **Do not bulk-move the library onto `[SQP] SQP-1`.** Library distribution measured after the
  first sync: 17 movies on `SQP-1 (1080p)` (id 8, unscored), 15 on `Any` (id 1), 1 on
  `Remux-1080p - Anime` (id 9), 2 on `[SQP] SQP-1 (1080p)` (id 10) — 26 of 33 monitored movies have
  no file. The 17 on the unscored profile are **anime films** (K-ON!, Ghost in the Shell, Tokyo
  Ghoul, The Stranger by the Shore…), and SQP-1's custom formats are live-action labels (studio and
  audio tiers that Nyaa releases never match). Hence `[Anime] Remux-1080p` in the config: anime
  titles move onto that profile, never onto `[SQP]`, which would trade "no preference" for
  "preference against the wrong thing". Resolved the same day: 30 Japanese-language titles moved onto
  `[Anime] Remux-1080p` (classified by Radarr's own `originalLanguage`, not by title matching),
  leaving 2 on `[SQP] SQP-1 (1080p)`, 2 on `Any` and 1 on the legacy `SQP-1 (1080p)`.
- **Triggering a search: the command is `MoviesSearch`, not `SearchMissing`.** Radarr 5.x rejects
  `{"name":"SearchMissing"}` with `Sequence contains no matching element` (no such handler). Use the
  interactive-search command with explicit ids:

  ```sh
  curl -X POST -H "X-Api-Key: $KEY" -H "Content-Type: application/json" \
    -d '{"name":"MoviesSearch","movieIds":[104,106]}' "$RADARR/api/v3/command"
  ```

  Nothing searches missing titles on a schedule, so a title added while quality was broken stays
  fileless until this runs. Radarr grabs the **highest-scoring** eligible release, not the smallest.
- **`hold=100` on `[Anime] Remux-1080p` means "tiered release groups only".** The guide's
  `Anime BD/Web Tier` formats are release-title regexes over group names (`[Arg0]`, `[MTBB]`,
  `[Kawatare]` …); a release from a group in no tier scores exactly **0** and is therefore never
  grabbed automatically. That is intended, but it means some titles never fill — measured
  2026-12-13: *Harmonie*, *Loups=Garous* and *Chiikawa* only had untiered groups
  (`AR1G4T0`, `BluDragon`, `Sunshine`), and *Tokyo Ghoul: Jack* is worse than that: Radarr's matching
  returns *King Jack*, *Jack of the Red Hearts* and *Jackrabbit* instead of the OVA, so no profile
  setting can fix it. Score a release yourself before concluding the profile is wrong: the tiers are
  regexes over the release title (`ReleaseTitleSpecification`), and recomputing them reproduces
  Radarr's `customFormatScore` from `GET /api/v3/release?movieId=` on every release whose group sits
  in one tier. The residual cases are `SourceSpecification` gates — a group listed in both a BD and a
  Web tier only scores the one matching its actual source.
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

  Alerts: `RecyclarrJobFailed` and `RecyclarrSyncStale`. The staleness rule needs a
  `kube_job_status_start_time` series older than 26 h, so the CronJob must **not** set
  `ttlSecondsAfterFinished` — a 24 h TTL deleted the Job and its series before the threshold was
  reachable and the alert could never fire (that was the state until the TTL was removed; it was
  measured as `count(kube_job_status_start_time{namespace="downloads"})` = 0 between runs while the
  metric exists cluster-wide).
