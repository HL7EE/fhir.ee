#!/usr/bin/env python3
"""Generate the fhir.ee FHIR package feed (RSS) from publications/*/package-list.json.

Every non-CI entry in a package-list.json becomes one feed item:
  title = <package-id>#<version>
  link  = <path>/package.tgz   (also used as the item guid, so it must never change)

Usage:
  tools/gen_feed.py            write root/packages/package-feed.xml
  tools/gen_feed.py --check    exit 1 if the feed file is not up to date
"""
import argparse
import glob
import json
import os
import sys
from datetime import datetime, timezone
from email.utils import format_datetime
from xml.sax.saxutils import escape

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FEED_PATH = os.path.join(REPO, "root", "packages", "package-feed.xml")
FEED_URL = "https://fhir.ee/packages/package-feed.xml"
FEED_TITLE = "HL7 Estonia Packages"
FEED_DESCRIPTION = "FHIR packages published on fhir.ee"
CREATOR = "HL7 Estonia"


def version_key(version):
    return tuple(int(p) if p.isdigit() else p for p in version.replace("-", ".").split("."))


def rfc822(date):
    # package-list.json holds dates as YYYY-MM-DD; publish them at 12:00 UTC.
    d = datetime.strptime(date, "%Y-%m-%d").replace(hour=12, tzinfo=timezone.utc)
    return format_datetime(d)


def load_items():
    items = []
    for path in sorted(glob.glob(os.path.join(REPO, "publications", "*", "package-list.json"))):
        with open(path, encoding="utf-8") as f:
            pl = json.load(f)
        for e in pl["list"]:
            if e.get("status") == "ci-build" or e["version"] == "current":
                continue
            for field in ("version", "path", "date", "fhirversion"):
                if not e.get(field):
                    sys.exit(f"{path}: version {e.get('version')} is missing '{field}'")
            items.append({
                "id": pl["package-id"],
                "title": pl["title"],
                "version": e["version"],
                "date": e["date"],
                "fhirversion": e["fhirversion"],
                "link": e["path"].rstrip("/") + "/package.tgz",
            })
    keys = [(i["id"], i["version"]) for i in items]
    dupes = {k for k in keys if keys.count(k) > 1}
    if dupes:
        sys.exit(f"duplicate package versions: {sorted(dupes)}")
    items.sort(key=lambda i: (i["date"], i["id"], version_key(i["version"])), reverse=True)
    return items


def render(items):
    newest = rfc822(items[0]["date"]) if items else rfc822("2024-01-01")
    out = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<rss xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/"'
        ' xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:fhir="http://hl7.org/fhir/feed" version="2.0">',
        "  <channel>",
        f"    <title>{escape(FEED_TITLE)}</title>",
        f"    <description>{escape(FEED_DESCRIPTION)}</description>",
        f"    <link>{FEED_URL}</link>",
        "    <generator>fhir.ee tools/gen_feed.py</generator>",
        f"    <lastBuildDate>{newest}</lastBuildDate>",
        f'    <atom:link href="{FEED_URL}" rel="self" type="application/rss+xml"/>',
        f"    <pubDate>{newest}</pubDate>",
        "    <language>en</language>",
        "    <ttl>600</ttl>",
    ]
    for i in items:
        link = escape(i["link"])
        out += [
            "    <item>",
            f"      <title>{escape(i['id'])}#{escape(i['version'])}</title>",
            f"      <description>{escape(i['title'])} {escape(i['version'])}</description>",
            f"      <link>{link}</link>",
            f'      <guid isPermaLink="true">{link}</guid>',
            f"      <dc:creator>{escape(CREATOR)}</dc:creator>",
            f"      <fhir:version>{escape(i['fhirversion'])}</fhir:version>",
            "      <fhir:kind>IG</fhir:kind>",
            f"      <pubDate>{rfc822(i['date'])}</pubDate>",
            "    </item>",
        ]
    out += ["  </channel>", "</rss>", ""]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="fail if the feed file is not up to date")
    ap.add_argument("--output", default=FEED_PATH)
    args = ap.parse_args()

    feed = render(load_items())
    if args.check:
        try:
            with open(args.output, encoding="utf-8") as f:
                current = f.read()
        except FileNotFoundError:
            current = None
        if current != feed:
            sys.exit(f"{args.output} is out of date; run tools/gen_feed.py")
        print("feed is up to date")
        return
    with open(args.output, "w", encoding="utf-8") as f:
        f.write(feed)
    print(f"wrote {args.output}")


if __name__ == "__main__":
    main()
