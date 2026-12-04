# FHIR package publication on fhir.ee

Plan for publishing FHIR Implementation Guide (IG) packages on `https://fhir.ee` in a semi-automatic,
repeatable way that follows FHIR community conventions.

Status: **proposal**. Pilot IG: **MPI**, followed by **SPD**. **ee-base** (`HL7EE/ig-ee-base`) uses the same process for its future versions.

---

## 1. Goals

- A published package is **immutable**: `ee.fhir.<code>#<version>` is built once and never changed.
- Only **listed IGs** are published, and only when the publisher team starts a publication. Most IG repos stay CI-only.
- **Nothing is edited by hand on the server.** The feed, `package-list.json` files and web content all come
  from git and GitHub Releases.
- **Both CI styles are supported**: GitHub Pages (`github.tehik.ee/<repo>/`, smart-base `ghbuild`) and the
  FHIR-native `build.fhir.org` webhook.
- **The server pulls** (Docker container) and holds no credentials. No SSH deploy from GitHub.
- The server can be **fully rebuilt** from git plus Release assets.

## 2. How the FHIR community sees package publication

- The **NPM package (`package.tgz`) is the published artifact**. The IG website is its documentation.
- Package identity is `package-id#version` plus a canonical URL. A version is never republished; a fix is a new version.
- **CI builds** (`build.fhir.org`, GitHub Pages) are for development only. **Releases** live at a stable path,
  normally `{canonical}/{version}/`, and the canonical root shows the latest release.
