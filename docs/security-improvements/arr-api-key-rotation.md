# Rotating the Radarr and Sonarr API keys

Written 2026-12-14. **Not executed yet** — deliberately: the media path must be able to move files while
this runs, and two of the copies can only be changed by hand in a web UI.

## Why rotate

`profilarr` kept both keys unencrypted in `arr_instances.api_key` inside its SQLite database on a PVC
that was readable from the node, from 2026-05-18 until the app was removed on 2026-12-13 (#2739, volume
deleted the same day). Whatever read that path in seven months is unknowable, so the keys are treated as
known rather than as probably-fine. Seerr additionally holds copies of both and serves them to any
authenticated caller of its settings API.

## How the *arr apps actually choose their key (this determines the whole procedure)

From `src/NzbDrone.Core/Configuration/ConfigFileProvider.cs` in Radarr:

```csharp
public string ApiKey
{
    get
    {
        var apiKey = _authOptions.ApiKey ?? GetValue("ApiKey", GenerateApiKey());
        ...
```

`AuthOptions` is bound at `src/NzbDrone.Host/Bootstrap.cs:115`
(`services.Configure<AuthOptions>(config.GetSection("Radarr:Auth"))` plus `.AddEnvironmentVariables()`),
which is what makes `RADARR__AUTH__APIKEY` land in `AuthOptions.ApiKey`. Three consequences:

1. **The environment variable wins** over the key stored in the app's database. Rotating means changing
   what the environment provides; the app starts accepting the new key immediately, no UI action.
2. **Nothing writes the new key back to the database.** `SaveConfigDictionary` skips the `ApiKey` field
   outright (`if (configValue.Key.Equals("ApiKey", …)) continue;`). So the database keeps its own
   original key as a silent fallback: if the environment variable is ever removed, the app reverts to a
   key generated months ago that has been circulating on shared storage. Never delete these env vars
   after rotating; delete the app instead.
3. If the key is lost entirely, the recovery path is the app's own `reset-api-key` command
   (`ResetApiKeyCommand`, same file), not guessing.

I could not read the database's own `ApiKey` row to compare: the images ship no `sqlite3` and no
`python3`, that PVC is `RWO` pinned to one node so mounting it elsewhere would reschedule the app, and a
`grep` over the file is unreliable while the `-wal` file holds recent writes. The runbook does not depend
on knowing its value.

## What holds a copy

Two Bitwarden fields are the source of truth; Git holds only the references. Six manifests read them, and
each renders the key as a container environment variable, so each one needs a restart after the value
changes.

| Bitwarden field | item id | read by |
| --- | --- | --- |
| `api_token` (Radarr) | `f541c7bb-890b-4fa4-991a-dab691790e35` | `downloads/radarr`, `downloads/recyclarr`, `observability/exporters/scraparr`, `default/homepage`, `media/plex/kometa` |
| `SONARR_API_KEY` (Sonarr) | `d0079122-c640-4977-8668-c597520413f9` | `downloads/sonarr`, `downloads/recyclarr`, `observability/exporters/scraparr`, `default/homepage` |

Not in Bitwarden, changed only in the app's UI, and the reason this cannot be a single `git pull`:

| store | where the key lives | how to change it |
| --- | --- | --- |
| Seerr | its settings database, one field per *arr app | Settings → Services → Radarr / Sonarr → **API Key**. The API rejects writes with `403 {"message":"invalid csrf token"}`, so this is browser-only |
| Prowlarr | one `apiKey` per synced application entry | Settings → Apps → each entry |

`Bazarr` has its own item (`96cb93f9-…`); rotate it in the same sitting if you want, but nothing above
depends on it.

## Procedure

Order matters. Both UI stores and the *arr apps themselves must be out of sync for a few minutes; this
sequence keeps the breakage on the components that only *report* rather than on the ones that accept
requests.

