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
- **The server pulls** (Docker) and holds no credentials. No SSH deploy from GitHub.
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

| Area | Today |
|---|---|
| Publishing | Built manually with `-publish https://fhir.ee/packages/<ig>/<v>/site`, copied to the server by hand, and a feed item added by hand. |
| Server content | Published versions exist **only on the server** (untracked in git). The server checkout is 8 commits behind origin, with 1142 deleted files. |
| `update_root_folder.sh` | Obsolete (copies to a folder nginx does not serve) and dangerous (`git pull` on a dirty tree). |
| Canonical URLs | `https://fhir.ee/mpi`, `https://fhir.ee/base` and any unknown path return the home page with HTTP 200 (the `try_files ... /index.html` fallback). |
| `package-list.json` | ee-base and terminology lists are outdated; MPI has none (404). |
| Feed | Hand-written, with invalid RFC 822 dates; terminology 0.2.1 is missing. |
| Package `url` | 8 of 24 published packages carry a local build path (`file:///...`) as their `url`, because they were built without `-publish`. |
| nginx "current" pointers | Stale (ee-base → 1.2.0, mpi → 1.2.0, terminology → 0.2.2). |
| MPI CI | `main.yml` builds with the release `-publish` URL on every push, so CI output claims to be a release. |
| SPD | CI on build.fhir.org (0 errors). Depends on `hl7.fhir.uv.extensions: current`, which must be pinned before release. |

## 4. Now vs proposed

**In short:** today a new version reaches fhir.ee through manual steps on the server. In the proposal, the IG team
marks a version as ready, the publisher team starts the publication with a few clicks, and everything else happens
automatically and the same way every time.

| | Now | Proposed |
|---|---|---|
| **How a version gets published** | A person builds it and copies files to the server by hand | The IG team marks the version as ready; the publisher team starts the publication |
| **Who decides** | Whoever has server access | The publisher team: only they can start a publication |
| **Which IGs can be published** | No clear rule | Only IGs on an agreed list (MPI first, then SPD; ee-base for its next version) |
| **Quality check before publishing** | None | Automatic: the version must have no errors and must not depend on unfinished versions of other guides |
| **Mistakes, e.g. a wrong or repeated version number** | Possible, and can overwrite what users already downloaded | Blocked automatically; a published version can never change |
| **Knowing what was published** | Hard to tell which source a version came from | Every version links to its exact source and build |
| **Backup** | Published guides exist only on one server | Every published version is stored on GitHub; the server can be restored from it |
| **Effort per release** | Several manual steps on the server | A few clicks; no server work |
| **Web address of a guide** | Several different addresses, some outdated | One address per guide, e.g. `https://fhir.ee/mpi`, always showing the latest version; older versions at `https://fhir.ee/mpi/1.5.0/` |
| **Broken links** | Unknown pages silently show the fhir.ee home page | Unknown pages show "not found" |
| **Visibility to the FHIR community** (FHIR package registries, Simplifier) | Works, but the list of versions is edited by hand and partly wrong | The same channels, with an automatically correct list |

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

| Component | Location | Role |
|---|---|---|
| IG repo | `TEHIK-EE/ig-ee-*` (or `HL7EE/*`) | Source, CI build, `publication-request.json`, release tags `vX.Y.Z`. |
| `igs.yaml` | this repo | Allowlist of publishable IGs and their fixed identity and build settings. |
| `publish.yml` | this repo, GitHub Actions | Started by the publisher team. Builds from a tag, runs gates, creates the Release asset and commits metadata using the built-in `GITHUB_TOKEN` (no special user). |
| Release assets | this repo, GitHub Releases | Immutable full site per version, e.g. Release `mpi-1.6.0` with asset `mpi-1.6.0.tgz`. Sites published before the pipeline are assets of one Release, `legacy-archive`. |
| `publications/<code>/sites.txt` | this repo | One line per site folder: `<name> <sha256> <asset URL>`. The server sync restores exactly these folders and verifies the checksums. |
| `publications/<code>/package-list.json` | this repo | Version history per IG (source of truth). |
| `root/packages/package-feed.xml` | this repo | Generated by `tools/gen_feed.py` from all `package-list.json` files; CI (`check.yml`) fails if it is out of date. |
| `fhir-ee-sync` | hl7ee, Docker | Pulls git and Release assets into `/srv/fhir.ee`. |
| nginx | hl7ee host | Generic config, written once; no reload needed per publication. |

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
7. **IG Publisher `qa.json` reports 0 errors.**

There is no separate approval step: starting the run is the publication decision. Only people with write access
to this repo (the publisher team) can start it. The optional `dry-run` input runs the build and all gates without
publishing anything.

Each Release records the IG commit SHA and the IG Publisher version, so builds are traceable even if a tag is moved.

### 5.6 Server (pull model, Docker)

`fhir-ee-sync` is a small container (alpine + git + curl + jq) run with docker compose, as a non-root user,
with `restart: unless-stopped`. Every few minutes it:

1. `git pull`s this repo (public, so it needs no credentials).
2. For every line in `publications/*/sites.txt` whose folder is missing locally, downloads the asset and checks its sha256 against git.
3. Extracts it to `/srv/fhir.ee/<code>/<version>.tmp`, then renames it atomically to `/srv/fhir.ee/<code>/<version>`.
4. Points the `/srv/fhir.ee/<code>/current` symlink at the highest published version.
5. Copies the site root, the `package-list.json` files and **finally** `package-feed.xml`. The feed is copied last so it never
   advertises a package that is not yet downloadable.