- `package-list.json` at the canonical root is the official version history.
- Packages are discovered through an **RSS `package-feed.xml`** registered in
  [FHIR/ig-registry](https://github.com/FHIR/ig-registry). `packages2.fhir.org` crawls the feed, and
  Simplifier (`packages.fhir.org`) syncs from there. Nothing needs to be uploaded to Simplifier.
- Published IGs depend on **fixed versions**, never `current` or `dev`.

## 3. Current state and problems

| Area                     | Today                                                                                                                                             |
|--------------------------|---------------------------------------------------------------------------------------------------------------------------------------------------|
| Publishing               | Built manually with `-publish https://fhir.ee/packages/<ig>/<v>/site`, copied to the server by hand, and a feed item added by hand.               |
| Server content           | Published versions exist **only on the server** (untracked in git). The server checkout is 8 commits behind origin, with 1142 deleted files.      |
| `update_root_folder.sh`  | Obsolete (copies to a folder nginx does not serve) and dangerous (`git pull` on a dirty tree).                                                    |
| Canonical URLs           | `https://fhir.ee/mpi`, `https://fhir.ee/base` and any unknown path return the home page with HTTP 200 (the `try_files ... /index.html` fallback). |
| `package-list.json`      | ee-base and terminology lists are outdated; MPI has none (404).                                                                                   |
| Feed                     | Hand-written, with invalid RFC 822 dates; terminology 0.2.1 is missing.                                                                           |
| Package `url`            | 8 of 24 published packages carry a local build path (`file:///...`) as their `url`, because they were built without `-publish`.                   |
| nginx "current" pointers | Stale (ee-base → 1.2.0, mpi → 1.2.0, terminology → 0.2.2).                                                                                        |
| MPI CI                   | `main.yml` builds with the release `-publish` URL on every push, so CI output claims to be a release.                                             |
| SPD                      | CI on build.fhir.org (0 errors). Depends on `hl7.fhir.uv.extensions: current`, which must be pinned before release.                               |

## 4. Now vs proposed

**In short:** today a new version reaches fhir.ee through manual steps on the server. In the proposal, the IG team
marks a version as ready, the publisher team starts the publication with a few clicks, and everything else happens
automatically and the same way every time.

|                                                                            | Now                                                                | Proposed                                                                                                                                  |
|----------------------------------------------------------------------------|--------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------|
| **How a version gets published**                                           | A person builds it and copies files to the server by hand          | The IG team marks the version as ready; the publisher team starts the publication                                                         |
| **Who decides**                                                            | Whoever has server access                                          | The publisher team: only they can start a publication                                                                                     |
| **Which IGs can be published**                                             | No clear rule                                                      | Only IGs on an agreed list (MPI first, then SPD; ee-base for its next version)                                                            |
| **Quality check before publishing**                                        | None                                                               | Automatic checks (versions, no dependencies on unfinished guides); the publisher reviews the quality report and decides before publishing |
| **Mistakes, e.g. a wrong or repeated version number**                      | Possible, and can overwrite what users already downloaded          | Blocked automatically; a published version can never change                                                                               |
| **Knowing what was published**                                             | Hard to tell which source a version came from                      | Every version links to its exact source and build                                                                                         |
| **Backup**                                                                 | Published guides exist only on one server                          | Every published version is stored on GitHub; the server can be restored from it                                                           |
| **Effort per release**                                                     | Several manual steps on the server                                 | A few clicks; no server work                                                                                                              |
| **Web address of a guide**                                                 | Several different addresses, some outdated                         | One address per guide, e.g. `https://fhir.ee/mpi`, always showing the latest version; older versions at `https://fhir.ee/mpi/1.5.0/`      |
| **Broken links**                                                           | Unknown pages silently show the fhir.ee home page                  | Unknown pages show "not found"                                                                                                            |
| **Visibility to the FHIR community** (FHIR package registries, Simplifier) | Works, but the list of versions is edited by hand and partly wrong | The same channels, with an automatically correct list                                                                                     |

**What stays the same**

- IG teams keep building and previewing their guides as today (GitHub Pages or build.fhir.org).
- All already-published versions and their links keep working.
- Packages still reach the FHIR package registries and Simplifier automatically.
- The terminology guide is retired: its existing versions stay available, but no new versions are published.

## 5. Design

### 5.1 Key principle: the release build is separate from the CI build

A CI build cannot be published as-is: its package `url`, links and labels point to the CI location.
The publish workflow therefore **always rebuilds from a tag** with
`-publish https://fhir.ee/<code>/<version>`. An IG's CI style only affects the `ci-build` link in its
`package-list.json`. IG repos need **no publishing workflow** of their own.

### 5.2 Components

| Component                               | Location                          | Role                                                                                                                                                                                                                                                                 |
|-----------------------------------------|-----------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| IG repo                                 | `TEHIK-EE/ig-ee-*` (or `HL7EE/*`) | Source, CI build, `publication-request.json`, release tags `vX.Y.Z`.                                                                                                                                                                                                 |
| `igs.yaml`                              | this repo                         | Allowlist of publishable IGs and their fixed identity and build settings.                                                                                                                                                                                            |
| `publish.yml`                           | this repo, GitHub Actions         | Started by the publisher team. Builds from a tag, runs gates, creates the Release asset and commits metadata using the built-in `GITHUB_TOKEN` (no special user).                                                                                                    |
| Release assets                          | this repo, GitHub Releases        | Immutable full site per version, e.g. Release `mpi-1.6.0` with asset `mpi-1.6.0.tgz`. Of the sites published before the pipeline, only the latest release of each IG (mpi 1.5.0, base 2.0.0, terminology 1.0.0) is kept, as assets of one Release, `legacy-archive`. |
| `publications/<code>/sites.txt`         | this repo                         | One line per site folder: `<name> <sha256> <asset URL>`. The server sync restores exactly these folders and verifies the checksums.                                                                                                                                  |
| `publications/<code>/package-list.json` | this repo                         | Version history per IG (source of truth).                                                                                                                                                                                                                            |
| `root/packages/package-feed.xml`        | this repo                         | Generated by `tools/gen_feed.py` from all `package-list.json` files; CI (`check.yml`) fails if it is out of date.                                                                                                                                                    |
| `fhir-ee-sync`                          | hl7ee, Docker                     | Pulls git and Release assets into `/srv/fhir.ee`.                                                                                                                                                                                                                    |
| nginx                                   | hl7ee host                        | Generic config, written once; no reload needed per publication.                                                                                                                                                                                                      |

### 5.3 `igs.yaml` (allowlist)

```yaml
mpi:
  repo: TEHIK-EE/ig-ee-mpi
  package-id: ee.fhir.mpi
  canonical: https://fhir.ee/mpi
  ci: https://github.tehik.ee/ig-ee-mpi/              # ghbuild / GitHub Pages
spd:
  repo: TEHIK-EE/ig-ee-spd
  package-id: ee.fhir.spd
  canonical: https://fhir.ee/spd
  ci: https://build.fhir.org/ig/TEHIK-EE/ig-ee-spd/   # build.fhir.org
  tx: https://term.tehik.ee/fhir                      # optional extra publisher args
```

An IG not listed here cannot be published.

### 5.4 `publication-request.json` (in the IG repo, HL7 format)

```json
{
  "package-id": "ee.fhir.mpi",
  "version": "1.6.0",
  "path": "https://fhir.ee/mpi/1.6.0",
  "status": "trial-use",
  "sequence": "STU 1",
  "desc": "Trial use release 1.6.0",
  "first": false
}
```

### 5.5 Publication gates (enforced by `publish.yml`)

The workflow never chooses a version. It builds exactly what the IG repo contains at the given tag.
The run stops if any of these checks fails:

1. **The ref is a tag in the IG repo** whose commit is on the default branch (`main`/`master`).
2. **The versions agree:** tag `vX.Y.Z` = `version:` in `sushi-config.yaml` = `version` in `publication-request.json`.
3. **The version is not already published**, checked against `package-list.json` and the Release assets.
4. **The version is higher than the latest published version.** A lower version (a fix on an older line) needs the explicit
   `patch-old-line` input; it is published but does not become `current`.
5. **`package-id`, canonical and `path`** match the IG's entry in `igs.yaml`.
6. **No `current`/`dev` dependencies.**
7. **The built package is the right one:** its id, version and `url` (`https://fhir.ee/<code>/<version>`) match.

**QA errors do not stop the workflow.** IG Publisher QA results (errors, warnings, hints) are reported in the run
summary and recorded in the Release notes, but whether a version with QA errors is published is a **decision of the
publisher (person)**, made before starting the publishing run (see 5.5.1).

#### 5.5.1 QA review before publishing

The FHIR community expects a release to have **0 QA errors**, or every remaining error reviewed and explained. Errors in
a published package reach everyone who validates against it, and a published version never changes.

Before starting a publishing run (`dry-run` off), the publisher:

1. Runs the workflow with `dry-run` on and opens `qa.html` in the build artifact (or the CI build's QA page).
2. Looks at every **error**: is it caused by the IG content, by the IG Publisher version, or by an external service (for example a terminology server)?
3. Decides:
    - **IG errors** (wrong codes, displays, broken references, invalid examples): send back to the IG team; do not publish.
    - **Known external causes** that do not affect the IG content: may be published; write the reason in the Release
      notes after the run (edit the Release on GitHub) and inform the owner of the external service.
    - When unsure, do not publish. A new version is cheap; a wrong published version stays forever.
4. Also glances at **warnings**: a sudden jump compared to the previous release is worth a question to the IG team.

There is no separate approval step: starting the run is the publication decision. Only people with write access
to this repo (the publisher team) can start it. The `dry-run` input (on by default) runs the build and all gates without
publishing anything.

Each Release records the IG commit SHA and the IG Publisher version, so builds are traceable even if a tag is moved.

### 5.6 Server (pull model)

`fhir-ee-sync` is a Docker container (alpine + git, curl, jq) that runs the sync script from its repo clone every
5 minutes, as the unprivileged `fhirsync` uid, read-only and without capabilities; it can only write `/srv/fhir.ee`.
Details, install and switch steps: [server/README.md](server/README.md). Each run:

1. Updates its clone of this repo (public, so it needs no credentials).
2. For every line in `publications/*/sites.txt` whose folder is missing, downloads the asset, checks its sha256 against
   git and unpacks it to `/srv/fhir.ee/sites/<code>/<name>/` (atomically). Published folders are never changed.
3. Installs each `package-list.json` and points the `sites/<code>/current` symlink at the current release.
4. When `main` changed, rebuilds the website (`www`, from `root/`) and switches to it atomically. The package feed is taken
   from git **only when every site is in place**; otherwise the previous feed stays, so the feed never advertises a package
   that is not yet downloadable.
5. When the nginx configuration in this repo changed, asks the root-owned `fhir-ee-nginx-reload` unit to run `nginx -t`
   and reload.

Host nginx stays in place (it also serves other sites and certbot). The fhir.ee routes live in this repo (`server/nginx/`) and are written once:

| URL                                                  | Served from                                                           |
|------------------------------------------------------|-----------------------------------------------------------------------|
| `/<code>/<version>/…`                                | `/srv/fhir.ee/sites/<code>/<version>/`                                |
| `/<code>/…` (canonical root)                         | `/srv/fhir.ee/sites/<code>/current/`                                  |
| `/<code>/package-list.json`                          | `/srv/fhir.ee/sites/<code>/package-list.json`                         |
| `/packages/package-feed.xml`, other pages            | `/srv/fhir.ee/www/` (website from `root/`)                            |
| `/CodeSystem`, `/ValueSet`, `locations/*.conf`       | unchanged                                                             |
| Legacy `/packages/<ig>/…`, `/ig/<ig>/…`              | `/srv/fhir.ee/legacy/<ig>/…` (frozen folder, not managed by the sync) |
| Old `/ig/<ig>/current`, `/ImplementationGuide/<ig>/` | 301 to the canonical URL                                              |
| Unknown paths                                        | **real 404** (no `/index.html` fallback)                              |

`test/run.sh` tests all of this end to end (the sync image against the real Releases, nginx 1.18, route checks); CI runs it too.

### 5.7 Legacy content

- **Terminology** (`ee.fhir.terminology`): **deprecated and frozen**. No new versions. Existing URLs and feed items stay,
  because the registries already reference them.
- **Latest legacy releases** (MPI 1.5.0, ee-base 2.0.0, terminology 1.0.0): stored in the `legacy-archive` Release and
  restored by the sync (also served at `/mpi/1.5.0/`, `/base/2.0.0/`). Their old `/packages/<ig>/<v>/site` and
  `/ig/<ig>/<v>/site` URLs stay, because they are baked into the published packages.
- **Older legacy versions and extras** (23 folders: MPI 1.1.0–1.4.0, ee-base 1.1.0–1.3.0, terminology 0.x, plus
  `ee-base/0.9.2`, `ee-base/ballot-2023-may`, `mpi/r1`, `mpi/STU1`): not stored on GitHub. **They stay online**:
  at the switch, the published folders move from `/opt/fhir/fhir.ee/root/packages/` to the frozen folder
  `/srv/fhir.ee/legacy/`, which keeps serving all old `/packages/...` and `/ig/...` URLs. The sync never touches it.
  Copies also exist in the server's pre-upgrade backup (same disk) and in an offline backup of all 26 folders.
- New versions of MPI and ee-base are published through the new process.
- Existing feed GUIDs are kept unchanged, so the registries do not re-index anything.

## 6. Process diagram

```mermaid
flowchart LR
    subgraph IG["IG repo (TEHIK-EE/ig-ee-*)"]
        dev["Push to main"] --> ci{"CI style"}
        ci -->|ghbuild| pages["github.tehik.ee/repo/<br/>(CI build)"]
        ci -->|webhook| bfo["build.fhir.org/ig/TEHIK-EE/repo/<br/>(CI build)"]
        tag["Tag vX.Y.Z<br/>+ publication-request.json"]
    end

    subgraph REPO["fhir.ee repo (GitHub Actions)"]
        dispatch["Run publish.yml<br/>ig=mpi, ref=vX.Y.Z"] --> build["Checkout IG at tag<br/>IG Publisher -publish https://fhir.ee/code/version"]
        build --> gates{"Gates:<br/>allowlist, versions match,<br/>not yet published,<br/>no current deps, package id/url"}
        gates -->|fail| stop["Run stops"]
        gates -->|pass| release["GitHub Release code-X.Y.Z<br/>code-X.Y.Z.tgz"]
        release --> meta["Commit package-list.json, sites.txt<br/>+ regenerated package-feed.xml"]
    end

    subgraph SRV["hl7ee server"]
        sync["fhir-ee-sync (Docker)<br/>git pull + download assets"] --> files["/srv/fhir.ee/sites/code/version<br/>current symlink, feed last"]
        files --> nginx["nginx<br/>https://fhir.ee/code/..."]
    end

    subgraph REG["FHIR registries"]
        p2["packages2.fhir.org<br/>crawls feed"] --> simp["Simplifier / packages.fhir.org<br/>syncs later"]
    end

    tag -.->|" publisher starts run "| dispatch
    meta -.->|poll| sync
    release -.->|download| sync
    nginx -.->|package - feed . xml| p2
```

## 7. How to release

### 7.1 One-time onboarding of an IG (publisher team)

1. Check the IG identity in `sushi-config.yaml`: `id: ee.fhir.<code>` and `canonical: https://fhir.ee/<code>`.
   The canonical must be unique and must not be the bare `https://fhir.ee`.
2. Add the IG to `igs.yaml` in this repo (repo, package-id, canonical, CI URL, optional `tx`).
3. Create `publications/<code>/package-list.json` with the `current` (ci-build) entry pointing to the IG's CI build URL.
4. Ask the IG team to add `publication-request.json` to the IG repo.

### 7.2 Each release: IG team (in the IG repo)

1. Set `version:` in `sushi-config.yaml` to the new version, e.g. `1.6.0`, and set `releaseLabel`/`status` appropriately.
2. Update `publication-request.json`: `version`, `path` (`https://fhir.ee/<code>/<version>`), `status`, `sequence`, `desc`.
3. Pin all dependencies to fixed versions (no `current`/`dev`).
4. Check the QA page of the CI build (GitHub Pages or build.fhir.org): aim for **0 errors**; for any error that remains,
   tell the publisher team why (for example an external terminology server problem).
5. Merge to the default branch.
6. Tag the merge commit `vX.Y.Z` and push the tag (optionally create a GitHub Release for it).
7. Ask the publisher team to publish `<code>` at `vX.Y.Z`.

### 7.3 Each release: publisher team (in this repo)

1. Open **Actions → publish → Run workflow** with `ig=<code>` and `ref=vX.Y.Z`, `dry-run` on (the default; a branch is
   accepted, so this works before tagging). Set `patch-old-line` only for a fix on an older version line.
2. Wait for the build and gates. If a gate fails, nothing is published: send the log to the IG team and stop.
3. **Review QA** in the run summary and in `qa.html` of the build artifact, and **decide whether to publish**
   (section 5.5.1). The workflow does not stop on QA errors; this decision is yours.
4. Run the workflow again with `dry-run` **off**. It creates the Release `<code>-X.Y.Z` (QA counts in the notes) and commits
   `package-list.json`, `sites.txt` and the feed. If you published with QA errors, add the reason to the Release notes.
5. Within a few minutes the server sync publishes it. Check:
    - `https://fhir.ee/<code>/X.Y.Z/` opens the IG,
    - `https://fhir.ee/<code>/X.Y.Z/package.tgz` downloads,
    - `https://fhir.ee/<code>/` shows the new version (unless it is a `patch-old-line` release),
    - `https://fhir.ee/packages/package-feed.xml` contains `ee.fhir.<code>#X.Y.Z`.
6. Within hours, check `https://packages2.fhir.org/packages/ee.fhir.<code>`; Simplifier follows later.

### 7.4 Rules

- Never change or delete a published version. Publish a new version instead.
- Never edit files on the server. Change this repo and let the sync apply it.
- Never move a tag that has been published.

## 8. Rollout

| Phase         | Work                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
|---------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| 0. Safety     | `tools/migration/archive-legacy.sh` packs all 26 published folders on the server (read-only) into an offline backup, uploads the latest release of each IG to the Release `legacy-archive`, and writes `publications/<code>/sites.txt`. Remove `update_root_folder.sh`.                                                                                                                                                                                                                                                                                                                                                                                         |
| 1. Foundation | **Done in this repo:** `igs.yaml`; `publications/{mpi,base,terminology}/package-list.json` imported from the server; `tools/gen_feed.py` (feed identical to the live one, plus the missing terminology 0.2.1); `check.yml`. **Done:** `server/` (sync container, nginx reload units, generic nginx config), `test/run.sh` (end-to-end, passing), CI jobs. **Installed on hl7ee (2026-12-04):** Docker, `fhirsync`, legacy copy in `/srv/fhir.ee/legacy/`, sync container following `publication-pipeline`, reload watcher, preview on `127.0.0.1:8081` (all checks pass). **Next:** merge to `main`, set `BRANCH=main`, switch nginx over (`server/README.md`). |
| 2. MPI pilot  | **Done:** `publish.yml` and `tools/publish.py` (gates tested locally against the MPI 1.6.0 branch). MPI 1.6.0 prepared in `TEHIK-EE/ig-ee-mpi` branch `release-1.6.0` (version, `publication-request.json`, CI without `-publish`, `_publish.sh` removed). **Next:** merge fhir.ee to `main` (needed to run `publish.yml`), dry run, merge MPI branch, tag `v1.6.0`, publish.                                                                                                                                                                                                                                                                                   |
| 3. SPD        | Pin `hl7.fhir.uv.extensions`, add `publication-request.json`, tag `v1.0.0`, publish.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| 3b. ee-base   | Next ee-base version: same CI change as MPI (`master.yml` also builds with the release `-publish` URL), add `publication-request.json`, tag, publish.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| 3c. Cleanup   | Remove everything the new process makes irrelevant; see section 9. Repo cleanup can start once `legacy-archive` exists; the old server folders once nginx serves from `/srv/fhir.ee` (the obsolete script and its copy folder go in Phase 0).                                                                                                                                                                                                                                                                                                                                                                                                                   |
| 4. Optional   | Auto-trigger from IG GitHub Releases (needs a GitHub App token for cross-repo dispatch). Scheduled report of IGs whose `main` version is ahead of the latest published one. Redirects for canonical resource URLs (`/mpi/StructureDefinition/x` → `StructureDefinition-x.html`).                                                                                                                                                                                                                                                                                                                                                                                |

## 9. Cleanup

Anything the new process replaces is removed, so that only one way of publishing remains and nobody uses an
outdated file by mistake. Removed files stay available in git history. The latest legacy release of each IG stays in
the `legacy-archive` Release; all 26 legacy folders are also in the offline backup.

### 9.1 This repo

| Item                                                                                             | Why it goes                                                                                    | When          |
|--------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------|---------------|
| `root/packages/{ee-base,mpi,terminology}/*.zip` (9 zip files, about 70 MB)                       | Manual copies of old builds; covered by the offline backup                                     | After Phase 0 |
| `root/packages/{ee-base,mpi,terminology}/package.json`, `package-lock.json`, `package-list.json` | Hand-maintained and outdated; replaced by `publications/<code>/package-list.json`              | After Phase 0 |
| `root/packages/ee-base/ballot-2023-may/`, `root/packages/mpi/STU1/`                              | Copies of server folders; covered by the offline backup                                        | After Phase 0 |
| `root/packages/mpi/ballot-2023-may/` (1138 files)                                                | Already deleted on the server and no longer served; kept only in git history                   | After Phase 0 |
| `root/packages/README.md`                                                                        | Manual packaging instructions; replaced by `PUBLISHING.md`                                     | After Phase 0 |
| `root/packages/package-feeds.json`                                                               | Copy of the fhir.ee entry in FHIR/ig-registry; not used by anything                            | After Phase 0 |
| `root/packages/index.html`                                                                       | Duplicate of the home page                                                                     | After Phase 0 |
| `root/package-list.json`                                                                         | Non-standard map of package ids to folders; FHIR tools do not read it                          | After Phase 0 |
| `build.md`                                                                                       | Describes `build.fhir.ee` (does not exist) and the old URL layout; replaced by `PUBLISHING.md` | After Phase 0 |
| `README.md`                                                                                      | Rewrite: short description of the repo with a link to `PUBLISHING.md`                          | After Phase 0 |

To review rather than remove:

| Item                                                                    | Question                                                                                                                              |
|-------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------|
| `root/history.html`                                                     | Placeholder page (title "TBD"): fill in or remove?                                                                                    |
| `locations/redirects.conf`                                              | Redirects `/StructureDefinition/...` to `/ImplementationGuide/ee-base/...`. Point them to `/base/...` after the switch, or drop them? |
| `locations/code-systems.conf`, `naming-systems.conf`, `value-sets.conf` | Terminology URL redirects; still needed?                                                                                              |

### 9.2 Server (hl7ee)

| Item                                                               | Why it goes                                                                              | When                                                           |
|--------------------------------------------------------------------|------------------------------------------------------------------------------------------|----------------------------------------------------------------|
| `/opt/fhir/update_root_folder.sh`                                  | Obsolete and dangerous (`git pull` on a dirty tree, then deletes and copies)             | Phase 0                                                        |
| `/var/www/html/fhir/` (about 1.4 GB)                               | Copy target of `update_root_folder.sh`; nginx does not serve it                          | Phase 0                                                        |
| Per-IG `location` blocks in nginx `fhir.conf`                      | Replaced by the generic rules                                                            | After the switch                                               |
| `/opt/fhir/fhir.ee/` (git checkout plus untracked published sites) | Published folders move to `/srv/fhir.ee/legacy/`; the rest is replaced by `/srv/fhir.ee` | After the switch and a check that every legacy URL still works |

### 9.3 IG repositories

| Item                                                                                                  | Why it goes                                                     | When                                  |
|-------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------|---------------------------------------|
| `-publish https://fhir.ee/...` in `TEHIK-EE/ig-ee-mpi` `main.yml` and `HL7EE/ig-ee-base` `master.yml` | CI must not build release output                                | Before the next MPI / ee-base release |
| `_publish.sh` in `ig-ee-mpi` and `ig-ee-base`                                                         | Manual publishing script; replaced by `publish.yml`             | Same                                  |
| `.github/ghbuild.yml` in `TEHIK-EE/ig-ee-spd`                                                         | Inactive (not in `.github/workflows/`); SPD uses build.fhir.org | Before the SPD release                |

### 9.4 GitHub

| Item                | Question                                                                                                                |
|---------------------|-------------------------------------------------------------------------------------------------------------------------|
| `HL7EE/ig-ee-mpi`   | Already archived; superseded by `TEHIK-EE/ig-ee-mpi`. Keep archived or delete?                                          |
| `HL7EE/ig-registry` | Fork of FHIR/ig-registry used once to register the feed (last change 2023). Delete; fork again when a change is needed. |

## 10. Decisions

| Date       | Decision                                                                                                                            |
|------------|-------------------------------------------------------------------------------------------------------------------------------------|
| 2026-12-04 | Server deployment is pull-based, with the sync in a Docker container (Docker installed on hl7ee for it); no SSH deploy from GitHub. |
| 2026-12-04 | No approval step: the publisher team starting the publish run is the publication decision.                                          |
| 2026-12-04 | Terminology is deprecated and frozen; ee-base stays publishable.                                                                    |
| 2026-12-04 | GitHub keeps only the latest legacy release of each IG (`legacy-archive`).                                                          |
| 2026-12-04 | Older legacy versions stay online, served from a frozen folder on the server (`/srv/fhir.ee/legacy/`).                              |

## 11. Open questions

- **Repository home**: keep the publish workflow and Release assets in `HL7EE/fhir.ee` (TEHIK maintainers need
  write access), or use a new TEHIK-EE repo with fhir.ee kept for the website only?
- **Publisher team**: who gets write access to the repo, and with it the right to publish?

