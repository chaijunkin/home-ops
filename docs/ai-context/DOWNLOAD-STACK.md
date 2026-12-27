---
description: Media acquisition pipelines per media type — anime, TV/movies, music, ebooks — and the shared download infrastructure.
tags: ["Downloads", "Pipelines", "Plex", "qBittorrent", "SoulSync"]
audience: ["LLMs", "Humans"]
categories: ["Architecture[95%]", "Reference[90%]"]
---

# DOWNLOAD-STACK: Acquisition Pipelines by Media Type

**Purpose**: Which components acquire each kind of media, in what order, and
where files land — so an agent can trace "where should episode X come from?"
without guessing between the parallel stacks.

**Scope**: Acquisition (request → grab → download → import → library).
Playback and server-side tooling live elsewhere (see `kubernetes/apps/media/plex/`).

---

## Pipeline Map

| Media type | Request origin | Automation | Download client | Storage (NFS `smb.cloudjur.com:/tank/Storage`) | Library |
| ---------- | -------------- | ---------- | --------------- | ---------------------------------------------- | ------- |
| Anime (episodes) | implicit (subscription) | autobangumi (Mikan RSS) | qBittorrent, category `Bangumi`, tag `ab:<bangumiId>` | `Anime/<title>/Season N/` | Plex "Anime" |
| TV / Movies | Seerr request | Sonarr / Radarr (indexers via Prowlarr; subtitles via Bazarr) | qBittorrent, categories `tv-sonarr` / `radarr` | arr-managed TV/Movie folders | Plex "TV Shows" / "Movies" |
| Music | playlist / discovery | SoulSync (+ slskd Soulseek client) | SoulSync internal via slskd | `Downloads/slskd/complete/` → `Music/` | Plex "Music" |
| Ebooks | on-demand | Shelfmark (Hardcover, Anna's Archive, zlib, …) | direct HTTP download | `/bookdrop` ingest dir | Calibre-Web-Automated (media ns) |
| Video (ad hoc) | manual | metube (yt-dlp Web GUI) | metube | its PVC / configured output | not library-integrated |

```mermaid
graph LR
    SEERR["Seerr (requests)"] --> SONARR["Sonarr / Radarr"]
    PROWLARR["Prowlarr (indexers)"] --> SONARR
    FLARE["Flaresolverr"] --> PROWLARR
    SONARR --> QBIT["qBittorrent"]
    SONARR --> SAB["SABnzbd (dormant)"]
    QBIT --> IMPORT["arr import + Bazarr subs"]
    IMPORT --> PLEX["Plex TV / Movies"]

    MIKAN["MikanProject RSS"] --> AB["autobangumi"]
    AB --> QBIT2["qBittorrent (Bangumi)"]
    QBIT2 --> REN["autobangumi renamer"]
    REN --> PLEXA["Plex Anime"]

    PLAYLIST["Playlists / discovery"] --> SS["SoulSync"]
    SS --> SLSKD["slskd (Soulseek)"]
    SLSKD --> NFS["NFS Music/"]
    NFS --> PLEXM["Plex Music"]

    HC["Hardcover et al"] --> SM["Shelfmark"]
    SM --> CWA["Calibre-Web-Automated"]

%% MEANING: Three independent acquisition stacks converge on shared
%% clients/storage; only the arr stack and autobangumi use qBittorrent.
%% KEY INSIGHT: A missing title is diagnosed per-stack — find which
%% pipeline owns the media type before touching any component.
```

---

### Capsule: AnimeAcquisition

**Invariant**
Anime episodes are grabbed by autobangumi from Mikan RSS feeds, not by Sonarr or Seerr.

**Example**
autobangumi polls `rssitem` feeds → matches items to bangumi → pushes torrents to
qBittorrent (category `Bangumi`, tag `ab:<bangumiId>`) → its renamer moves files to
`/media/Anime/<title>/Season N/` → Plex "Anime".
//BOUNDARY: The aggregate MyBangumi feed carries only recent items; episodes that
aired before the bangumi was subscribed are never backfilled automatically.

**Depth**
- Feeds, bangumi list, torrent/rename records all live in autobangumi's app DB
  (`/app/data/data.db`), not in Git — manifests only deploy it.
- Per-bangumi `rss_link` is metadata written by the analyser; polling is driven by
  `rssitem` rows. Adding a feed = new `rssitem`, then `POST /api/v1/rss/refresh/<id>`.
- `filter: ["720"]` is an *exclusion* pattern (drops 720p, keeps 1080p).
- Rename conflicts wait for human input (`conflict_policy: hold`).
- SeeAlso: ClientTopology, ConfigLivesInAppDatabases

### Capsule: TvMovieAcquisition

**Invariant**
TV and movies flow Seerr → Sonarr/Radarr → qBittorrent → arr import → Plex.

**Example**
A Seerr request creates a Sonarr/Radarr series/movie entry; indexers come from
Prowlarr (Flaresolverr solves Cloudflare-gated ones); releases grab into
qBittorrent (categories `tv-sonarr` / `radarr`); Bazarr adds subtitles; import
files into the library Plex serves.

**Depth**
- Seerr↔Sonarr/Radarr server wiring lives in Seerr's app config, not Git.
- Autobrr (IRC-announce automation) is deployed in the same namespace but feeds
  the same clients; check its filter state before assuming it is active.
- Recyclarr syncs TRaSH-Guide quality profiles/custom formats into Sonarr/Radarr.
- Profilarr, webhook, and ytdl-sub are NOT deployed (commented out in
  `kubernetes/apps/downloads/kustomization.yaml`).
- SeeAlso: ClientTopology, ConfigLivesInAppDatabases

### Capsule: MusicAcquisition

**Invariant**
Music is acquired by SoulSync (playlist sync + discovery) using slskd as its
Soulseek download backend; files land on NFS and surface in Plex "Music".

**Example**
SoulSync (media ns) resolves playlists → searches Soulseek via slskd (media ns
StatefulSet) → completed downloads appear at NFS `Downloads/slskd/complete`
(mounted `/app/downloads`) → SoulSync transfers, verifies, and tags into NFS
`Music/` (mounted `/app/Transfer`) → Plex "Music".

**Depth**
- Mounts are declared in `kubernetes/apps/media/soulsync/app/helmrelease.yaml`;
  source chains and profiles live in SoulSync's app config (`/app/config`).
- Upstream SoulSync can also source from Tidal/Qobuz/Deezer/YouTube/Prowlarr-
  torrent/usenet/Lidarr — treat as capability, not verified wiring.
- Lidarr is deployed (downloads ns) with a `lidarr` qBittorrent category but no
  traffic through it at last inspection; do not assume it is in the active path.
- SeeAlso: ClientTopology, LibraryEndpoints

### Capsule: EbookAcquisition

**Invariant**
Ebooks are sourced by Shelfmark via direct download into Calibre-Web-Automated's
`/bookdrop` ingest directory.

**Example**
Shelfmark queries Hardcover (metadata) plus Anna's Archive / zlib / welib /
oceanofpdf (files, per `SOURCE_PRIORITY`) and drops epubs into `/bookdrop`;
Calibre-Web-Automated ingests and converts.

**Depth**
- No torrent client in this path; the `books` qBittorrent category is unrelated
  residue, not Shelfmark output.
- SeeAlso: ConfigLivesInAppDatabases

### Capsule: ClientTopology

**Invariant**
qBittorrent is the only actively used download client; SABnzbd is deployed but dormant.

**Example**
Live qBittorrent categories: `Bangumi`, `tv-sonarr`, `radarr`, `prowlarr`,
`Anime-Movies`, `books` (plus empty `lidarr`/`readarr`). SABnzbd history and
queue were both empty at last inspection.

**Depth**
- Qui (downloads ns) is a multi-instance qBittorrent web UI — a view, not another client.
- Before concluding "Usenet is unused", re-check SABnzbd history; empty history
  can also mean it was cleaned.
- SeeAlso: AnimeAcquisition, TvMovieAcquisition

### Capsule: LibraryEndpoints

**Invariant**
All acquired media converges on NFS `smb.cloudjur.com:/tank/Storage`, served by Plex.

**Example**
Plex sections: Movies (movie), Anime (show), TV Shows (show), Music (artist),
Pictures. Jellyfin also runs; WatchState syncs watch state; Maintainerr prunes
by rules; Tautulli provides stats.

**Depth**
- Pods see the share at `/media` (autobangumi, qBittorrent) or via subpath
  mounts (SoulSync `/app/Transfer` = `Music`).
- A file present on NFS but missing in Plex = library scan/agent issue, not an
  acquisition issue; the reverse means diagnose the owning pipeline.
- SeeAlso: ConfigLivesInAppDatabases

### Capsule: ConfigLivesInAppDatabases

**Invariant**
Git manifests deploy the stack; every pipeline's actual wiring lives in app
databases on PVCs.

**Example**
Indexer lists, download-client paths, Seerr server config, autobangumi feeds,
SoulSync profiles: none are in Git. Grep the repo for them and find nothing —
that is expected, not missing config.

**Depth**
- Consequence: GitOps reverts pod-level tweaks but never "deploys" pipeline
  configuration; changes to wiring are made in each app's UI/API and persist on
  its PVC.
- Corollary: cluster state (pods, routes) is verifiable from Git; pipeline
  state is only verifiable through the apps' APIs.
- SeeAlso: all acquisition capsules