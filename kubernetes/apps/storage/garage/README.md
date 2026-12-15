# Garage

**Description:** S3-compatible object storage for self-hosting.
**Category:** storage

---

## Resources
- **Project Repository:** [Garage Source Code](https://github.com/deuxfleurs-org/garage)
- **Helm/Manifest Source:** `Unknown`

---

## Related Links
- [Documentation](https://garagehq.deuxfleurs.fr)
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/cloud-native/garage)

## Notes
- Garage serves Prometheus metrics from the **admin API** port (3903, `/metrics`), authenticated
  with a token of its own: `[admin] metrics_token`, never `admin_token`. `monitoring/servicemonitor.yaml`
  reads it from `ExternalSecret/garage-metrics-token`, which pulls the same Bitwarden field
  (`GARAGE_METRICS_TOKEN`) that `resources/garage.toml` is rendered from, so rotating the field
  in Bitwarden refreshes both sides within `refreshInterval`. Do not point the ServiceMonitor at
  `garage-secret` instead: that object holds the rendered `garage.toml`, admin token included, and
  Prometheus mounts every key of a Secret it references.
