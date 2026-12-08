#!/usr/bin/env bash
# Replaces misp-docker/, misp-scraper/ and zsazsa/ with the latest upstream
# release, keeps this deployment's runtime files and data in them, and records
# the commits in UPSTREAM.md. Review the changes (git diff) before you rebuild.
#
# A release of misp-scraper and zsazsa is their newest version tag (vX.Y.Z).
# misp-docker has none: a new MISP or misp-modules version (CORE_TAG,
# MODULES_TAG in template.env) counts as one, at the newest commit of it that
# misp-docker built images for; init.sh pins the images to that commit. A
# folder never goes back: one newer than the newest release stays as it is.
#
#   bash scripts/update-upstream.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# folder|repository|branch|release (tag or misp)|paths kept (relative to the folder)
COMPONENTS=(
    "misp-docker|https://github.com/MISP/misp-docker.git|master|misp|.env ssl configs files gnupg logs custom env.hcl docker-compose.override.yml exim-macros"
    "misp-scraper|https://github.com/cudeso/misp-scraper.git|main|tag|scraper.py docker/.env docker/config"
    "zsazsa|https://github.com/zsazsa-project/zsazsa.git|main|tag|docker/.env docker/volumes"
)

command -v git > /dev/null || { echo "git is required." >&2; exit 1; }
command -v curl > /dev/null || { echo "curl is required." >&2; exit 1; }

# The commit of a folder in UPSTREAM.md, as written by the previous update.
vendored() {
    awk -F'|' -v dir="\`$1/\`" '{ f = $2; gsub(/ /, "", f) } f == dir { gsub(/[` ]/, "", $4); print $4 }' \
        "$ROOT/UPSTREAM.md" 2> /dev/null
}

# Whether misp-docker's registry has image $1 (misp-core, ...) with tag $2.
image_exists() {
    local token
    token=$(curl -fsS "https://ghcr.io/token?scope=repository:misp/misp-docker/$1:pull" |
        sed -E 's/.*"token":"([^"]+)".*/\1/') || return 1
    curl -fsS -o /dev/null -H "Authorization: Bearer $token" \
        -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
        "https://ghcr.io/v2/misp/misp-docker/$1/manifests/$2" 2> /dev/null
}

has_images() {
    image_exists misp-core "${1:0:7}" && image_exists misp-modules "${1:0:7}" && image_exists misp-nginx "${1:0:7}"
}

# CORE_TAG and MODULES_TAG of misp-docker commit $2 in clone $1.
misp_versions() {
    git -C "$1" show "$2:template.env" | grep -E '^(CORE|MODULES)_TAG=' | tr '\n' ' '
}

# The commit to take, of clone $1 with the commit of UPSTREAM.md $2 (or none);
# messages on stderr.
pick_misp() {
    local clone=$1 current=$2 want c n=0
    want=$(misp_versions "$clone" HEAD)
    if [[ -n "$current" && "$(misp_versions "$clone" "$current" 2> /dev/null)" == "$want" ]] && has_images "$current"; then
        echo "    no new MISP version (${want% })" >&2
        echo "$current"
        return
    fi
    # Its master, newest first, as long as it has this version.
    for c in $(git -C "$clone" rev-list --first-parent HEAD); do
        [[ "$(misp_versions "$clone" "$c")" == "$want" ]] && (( n++ < 50 )) || break
        if has_images "$c"; then
            echo "    ${want% }: commit ${c:0:7} has images" >&2
            echo "$c"
            return
        fi
    done
    [[ -n "$current" ]] || { echo "    ${want% }: no commit with images" >&2; return 1; }
    echo "    ${want% }: no commit with images yet, kept ${current:0:12}" >&2
    echo "$current"
}

pick_tag() {
    local clone=$1 current=$2 tag target
    tag=$(git -C "$clone" tag --list 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1)
    [[ -n "$tag" ]] || { echo "    no release tag" >&2; return 1; }
    target=$(git -C "$clone" rev-parse "$tag^{commit}")
    if [[ -n "$current" && "$current" != "$target" ]] && ! git -C "$clone" merge-base --is-ancestor "$current" "$target"; then
        echo "    newest release $tag is older than ${current:0:12}: kept until a newer release" >&2
        echo "$current"
        return
    fi
    echo "    release $tag" >&2
    echo "$target"
}

# What UPSTREAM.md says about commit $3 of clone $2, in folder $1.
release_of() {
    local dir=$1 clone=$2 sha=$3 tag
    if [[ "$dir" == misp-docker ]]; then
        echo "MISP $(misp_versions "$clone" "$sha" | sed -E 's/CORE_TAG=([^ ]+) MODULES_TAG=([^ ]+) /\1, modules \2/'), images :${sha:0:7}"
    elif tag=$(git -C "$clone" describe --tags --exact-match "$sha" 2> /dev/null); then
        echo "$tag"
    else
        echo "after $(git -C "$clone" describe --tags --abbrev=0 "$sha" 2> /dev/null || echo "?"), no release"
    fi
}

