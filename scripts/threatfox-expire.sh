#!/usr/bin/env bash
# Removes the IDS flag (to_ids) from the IOCs of ThreatFox MISP feed events that
# are older than 6 months, as abuse.ch advises against false positives.
# Without --apply it only reports what it would change. Safe to run daily: it
# only touches events that still have IDS-flagged attributes.
#
#   bash scripts/threatfox-expire.sh [--apply] [--days N] [--org NAME] [--info PATTERN]
#
#   --days N          age in days after which the flag goes (default 180)
#   --org NAME        creator organisation of the events (default abuse.ch)
#   --info PATTERN    event title pattern, % as wildcard (default "ThreatFox IOCs for %")
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

APPLY=0 DAYS=180 ORG="abuse.ch" EVENT_INFO="ThreatFox IOCs for %"
USAGE="Usage: bash scripts/threatfox-expire.sh [--apply] [--days N] [--org NAME] [--info PATTERN]"
while (( $# )); do
    case "$1" in
        --apply) APPLY=1 ;;
        --days) DAYS="${2:?$USAGE}"; shift ;;
        --org) ORG="${2:?$USAGE}"; shift ;;
        --info) EVENT_INFO="${2:?$USAGE}"; shift ;;
        *) die "Unknown option $1. $USAGE" ;;
    esac
    shift
done
[[ "$DAYS" =~ ^[0-9]+$ ]] || die "--days takes a number of days."

[[ -f "$MISP_ENV" ]] || die "Run scripts/init.sh first."
command -v docker > /dev/null || die "Run this on the Docker host."

HTTPS_PORT="$(get_env "$MISP_ENV" MISP_HTTPS_PORT)"
cd "$MISP_DIR" && docker compose exec -T \
    -e MISP_URL="https://misp-nginx:${HTTPS_PORT:-8443}" \
    -e DAYS="$DAYS" -e ORG="$ORG" -e EVENT_INFO="$EVENT_INFO" -e APPLY="$APPLY" \
    misp-core python3 - < "$ROOT/deploy/misp/threatfox_expire.py"
