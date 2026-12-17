# Miru

**Description:** Media-server telemetry, live stream monitor, playback history and library analytics for Plex, Jellyfin and Silo (a Tautulli alternative).
**Category:** media

---

## Resources
- **Project Repository:** [Miru Source Code](https://github.com/hononeko/miru)
- **Helm/Manifest Source:** `kubernetes/apps/media/miru` — chart `oci://ghcr.io/hononeko/charts/miru`, tag pinned in `app/ocirepository.yaml`

---

## Related Links
- [Documentation](https://miru.hononeko.app/guide/)
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/application/miru)

## Notes
- **The pod UID must equal the Kopiur mover UID, or every backup snapshot fails with `PermissionDenied`.**
  `helmrelease.yaml` pins `runAsUser`, `runAsGroup` and `fsGroup` to `10001`; those have to stay equal to
  `KOPIUR_PUID`/`KOPIUR_PGID` in `../ks.yaml` (also `10001`). Both halves are deliberately visible in Git
  for exactly that reason — the mismatch was live until #2778. `fsGroupChangePolicy: OnRootMismatch` is
  set so the recursive chown does not run on every boot, which means a snapshot restored with foreign
  ownership is *not* silently repaired.
- **Reconcile order is load-bearing.** The HelmRelease `dependsOn` `kopiur` in `storage`, while `ks.yaml`
  waits on `openebs` and `plex`: the mover, the storage class and the media server all have to exist
  before miru will settle.
- **Plex access comes from Bitwarden, and metrics are pre-wired.** `externalsecret.yaml` maps `PLEX_TOKEN`
  from the vault, `auth.allowLocalLogin` is enabled, and `grafanadashboard.yaml` installs
  `miru-grafana-dashboard` alongside the app. Artwork is cached on a throwaway volume at
  `/tmp/miru-artwork`, so clearing it is always safe.
