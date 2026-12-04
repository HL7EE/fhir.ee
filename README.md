# fhir.ee

Publishes FHIR Implementation Guides (IGs) on https://fhir.ee and announces them to the FHIR package registries.
Published versions never change.

```mermaid
flowchart LR
    subgraph author["IG author"]
        A1["Prepare release"] --> A2["Tag vX.Y.Z"]
    end
    subgraph team["Publishing team"]
        P1["Dry run,<br/>review QA"] --> P2["Publish"]
    end
    subgraph auto["Automatic"]
        S["Online on fhir.ee<br/>~5 min"] --> R["In registries<br/>~1–6 h"]
    end
    A2 --> P1
    P2 --> S
```

## IGs

| IG                         | Package               | Published                                                                                                       | Registries                                                                                                                               | Source                                                                | CI build                                                        |
|----------------------------|-----------------------|-----------------------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------------|-----------------------------------------------------------------|
| Estonian Base              | `ee.fhir.base`        | [fhir.ee/base](https://fhir.ee/base/) ([versions](https://fhir.ee/base/package-list.json))                      | [packages2](https://packages2.fhir.org/packages/ee.fhir.base) · [Simplifier](https://simplifier.net/packages/ee.fhir.base)               | [HL7EE/ig-ee-base](https://github.com/HL7EE/ig-ee-base)               | [ig.hl7.fhir.ee](https://ig.hl7.fhir.ee/ig-ee-base/)            |
| Master Patient Index       | `ee.fhir.mpi`         | [fhir.ee/mpi](https://fhir.ee/mpi/) ([versions](https://fhir.ee/mpi/package-list.json))                         | [packages2](https://packages2.fhir.org/packages/ee.fhir.mpi) · [Simplifier](https://simplifier.net/packages/ee.fhir.mpi)                 | [TEHIK-EE/ig-ee-mpi](https://github.com/TEHIK-EE/ig-ee-mpi)           | [github.tehik.ee](https://github.tehik.ee/ig-ee-mpi/)           |
| Service Provider Directory | `ee.fhir.spd`         | [fhir.ee/spd](https://fhir.ee/spd/) ([versions](https://fhir.ee/spd/package-list.json))                         | [packages2](https://packages2.fhir.org/packages/ee.fhir.spd) · [Simplifier](https://simplifier.net/packages/ee.fhir.spd)                 | [TEHIK-EE/ig-ee-spd](https://github.com/TEHIK-EE/ig-ee-spd)           | [build.fhir.org](https://build.fhir.org/ig/TEHIK-EE/ig-ee-spd/) |
| Terminology (frozen)       | `ee.fhir.terminology` | [fhir.ee/terminology](https://fhir.ee/terminology/) ([versions](https://fhir.ee/terminology/package-list.json)) | [packages2](https://packages2.fhir.org/packages/ee.fhir.terminology) · [Simplifier](https://simplifier.net/packages/ee.fhir.terminology) | [HL7EE/ig-ee-terminology](https://github.com/HL7EE/ig-ee-terminology) | –                                                               |

The list is `igs.yaml`. All packages are in the [feed](https://fhir.ee/packages/package-feed.xml).

## IG author

1. Set the version in `sushi-config.yaml` and `publication-request.json`.
2. Pin all dependencies to fixed versions.
3. Fix QA errors in the CI build; explain any that remain.
4. Tag `vX.Y.Z` on the default branch and ask the publishing team to publish.

## Publishing team

1. Run Actions → `publish` with the IG code and tag (dry run).
2. Review QA and decide. When unsure, send it back to the author.
3. Run again with dry run off. If QA errors were accepted, note why in the Release.

New IGs are added to `igs.yaml`; their version history in `publications/<code>/` is created by the first publication.

## When it can be used

- **~5 min**: pages and package at `https://fhir.ee/<code>/X.Y.Z/`.
- **~1 h**: on packages2.fhir.org; other IGs can depend on it (`ee.fhir.<code>: X.Y.Z`).
- **~6 h**: on Simplifier.

Canonical URLs never change and can be referenced at any time. Before publication, use the CI build only as `current`
during development.

## Rules

- A published version is never changed; fixes are new versions.
- Nothing is edited on the server; everything goes through this repository ([server/README.md](server/README.md)).
