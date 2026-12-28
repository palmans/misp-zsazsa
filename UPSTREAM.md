# Upstream sources

These folders are copies of their upstream repositories, written by
`scripts/update-upstream.sh`, with the patches in `deploy/patches/<folder>/`
applied. Changes made in them are lost on the next update: deployment-specific
changes belong in `deploy/`.

Releases only: the newest version tag of misp-scraper and zsazsa, and for
misp-docker a new MISP version, with its images pinned to the commit
(`scripts/init.sh`). A folder never goes back to an older release.

| Folder | Repository | Commit | Date | Release |
|---|---|---|---|---|
| `misp-docker/` | https://github.com/MISP/misp-docker | `666eac10a727` | 2026-12-25 | MISP v3.0.2, modules v3.1.10, images :666eac1 |
| `misp-scraper/` | https://github.com/cudeso/misp-scraper | `4919f4dc6d37` | 2026-11-30 | after v1.0.0, no release |
| `zsazsa/` | https://github.com/zsazsa-project/zsazsa | `f005af193d5e` | 2026-12-04 | after v1.0.11, no release |

