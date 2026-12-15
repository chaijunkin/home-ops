# Radarr

**Description:** A fork of Sonarr to work with movies à la Couchpotato.
**Category:** downloads

---

## Resources
- **Project Repository:** [Radarr Source Code](https://github.com/Radarr/Radarr)
- **Helm/Manifest Source:** `http://radarr.downloads`

---

## Related Links
- [Documentation]() <!-- Add link to upstream docs -->
- [Application PRR Document](https://wiki.cloudjur.com/pages/tech/cloudjur/application/radarr)

## Notes

### Deliberate deviation: minimum file size lowered for Bluray qualities

Radarr's minimum file size is **not an absolute**. From
`AcceptableSizeSpecification` (Radarr develop, `src/NzbDrone.Core/DecisionEngine/Specifications/AcceptableSizeSpecification.cs:42-56`):

```csharp
var minSize = qualityDefinition.MinSize.Value.Megabytes();
minSize = minSize * subject.Movie.MovieMetadata.Value.Runtime;   // per MINUTE of runtime
```

So `minSize` is **MB per minute of runtime**. The upstream defaults on the Bluray qualities
(720p `25.7`, 1080p `50.8`, 2160p `102`) mean a 129-minute film had a floor of **3.24 GB / 6.40 GB /
12.85 GB**. YTS ships deliberately small encodes (for that title: 932 MB / 1.9 GB / 5.7 GB), so *every*
YTS release was rejected permanently — and because Radarr searches only once, at add time, the request
just sat in Seerr as `PROCESSING` forever with nothing paging.

**This app is configured with `minSize = 0.8` on `Bluray-720p`, `Bluray-1080p`, `Bluray-2160p`**
(≈100 MB for a two-hour film). Nothing else changed; `maxSize`/`preferredSize` are unset, which means
"unlimited" in that same specification.

- The setting lives in Radarr's database on its PVC, **not in Git**. This note is the only record of it.
  Re-apply it in the UI (Settings → Quality Definitions → *Minimum Size*) or with
  `PUT /api/v3/qualitydefinition/{id}` after any restore, DB rebuild, or Radarr major-version migration —
  otherwise YTS grabs silently stop working again.
- Trade-off accepted: nothing else guards against absurdly small files, and the `Any` quality profile
  used by these requests has `minFormatScore: 0`. If junk-sized grabs show up, raise `minSize` rather
  than re-deriving this from scratch.
- Detection: `MediaGrabStalled` in `kubernetes/apps/observability/exporters/scraparr/app/prometheusrule.yaml`
  pages when monitored movies have no file and the Radarr queue has been idle for 2 days. Per-release
  reasons are only visible via `GET /api/v3/release?movieId=<id>` → `rejections[]`; Radarr logs them at
  debug only.