Host nginx stays in place (it also serves `hl7.conf`, `enhis-proxy.conf` and certbot), with generic rules:

| URL | Served from |
|---|---|
| `/<code>/<version>/…` | `/srv/fhir.ee/<code>/<version>/` |
| `/<code>/…` (canonical root) | `/srv/fhir.ee/<code>/current/` |
| `/<code>/package-list.json` | `/srv/fhir.ee/<code>/package-list.json` |
| `/packages/package-feed.xml` | generated feed |
| `/CodeSystem`, `/ValueSet`, `locations/*.conf` | unchanged |
| Legacy `/packages/<ig>/<v>/site`, `/ig/<ig>/<v>/site` | static aliases (frozen) |
| Unknown paths | **real 404** (no `/index.html` fallback) |

### 5.7 Legacy content

- **Terminology** (`ee.fhir.terminology`): **deprecated and frozen**. No new versions. Existing URLs and feed items stay,
  because the registries already reference them.
- **MPI 1.1.0–1.5.0** and **ee-base 1.1.0–2.0.0**: imported once as Release assets (also served at `/mpi/<v>/` and
  `/base/<v>/`). The old `/packages/<ig>/<v>/site` and `/ig/<ig>/<v>/site` URLs stay, because they are baked into
  the published packages. New versions of both are published through the new process.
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
        build --> gates{"Gates:<br/>allowlist, versions match,<br/>not yet published,<br/>no current deps, 0 QA errors"}
        gates -->|fail| stop["Run stops"]
        gates -->|pass| release["GitHub Release code-X.Y.Z<br/>code-X.Y.Z.tgz"]
        release --> meta["Commit package-list.json, sites.txt<br/>+ regenerated package-feed.xml"]
    end

    subgraph SRV["hl7ee server"]
        sync["fhir-ee-sync (Docker)<br/>git pull + download assets"] --> files["/srv/fhir.ee/code/version<br/>current symlink, feed last"]
        files --> nginx["nginx<br/>https://fhir.ee/code/..."]
    end

    subgraph REG["FHIR registries"]
        p2["packages2.fhir.org<br/>crawls feed"] --> simp["Simplifier / packages.fhir.org<br/>syncs later"]
    end

    tag -.->|"publisher starts run"| dispatch
    meta -.->|poll| sync
    release -.->|download| sync
    nginx -.->|package-feed.xml| p2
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
4. Check that the CI build is green with **0 errors** in QA (GitHub Pages or build.fhir.org).
5. Merge to the default branch.
6. Tag the merge commit `vX.Y.Z` and push the tag (optionally create a GitHub Release for it).
7. Ask the publisher team to publish `<code>` at `vX.Y.Z`.

### 7.3 Each release: publisher team (in this repo)

1. Open **Actions → publish → Run workflow** with `ig=<code>` and `ref=vX.Y.Z`.
   Set `patch-old-line` only for a fix on an older version line. Set `dry-run` to check a release without publishing it.
2. Wait for the build and gates. If a gate fails, nothing is published: send the log to the IG team and stop.
3. When all gates pass, the workflow creates the Release `<code>-X.Y.Z` and commits `package-list.json`, `sites.txt` and the feed.
4. Within a few minutes the server sync publishes it. Check:
   - `https://fhir.ee/<code>/X.Y.Z/` opens the IG,
   - `https://fhir.ee/<code>/X.Y.Z/package.tgz` downloads,
   - `https://fhir.ee/<code>/` shows the new version (unless it is a `patch-old-line` release),
   - `https://fhir.ee/packages/package-feed.xml` contains `ee.fhir.<code>#X.Y.Z`.
5. Within hours, check `https://packages2.fhir.org/packages/ee.fhir.<code>`; Simplifier follows later.

### 7.4 Rules

- Never change or delete a published version. Publish a new version instead.
- Never edit files on the server. Change this repo and let the sync apply it.
- Never move a tag that has been published.

## 8. Rollout

| Phase | Work |
|---|---|
| 0. Safety | `tools/migration/archive-legacy.sh` packs all 26 published folders on the server (read-only) into assets of the Release `legacy-archive` and writes `publications/<code>/sites.txt`. Remove `update_root_folder.sh`. |
| 1. Foundation | **Done in this repo:** `igs.yaml`; `publications/{mpi,base,terminology}/package-list.json` imported from the server; `tools/gen_feed.py` (feed identical to the live one, plus the missing terminology 0.2.1); `check.yml`. **Next:** generic nginx config, `fhir-ee-sync` container. Run alongside the current setup, then switch nginx over. |
| 2. MPI pilot | Add `publish.yml` and publish the next MPI release with it. Change MPI `main.yml` to a plain CI build (drop `-publish`, or use smart-base `ghbuild`). |
| 3. SPD | Pin `hl7.fhir.uv.extensions`, add `publication-request.json`, tag `v1.0.0`, publish. |
| 3b. ee-base | Next ee-base version: same CI change as MPI (`master.yml` also builds with the release `-publish` URL), add `publication-request.json`, tag, publish. |
| 4. Optional | Auto-trigger from IG GitHub Releases (needs a GitHub App token for cross-repo dispatch). Scheduled report of IGs whose `main` version is ahead of the latest published one. Redirects for canonical resource URLs (`/mpi/StructureDefinition/x` → `StructureDefinition-x.html`). |

## 9. Open questions

- **Repository home**: keep the publish workflow and Release assets in `HL7EE/fhir.ee` (TEHIK maintainers need
  write access), or use a new TEHIK-EE repo with fhir.ee kept for the website only?
- **Publisher team**: who gets write access to the repo, and with it the right to publish?
