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
- **Nothing in this pod is scrapeable today.** qBittorrent has no Prometheus endpoint: `grep -a -c -i
  prometheus /app/qbittorrent-nox` → `0` on the running container, and a clone of
  `qbittorrent/qBittorrent` returns zero hits for "prometheus" repo-wide — `GET :8080/metrics` → 404 is
  a product fact, not a configuration gap. gluetun *does* have an exporter upstream
  (`gluetun_tun_rx_bytes_total` / `_tx_bytes_total` on `:9090`, enabled by `METRICS_TYPE=prometheus`),
  but **not in the pinned image**: this container reports `v3.41.3 (commit 3d1e20c)` and that tag has no
  `internal/metrics` package (`git grep METRICS_ v3.41.3` → nothing; it exists only on master). Setting
  `METRICS_TYPE` there is silently ignored and nothing listens on 9090, so `FIREWALL_INPUT_PORTS` stays
  at `8080`. PR #2742 shipped on the master source and was reverted by `fix/media-tunnel-alerting-actually-works`.
  To revisit: bump the image, then a PodMonitor on `targetPort: 9090` plus `FIREWALL_INPUT_PORTS: 8080,9090`
  (gluetun's own firewall drops inbound not on that list).
- **`MediaTunnelRestartLooping` (in `app/lokirule.yaml`) is what actually covers the 2026-12-13 outage.**
  Before that day the only rule on the torrent path was `MediaQueueErrors` (`*_queue_error > 0`). The
  tunnel then restart-looped 3,318 times in 16 h with 17 Radarr grabs parked and *zero* queue errors — a
  stalled transfer is not an error — so 449 alerting rules stayed quiet. Since neither downloader exports
  progress, the alert counts the restart signature in gluetun's logs (`137` matching lines per 15 m during
  the incident, threshold `> 10`). Two gaps remain on purpose: "tunnel up but no peer progress" needs the
  image bump or a qBittorrent exporter with the WebUI password (which lives only on the PVC), and the
  obvious "queue depth unchanged for N hours" rule was rejected because one legitimately slow torrent
  freezes the depth just as well.
- **Port forwarding is watched by `MediaPortForwardUnavailable` and `MediaPortForwardUnmonitored`.**
  The 2026-12-11 loss of the forwarded port sat unnoticed for three days, so both halves are covered:
  the *state* (gluetun's access log keeps recording the 22-byte `{"port":0,"ports":[]}` answer, or the
  forwarding service refuses to start) and the *blindness* (`absent_over_time` on the poll itself,
  because while nothing was polling no value-based rule could ever have fired). The byte thresholds
  come from the wire format, not guesswork: 22 B is the empty answer, any real port is >= 28 B. Note
  that `absent()` is not valid LogQL and gluetun v3.41.3 attempts forwarding **once per VPN session**
  (`internal/vpn/tunnelup.go` → the update branch of `internal/portforward/loop.go` never re-arms a
  retry), so a restart cannot fix a refused NAT-PMP request and a single success line per session rules
  out any "count the successes" design.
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
- **Whether port forwarding works at all is decided while generating the provider config, not in the
  cluster.** Proton answers NAT-PMP only if the WireGuard config was generated on a **P2P** server with
  `Select VPN options -> NAT-PMP (Port Forwarding)` ticked and **Moderate NAT off** (the two features are
  mutually exclusive). That checkbox is **unchecked by default and is not gated by server choice**, so a
  default "Create" silently yields a peer that refuses the request — gluetun logs
  `getting external IPv4 address: ... read udp 10.2.0.2:...*5351: recvfrom: connection refused` and
  `/v1/portforward` returns the 22-byte empty answer forever. Because forwarding is attempted once per
  VPN session (above), no restart, rollout or value tweak can recover it; the config has to be
  regenerated with the box ticked. Proton's own picker shows P2P servers with a `P` marker.
- **Rotating that config is one write to four fields, and three stores with two pull-only steps.** The
  values live in Bitwarden, not Git: item `f28a7000-9e7b-47b4-91db-3afce8393773` (display name
  `qbittorent-secret` — misspelled, so searching the vault for "qbittorrent" returns nothing) with hidden
  fields `qbittorrent_vpn_endpoint_ip`, `qbittorrent_wireguard_public_key`,
  `qbittorrent_wireguard_private_key` and `qbittorrent_wireguard_addresses`. They are one provider config
  and must be replaced together. External Secrets then copies them into `qbittorrent-secret` on a
  **pull-only** `refreshInterval: 1h` — nothing pushes from the vault, and the `Ready` condition's
  `lastTransitionTime` is not a last-sync timestamp, so 0-60 min of apparent staleness is normal — and
  gluetun reads the four values **once at container start**, so `kubectl rollout restart` is what actually
  applies them. Verify in that order: Secret holds the new endpoint, gluetun logs `port forwarded is <N>`,
  `/v1/portforward` returns >= 28 B.
- **qbop reconciles the granted port into qBittorrent, and its log is on the PVC, not in `kubectl logs`.**
  With `PORT_SOURCE=gluetun` it polls `http://127.0.0.1:8000/v1/portforward` every 45 s and, once three
  polls agree, writes `listen_port` through the Web API, logging `qBit port has been updated to <N>` to
  `/opt/qbop/log/qbop.log`. The mapping is therefore self-healing across restarts rather than manually
  copied, and it is why qbop needs `QBIT_USER`/`QBIT_PASS` while the app container needs neither.