WORK="$(mktemp -d)"
# On the same filesystem as the folders, so moving data out and back is instant.
STASH="$ROOT/.upstream-stash"
trap 'rm -rf "$WORK"; [[ -d "$STASH" ]] && echo "Interrupted: kept files are in $STASH" >&2' EXIT
[[ -e "$STASH" ]] && { echo "$STASH exists: a previous update was interrupted. Restore its files first." >&2; exit 1; }

ROWS=""
FAILED=()
for component in "${COMPONENTS[@]}"; do
    IFS='|' read -r dir repo branch release keep <<< "$component"
    echo "==> $dir"
    # Without file contents: they come with the checkout of the commit taken.
    git clone -q --filter=blob:none --no-checkout --branch "$branch" "$repo" "$WORK/$dir"
    current="$(vendored "$dir")"
    if [[ -n "$current" ]]; then
        current="$(git -C "$WORK/$dir" rev-parse -q --verify "$current^{commit}" || true)"
    fi
    sha="$("pick_$release" "$WORK/$dir" "$current")" || { echo "No commit to take for $dir." >&2; exit 1; }
    git -C "$WORK/$dir" -c advice.detachedHead=false checkout -q "$sha"
    date="$(git -C "$WORK/$dir" log -1 --format=%cs)"

    mkdir -p "$STASH/$dir"
    for path in $keep; do
        if [[ -e "$ROOT/$dir/$path" ]]; then
            mkdir -p "$(dirname "$STASH/$dir/$path")"
            mv "$ROOT/$dir/$path" "$STASH/$dir/$path"
        fi
    done

    rm -rf "${ROOT:?}/$dir"
    mkdir -p "$ROOT/$dir"
    git -C "$WORK/$dir" -c core.autocrlf=false archive --format=tar "$sha" | tar -x -C "$ROOT/$dir"

    # Fixes of this deployment that upstream does not have (yet).
    for patch in "$ROOT/deploy/patches/$dir"/*.patch; do
        [[ -e "$patch" ]] || continue
        if git -C "$ROOT" apply --directory="$dir" "$patch"; then
            echo "    patched: ${patch#"$ROOT/"}"
        else
            FAILED+=("${patch#"$ROOT/"}")
        fi
    done

    for path in $keep; do
        if [[ -e "$STASH/$dir/$path" ]]; then
            mkdir -p "$(dirname "$ROOT/$dir/$path")"
            rm -rf "${ROOT:?}/$dir/$path"
            mv "$STASH/$dir/$path" "$ROOT/$dir/$path"
        fi
    done
    rm -rf "${STASH:?}/$dir"

    ROWS+="| \`$dir/\` | ${repo%.git} | \`${sha:0:12}\` | $date | $(release_of "$dir" "$WORK/$dir" "$sha") |"$'\n'
    echo "    ${sha:0:12} ($date)"
done
rmdir "$STASH"

cat > "$ROOT/UPSTREAM.md" << EOF
# Upstream sources

These folders are copies of their upstream repositories, written by
\`scripts/update-upstream.sh\`, with the patches in \`deploy/patches/<folder>/\`
applied. Changes made in them are lost on the next update: deployment-specific
changes belong in \`deploy/\`.

Releases only: the newest version tag of misp-scraper and zsazsa, and for
misp-docker a new MISP version, with its images pinned to the commit
(\`scripts/init.sh\`). A folder never goes back to an older release.

| Folder | Repository | Commit | Date | Release |
|---|---|---|---|---|
$ROWS
EOF

# For the GitHub workflow: the patches that did not apply, one per line.
if [[ -n "${UPSTREAM_FAILED_PATCHES:-}" ]]; then
    : > "$UPSTREAM_FAILED_PATCHES"
    if (( ${#FAILED[@]} )); then
        printf '%s\n' "${FAILED[@]}" > "$UPSTREAM_FAILED_PATCHES"
    fi
fi

if (( ${#FAILED[@]} )); then
    echo
    echo "These patches did not apply; upstream changed the code or fixed it itself:" >&2
    printf '  %s\n' "${FAILED[@]}" >&2
    echo "Check upstream, then update or remove the patch." >&2
fi

cat << 'EOF'

Updated. Next:
  git diff --stat                     # review what changed upstream
  bash scripts/init.sh                # applies new image tags to misp-docker/.env
  cd misp-docker && docker compose pull && docker compose up -d
  cd ../zsazsa/docker && docker compose build --pull && docker compose up -d
Then read the "Upgrading" notes in zsazsa/CHANGELOG.md, take changed prompts with
  bash scripts/sync-prompts.sh [--apply <prompt.md> ...]
and run any new migration zsazsa lists under Settings > System.
Commit the result, so the repository matches what runs.
EOF
