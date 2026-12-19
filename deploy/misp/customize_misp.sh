#!/bin/bash
# Runs in misp-core at the end of every start, before PHP-FPM starts.
# Mounted as /custom/files/customize_misp.sh by deploy/misp-docker.override.yml.
# Settings here are re-applied on every start; keep them idempotent.
set -euo pipefail

CAKE=/var/www/MISP/app/Console/cake
# misp-core runs as www-data itself since misp-docker 3e62d8a (2026-12); the
# images before it ran this as root, which has to switch to www-data.
if [[ $(id -u) == 0 ]]; then
    CAKE="sudo -u www-data $CAKE"
fi

# TLS terminates at the reverse proxy: without this MISP considers the
# connection insecure (security audit), and does not mark session cookies Secure.
$CAKE Admin setSetting -q Security.force_https true

# Sign outgoing mail with MISP's own GPG key (security audit). misp-docker
# generates the key on the first start.
$CAKE Admin setSetting -q GnuPG.sign true

# New events: your organisation only, as zsazsa and misp-scraper use. misp-docker
# defaults to "this community". Change it here; a change in the UI is undone on restart.
$CAKE Admin setSetting -q MISP.default_event_distribution 0

# PHP session hardening from MISP's security audit. The container is recreated
# from the image on updates, so php.ini is edited on every start.
set_php() {
    local ini=$1 key=$2 value=$3
    if grep -qE "^;?\s*${key//./\\.}\s*=" "$ini"; then
        sed -i -E "s/^;?\s*${key//./\\.}\s*=.*/$key = $value/" "$ini"
    else
        echo "$key = $value" >> "$ini"
    fi
}
# The CLI gets the same values, so cake's security audit agrees with the web server.
for ini in /etc/php/*/fpm/php.ini /etc/php/*/cli/php.ini; do
    set_php "$ini" session.use_strict_mode 1
    set_php "$ini" session.sid_bits_per_character 5
done

# AlienVault OTX enrichment through misp-modules, when deploy/settings.env has
# a key (OTX_API_KEY). Not fatal: MISP lists the settings of a module only when
# misp-modules answers, and MISP starts either way.
if [[ -n "${OTX_API_KEY:-}" ]]; then
    if $CAKE Admin setSetting -q Plugin.Enrichment_services_enable true &&
        $CAKE Admin setSetting -q Plugin.Enrichment_otx_apikey "$OTX_API_KEY" &&
        $CAKE Admin setSetting -q Plugin.Enrichment_otx_enabled true; then
        echo "customize_misp.sh | OTX enrichment enabled"
    else
        echo "customize_misp.sh | OTX enrichment NOT enabled: set it under Server Settings > Plugin > Enrichment"
    fi
fi

echo "customize_misp.sh | force_https, mail signing, default distribution and PHP session hardening applied"
