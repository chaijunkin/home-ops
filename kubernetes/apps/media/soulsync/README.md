# Soulsync

**Description:** Music/video automation platform: playlist sync, discovery and downloads.
**Category:** media

---

## Resources
- **Project Repository:** [Soulsync Source Code](https://github.com/Nezreka/SoulSync)
- **Helm/Manifest Source:** `Unknown`

---

## Related Links
- [Documentation]() <!-- Add link to upstream docs -->
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/application/soulsync)

## Notes
- **Memory / scheduled restart:** soulsync runs a single gunicorn worker (upstream
  `gunicorn.conf.py`: `workers=1`, no `max_requests`), so its heap creeps to a ~3.4-3.6 GiB
  plateau and is never recycled. The `soulsync-restart` CronJob applies a rolling-restart patch
  every ~4 days (04:00 UTC on the 1st/5th/.../29th) to keep average usage ~2 GiB; the memory
  limit (5Gi) caps runaway above the observed plateau. Durable upstream fix would be gunicorn
  `max_requests` (upstream repo is READ-only for us — proposal tracked in the home-ops
  2026-12-26-llm-serving-alert-sweep incident, results/016b).
- **Scaling:** the `zeroscaler` HPA component scales soulsync 0<->1 with the `nfs_probe`
  (`probe_success`) — if the pod is missing, check the `smb.cloudjur.com` NFS probe first.