1. **Generate** two keys, same shape as the current ones (20 alphanumeric characters):
   `openssl rand -hex 10`. Paste them into Bitwarden only — never into a shell command line, since
   `kubectl` logs the arguments it was given and `exec … -- env` prints secrets to stdout.

2. **Update the two app-internal stores first** (Seerr, Prowlarr) to the *new* values. Between here and
   step 5 they will fail with 401 — Seerr cannot validate a new request, Prowlarr cannot sync — but the
   *arr apps are still running with the old key, so the download queue, imports and recyclarr keep working
   the whole time. Doing it the other way around stops the arrs and leaves Seerr happily "succeeding"
   against a key you are trying to retire.

3. **Change the two Bitwarden fields.** Nothing happens yet: ExternalSecrets refresh on
   `refreshInterval: 12h`, so Git-driven consumers still hold the old value.

4. **Force the sync** rather than waiting up to 12 hours. Patching the CR triggers a reconcile
   (`kubectl -n <ns> patch externalsecret <name> --type=merge -p
   '{"metadata":{"annotations":{"syncrequest":"'$(date +%s)'"}}}'`), and the scheduled refresh is the
   fallback if that does not take. Verify without printing the value:

   ```sh
   kubectl -n downloads get secret radarr-secret -o jsonpath='{.data.RADARR__AUTH__APIKEY}' \
     | base64 -d | wc -c          # 20; compare a hash, not the key itself
   ```

   Compare against the hash of the intended new key. A consumer that still shows the old value means the
   Bitwarden item, not Kubernetes, is what did not change.

5. **Roll the two arr apps**, which is when the new key becomes live:
   `kubectl -n downloads rollout restart deploy/radarr deploy/sonarr`.

6. **Roll the five remaining consumers** — recyclarr, scraparr, homepage, kometa. Until they restart they
   log 401s and show empty dashboards; no data is lost.

7. **Verify each one** (below). Only then close the window step 2 opened, if anything is left failing.

## Verification

Each check is done from inside the cluster so no key crosses to a workstation, and each prints only a
yes/no or a masked value.

| consumer | check | pass condition |
| --- | --- | --- |
| Radarr | `kubectl -n downloads exec deploy/radarr -- sh -c 'curl -s -o /dev/null -w "%{http_code}" -H "X-Api-Key: $RADARR__AUTH__APIKEY" http://radarr.downloads.svc.cluster.local/api/v3/system/status'` | `200` |
| Sonarr | same shape, `sonarr`, `…/api/v3/system/status` | `200` |
| recyclarr | run one sync: `kubectl -n downloads create job --from=cronjob/recyclarr rotate-verify` then read its logs | profiles reported as up to date, no `401` |
| scraparr | `radarr_last_scrape` / `sonarr_last_scrape` in its metrics | value within one scrape interval of `time()` |
| homepage | open the widget | tiles show library counts instead of an error |
| kometa | its logs after a run | no `401` against the *arr endpoints |
| Seerr | Settings → Services → **Test**, then place one real request | test passes and the request reaches Radarr's queue |
| Prowlarr | Settings → Apps → **Test** on every entry | all green, and a fresh index search returns results |

## If it goes wrong

- A consumer 401s and you are sure its Bitwarden field is right → it is the *stored* copy inside Seerr or
  Prowlarr, not Kubernetes. Fix the app, not the Secret.
- A roll happened before the Secret updated → the app came back on the old key. Re-check step 4 before
  touching anything else; re-rolling cannot fix an unchanged Secret.
- Rollback is not "put the old value back in Bitwarden and re-roll": anything you already restarted with
  the new key, plus Seerr and Prowlarr, then breaks in the other direction. Pick whichever key the
  majority of stores hold and make the rest match it.

## Related

- `kubernetes/apps/downloads/profilarr/README.md` — why the app that leaked the keys is gone, and what its
  database showed.
- PR #2739 (retirement), #2740 (recyclarr quality ownership), #2744 (download-path alerting).
