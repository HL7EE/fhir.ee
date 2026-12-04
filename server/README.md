# fhir.ee server

The server **pulls** everything it serves from this repository and its GitHub Releases. Nothing is
edited by hand on the server. See [README.md](../README.md) for the overall process.

| Part | File | Runs as |
|---|---|---|
| Sync, every 5 minutes | Docker container `fhir-ee-sync`: `docker-compose.yml`, `sync/Dockerfile`, `sync/loop.sh`, `sync/fhir-ee-sync.sh` | uid of `fhirsync` (unprivileged, read-only container, no capabilities; can only write `/srv/fhir.ee`) |
| nginx routes | `nginx/fhir.ee.conf`, `nginx/fhir.ee.locations.conf` | nginx |
| nginx reload on config change | `systemd/fhir-ee-nginx-reload.{path,service}` | root (`nginx -t`, then reload) |

## Layout

```
/srv/fhir.ee/
  repo/                       clone of HL7EE/fhir.ee (updated by the sync)
  www -> www.<commit>/        website, built from repo/root/ (package feed included)
  sites/<code>/<version>/     published IG versions, restored from publications/<code>/sites.txt
  sites/<code>/current        symlink to the current release (from package-list.json)
  sites/<code>/package-list.json
  legacy/{ee-base,mpi,terminology}/   frozen sites published before the pipeline (not synced)
  state/                      sync state; state/nginx-reload triggers the reload unit
```

## What the sync does

1. Updates `repo/` to the latest `main`.
2. Downloads every site in `publications/*/sites.txt` that is missing, checks its sha256 against
   git, and unpacks it to `sites/<code>/<name>/`. Published folders are never changed or removed.
3. Installs each `package-list.json` and points `sites/<code>/current` at the current release.
4. When `main` changed, builds a new `www.<commit>/` and switches the `www` symlink. The package
   feed is taken from git only when every site is in place; otherwise the previous feed stays, so
   the feed never announces a package that cannot be downloaded yet.
5. When `server/nginx/*.conf` changed, touches `state/nginx-reload`.

The sync script runs from `repo/`, so changes to it take effect on the next run. Changes to
`sync/Dockerfile`, `sync/loop.sh` or `docker-compose.yml` need a rebuild (`up -d --build`, see Operate).
The reload units are **copied** to `/etc/systemd/system`, so a change to them needs a manual re-install.

## Test locally

```sh
test/run.sh      # needs docker (or podman) and network access; scratch space in test/.run/
```

It builds the sync image, runs it once against the working tree (assets come from the real GitHub Releases), serves the
result with nginx 1.18 (the server's version) and checks the routes, including legacy URLs and the
"broken site keeps the previous feed" case. CI runs the same test (`.github/workflows/check.yml`).

## Install (one time, as root; done on hl7ee 2026-12-04)

1. Docker (Ubuntu packages):
   ```sh
   apt-get install -y docker.io docker-compose-v2
   ```
2. User, folders and settings:
   ```sh
   useradd --system --home-dir /srv/fhir.ee --no-create-home --shell /usr/sbin/nologin fhirsync
   install -d -o fhirsync -g fhirsync /srv/fhir.ee /srv/fhir.ee/state
   install -d -o root -g root /srv/fhir.ee/legacy
   install -d /etc/fhir-ee
   printf 'FHIRSYNC_UID=%s\nFHIRSYNC_GID=%s\nBRANCH=main\n' "$(id -u fhirsync)" "$(id -g fhirsync)" >/etc/fhir-ee/sync.env
   ```
3. Frozen legacy sites: `/srv/fhir.ee/legacy/{ee-base,mpi,terminology}/` (copied once from the old checkout
   `/opt/fhir/fhir.ee/root/packages/`, which was removed afterwards; also in the offline backup).
4. Repository and nginx reload watcher:
   ```sh
   sudo -u fhirsync git clone --depth 1 --branch main https://github.com/HL7EE/fhir.ee.git /srv/fhir.ee/repo
   cp /srv/fhir.ee/repo/server/systemd/* /etc/systemd/system/
   systemctl daemon-reload
   systemctl enable --now fhir-ee-nginx-reload.path
   ```
5. Start the sync and watch the first run:
   ```sh
   docker compose -p fhir-ee -f /srv/fhir.ee/repo/server/docker-compose.yml --env-file /etc/fhir-ee/sync.env up -d --build
   docker logs -f fhir-ee-sync
   ```

## Rollback

The live config is the symlink `/etc/nginx/conf.d/fhir.conf -> /srv/fhir.ee/repo/server/nginx/fhir.ee.conf`
(switched on 2026-12-04). To roll back a change, revert it in this repository; the sync pulls it and reloads nginx.
`/root/fhir.conf.before-pipeline` is the pre-pipeline config, kept for reference only: the folders it served were removed.

## Operate

```sh
C="docker compose -p fhir-ee -f /srv/fhir.ee/repo/server/docker-compose.yml --env-file /etc/fhir-ee/sync.env"
docker logs --tail 100 fhir-ee-sync                              # sync log
docker exec fhir-ee-sync bash /srv/fhir.ee/repo/server/sync/fhir-ee-sync.sh   # sync now
$C up -d --build                                                # apply image / compose changes
$C restart                                                      # restart the sync
journalctl -u fhir-ee-nginx-reload -n 20                        # nginx reloads
```

The container restarts automatically after a reboot (`restart: unless-stopped`).
