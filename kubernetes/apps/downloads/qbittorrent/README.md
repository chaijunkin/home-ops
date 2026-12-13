# Qbittorrent

**Description:** Free and reliable P2P BitTorrent client.
**Category:** downloads

---

## Resources
- **Project Repository:** [Qbittorrent Source Code](https://github.com/qbittorrent/qBittorrent)
- **Helm/Manifest Source:** `http://qbittorrent.downloads:8080`

---

## Related Links
- [Documentation]() <!-- Add link to upstream docs -->
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/application/qbittorrent)

## Notes
- **The only scrape surface in this pod is gluetun.** qBittorrent has no Prometheus endpoint: `grep
  -a -c -i prometheus /app/qbittorrent-nox` → `0` on the running container, and a shallow clone of
  `qbittorrent/qBittorrent` returns zero hits for "prometheus" repo-wide. `GET :8080/metrics` → 404
  is therefore expected, not something to fix by configuration. gluetun does export
  `gluetun_tun_rx_bytes_total` / `gluetun_tun_tx_bytes_total` on `:9090` once `METRICS_TYPE=prometheus`
  is set, and `app/podmonitor.yaml` scrapes it. Note that gluetun's own firewall drops inbound traffic
  that is not listed in `FIREWALL_INPUT_PORTS`, so any future scrape port goes on that list too.
- **The alerts here watch progress, not errors.** Until 2026-12-13 the only rule covering the torrent
  path was `MediaQueueErrors` (`*_queue_error > 0`). On that day the tunnel restart-looped 3,318 times
  in 16 h with 17 Radarr grabs parked in the queue and *zero* queue errors — a stalled transfer is not
  an error — so the cluster stayed green while nothing arrived. `MediaTunnelFlapping`,
  `MediaTunnelNoProgress` and `MediaTunnelMetricsAbsent` cover that shape. The obvious
  "queue depth unchanged for N hours" variant was rejected deliberately: one legitimately slow torrent
  freezes the depth just as well, so it is a false-positive generator.
- **`QBT_WEBUI_PORT` and `QBT_TORRENTING_PORT` do not configure the container.** Nothing in the image
  reads them (the only `QBT_*` string in `qbittorrent-nox` is `QBT_PARAMETER_NAME`, and the entrypoint
  only seeds `/defaults/qBittorrent.conf` when the config is missing); in the manifest they are YAML
  anchors for the Service and Route ports. The real values live in
  `/config/qBittorrent/qBittorrent.conf` on the PVC — `[WebUI] Port=8080`,
  `[BitTorrent] Session\Port=50413` — which Git does not manage.
- **The WebUI already trusts every pod IP.** `[WebUI] AuthSubnetWhitelistEnabled=true` with
  `10.0.0.0/8, 192.168.0.0/16, 172.16.0.0/12` means any in-cluster caller is unauthenticated (the
  homepage widget relies on this), while `LocalHostAuth=true` means a `curl` to `127.0.0.1` from
  inside the pod *does* demand credentials — the reverse of what people expect when testing.
  `WebUI\Password_PBKDF2` exists only in that file: not in Git, not in Bitwarden, so the PVC is the
  only copy of it.
- **One pinned WireGuard endpoint is the whole path's single point of failure.** With
  `VPN_SERVICE_PROVIDER=custom`, `VPN_ENDPOINT_IP` and the `WIREGUARD_*` keys come from
  `qbittorrent-secret` and name exactly one provider server. When that server degrades, gluetun loops
  on its healthcheck and every torrent stops; there is no failover, so the remedy is a fresh endpoint
  or config from the provider, not a cluster change.
