#!/usr/bin/env python3
"""Publication gates and bookkeeping for .github/workflows/publish.yml.

  publish.py check   before the build: the IG is listed, the ref, versions, identity, dependencies
  publish.py verify  after the build: the built package's id, version and url; reports QA counts
                     (QA errors do not fail the run: the publisher reviews them before publishing)
  publish.py record  after the GitHub Release: package-list.json, sites.txt (then run gen_feed.py)

YAML inputs (igs.yaml, sushi-config.yaml) are passed as JSON (converted with yq in the workflow),
so this script needs only the Python standard library. Every failed gate is printed and the
script exits with status 1. Values for later steps are written to $GITHUB_OUTPUT.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tarfile
from datetime import datetime, timezone

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SEMVER = re.compile(r"^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$")
SITES_HEADER = "# <name> <sha256> <url> - published site folders, restored to /srv/fhir.ee/sites/{code}/<name>/\n"


def fail(errors):
    for e in errors:
        print(f"::error::{e}")
    sys.exit(1)


def output(**values):
    path = os.environ.get("GITHUB_OUTPUT")
    for k, v in values.items():
        print(f"{k}={v}")
        if path:
            with open(path, "a", encoding="utf-8") as f:
                f.write(f"{k}={v}\n")


def semver_key(v):
    m = SEMVER.match(v)
    if not m:
        return None
    major, minor, patch, pre = m.groups()
    # a pre-release sorts before the release
    return (int(major), int(minor), int(patch), 0 if pre else 1, pre or "")


def load_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def git(ig_dir, *args):
    return subprocess.run(["git", "-C", ig_dir, *args], capture_output=True, text=True)


def publications(code):
    """package-list.json (None if missing) and the site lines of sites.txt of one IG."""
    pl_path = os.path.join(REPO, "publications", code, "package-list.json")
    sites_path = os.path.join(REPO, "publications", code, "sites.txt")
    pl = load_json(pl_path) if os.path.exists(pl_path) else None
    site_lines = []
    if os.path.exists(sites_path):
        with open(sites_path, encoding="utf-8") as f:
            site_lines = [l for l in f if l.strip() and not l.startswith("#")]
    return pl_path, pl, sites_path, site_lines


def releases(pl):
    """The published entries of a package-list.json (everything but the CI build)."""
    return [e for e in (pl or {}).get("list", []) if e.get("status") != "ci-build" and e["version"] != "current"]


def dependency_errors(sushi):
    errors = []
    for dep, value in (sushi.get("dependencies") or {}).items():
        version = value.get("version") if isinstance(value, dict) else value
        version = str(version).strip()
        if version in ("current", "dev") or version.startswith("current$") or not version:
            errors.append(f"dependency {dep}: '{version}' is not a fixed version")
    return errors


# ---------------------------------------------------------------------------
def cmd_check(a):
    errors, notes = [], []
    igs = load_json(a.igs)
    if a.ig not in igs:
        fail([f"IG '{a.ig}' is not listed in igs.yaml (listed: {', '.join(sorted(igs))})"])
    cfg = igs[a.ig]
    sushi = load_json(a.sushi)
    pubreq_path = os.path.join(a.ig_dir, "publication-request.json")
    if not os.path.exists(pubreq_path):
        fail([f"{cfg['repo']} has no publication-request.json at {a.ref}"])
    pubreq = load_json(pubreq_path)

    # 1. ref: a tag whose commit is on the default branch (a branch is allowed for a dry run)
    def release_only(msg):
        if a.dry_run:
            notes.append(msg + "; allowed for a dry run only")
        else:
            errors.append(msg)

    sha = git(a.ig_dir, "rev-parse", "HEAD").stdout.strip()
    is_tag = git(a.ig_dir, "rev-parse", "-q", "--verify", f"refs/tags/{a.ref}").returncode == 0
    if not is_tag:
        release_only(f"'{a.ref}' is not a tag in {cfg['repo']}")
    if git(a.ig_dir, "merge-base", "--is-ancestor", sha, f"origin/{a.default_branch}").returncode != 0:
        release_only(f"commit {sha[:12]} is not on the default branch '{a.default_branch}' of {cfg['repo']}")

    # 2. versions agree
    version = str(sushi.get("version", "")).strip()
    key = semver_key(version)
    if not key:
        errors.append(f"sushi-config.yaml version '{version}' is not X.Y.Z")
    if str(pubreq.get("version", "")) != version:
        errors.append(f"publication-request.json version '{pubreq.get('version')}' != sushi-config.yaml version '{version}'")
    if is_tag and a.ref != f"v{version}":
        errors.append(f"tag '{a.ref}' does not match sushi-config.yaml version (expected v{version})")

    # 3. identity matches igs.yaml
    path = f"{cfg['canonical']}/{version}"
    for label, got, want in [
        ("sushi-config.yaml id", sushi.get("packageId") or sushi.get("id"), cfg["package-id"]),
        ("sushi-config.yaml canonical", sushi.get("canonical"), cfg["canonical"]),
        ("publication-request.json package-id", pubreq.get("package-id"), cfg["package-id"]),
        ("publication-request.json path", str(pubreq.get("path", "")).rstrip("/"), path),
    ]:
        if got != want:
            errors.append(f"{label} is '{got}', expected '{want}'")
    for field in ("status", "sequence", "desc"):
        if not pubreq.get(field):
            errors.append(f"publication-request.json is missing '{field}'")

    # 4. not published yet; 5. newer than the latest release unless patching an older line
    _, pl, _, site_lines = publications(a.ig)
    versions = [e["version"] for e in releases(pl)]
    if version in versions or version in (l.split()[0] for l in site_lines):
        errors.append(f"{cfg['package-id']}#{version} is already published; a published version never changes")
    newer = [v for v in versions if key and (semver_key(v) or ()) > key]
    if newer and not a.patch_old_line:
        errors.append(f"{version} is older than published {max(newer, key=semver_key)}; set patch-old-line to publish a fix on an older line")

    # 6. dependencies
    errors += dependency_errors(sushi)

    for n in notes:
        print(f"::notice::{n}")
    if errors:
        fail(errors)
    output(version=version, package_id=cfg["package-id"], path=path, sha=sha,
           tx=cfg.get("tx", ""), tag=f"{a.ig}-{version}")
    print(f"gates passed: {cfg['package-id']}#{version} from {cfg['repo']}@{a.ref} ({sha[:12]})")


# ---------------------------------------------------------------------------
def cmd_verify(a):
    errors = []
    qa = load_json(a.qa)
    errs = int(qa.get("errs", 0) or 0)
    if errs:
        print(f"::warning::IG Publisher reports {errs} QA errors: review qa.html in the build artifact before publishing")
    with tarfile.open(a.package) as t:
        pkg = json.load(t.extractfile("package/package.json"))
    if pkg.get("name") != a.package_id:
        errors.append(f"built package name '{pkg.get('name')}' != '{a.package_id}'")
    if pkg.get("version") != a.version:
        errors.append(f"built package version '{pkg.get('version')}' != '{a.version}'")
    if str(pkg.get("url", "")).rstrip("/") != a.path:
        errors.append(f"built package url '{pkg.get('url')}' != '{a.path}' (was -publish applied?)")
    if errors:
        fail(errors)
    fhirversion = (pkg.get("fhirVersions") or [""])[0]
    output(fhirversion=fhirversion, publisher=qa.get("tool", ""), errs=qa.get("errs"),
           warnings=qa.get("warnings"), hints=qa.get("hints"))


# ---------------------------------------------------------------------------
def cmd_record(a):
    igs = load_json(a.igs)
    cfg = igs[a.ig]
    pubreq = load_json(a.pubreq)
    pl_path, pl, sites_path, site_lines = publications(a.ig)
    if pl is None:
        title = load_json(a.sushi).get("title", "")
        pl = {"package-id": cfg["package-id"], "canonical": cfg["canonical"], "title": title,
              "introduction": title, "list": []}
    entries = releases(pl)
    entry = {
        "version": a.version,
        "date": datetime.now(timezone.utc).strftime("%Y-%m-%d"),
        "desc": pubreq["desc"],
        "path": a.path,
        "status": pubreq["status"],
        "sequence": pubreq["sequence"],
        "fhirversion": a.fhirversion,
    }
    if not a.patch_old_line:
        for e in entries:
            e.pop("current", None)
        entry["current"] = True
    entries.append(entry)
    entries.sort(key=lambda e: semver_key(e["version"]) or (0,), reverse=True)
    ci = {"version": "current", "desc": "Continuous Integration Build (latest in version control)",
          "path": cfg.get("ci", ""), "status": "ci-build", "current": True}
    pl["list"] = [ci] + entries
    os.makedirs(os.path.dirname(pl_path), exist_ok=True)
    with open(pl_path, "w", encoding="utf-8") as f:
        json.dump(pl, f, indent=2, ensure_ascii=False)
        f.write("\n")

    site_lines.append(f"{a.version} {a.sha256} {a.asset_url}\n")
    with open(sites_path, "w", encoding="utf-8") as f:
        f.write(SITES_HEADER.format(code=a.ig))
        f.writelines(sorted(site_lines, key=lambda l: semver_key(l.split()[0]) or (0,)))
    print(f"recorded {cfg['package-id']}#{a.version} in {os.path.relpath(pl_path, REPO)} and {os.path.relpath(sites_path, REPO)}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    c = sub.add_parser("check")
    c.add_argument("--ig", required=True)
    c.add_argument("--igs", required=True, help="igs.yaml as JSON")
    c.add_argument("--sushi", required=True, help="sushi-config.yaml as JSON")
    c.add_argument("--ig-dir", required=True)
    c.add_argument("--ref", required=True)
    c.add_argument("--default-branch", required=True)
    c.add_argument("--dry-run", action="store_true")
    c.add_argument("--patch-old-line", action="store_true")

    v = sub.add_parser("verify")
    v.add_argument("--qa", required=True)
    v.add_argument("--package", required=True)
    v.add_argument("--package-id", required=True)
    v.add_argument("--version", required=True)
    v.add_argument("--path", required=True)

    r = sub.add_parser("record")
    r.add_argument("--ig", required=True)
    r.add_argument("--igs", required=True)
    r.add_argument("--pubreq", required=True)
    r.add_argument("--sushi", required=True, help="sushi-config.yaml as JSON (title of a new package-list.json)")
    r.add_argument("--version", required=True)
    r.add_argument("--path", required=True)
    r.add_argument("--fhirversion", required=True)
    r.add_argument("--sha256", required=True)
    r.add_argument("--asset-url", required=True)
    r.add_argument("--patch-old-line", action="store_true")

    a = ap.parse_args()
    {"check": cmd_check, "verify": cmd_verify, "record": cmd_record}[a.cmd](a)


if __name__ == "__main__":
    main()
