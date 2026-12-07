# Upstream sources

These folders are copies of their upstream repositories, written by
`scripts/update-upstream.sh`, with the patches in `deploy/patches/<folder>/`
applied. Changes made in them are lost on the next update: deployment-specific
changes belong in `deploy/`.

| Folder | Repository | Commit | Date |
|---|---|---|---|
| `misp-docker/` | https://github.com/MISP/misp-docker | `3e62d8ac429c` | 2026-12-07 |
| `misp-scraper/` | https://github.com/cudeso/misp-scraper | `4919f4dc6d37` | 2026-11-30 |
| `zsazsa/` | https://github.com/zsazsa-project/zsazsa | `f005af193d5e` | 2026-12-04 |

