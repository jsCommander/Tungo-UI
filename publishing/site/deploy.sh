#!/usr/bin/env bash
# Usage: publishing/site/deploy.sh user@host
# Requires a trusted SSH host key and write access to the existing Caddy site.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# != 1 || $1 == -* || -z $1 ]]; then
    echo "Usage: $0 user@host" >&2
    exit 2
fi
if [[ -n $(git status --porcelain -- site/) ]]; then
    echo "Commit the site changes before deploying." >&2
    exit 1
fi

# Only send the committed static site. Keep the lock until HTTPS verification ends.
git archive --format=tar HEAD:site | ssh -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o ConnectTimeout=10 "$1" '
set -eu
cd /srv/tungo-ui
exec 9>.deploy.lock
flock -n 9 || { echo "Another deployment is running." >&2; exit 1; }
test -L current
previous=$(readlink -f current)
test -f "$previous/index.html"
release=$(mktemp -d "$PWD/releases/site.XXXXXX")
link="$release.link"
response="$release.response"

switch_site() {
    ln -s "$1" "$link"
    mv -Tf "$link" current
}

cleanup() {
    rm -f "$link" "$response"
    if [ "$(readlink -f current)" = "$release" ]; then
        switch_site "$previous"
        echo "Verification failed. Restored $previous" >&2
    fi
    rm -rf "$release"
}
trap cleanup EXIT
trap "exit 1" HUP INT TERM

verify() {
    curl -fsS --max-time 15 "https://tungo-ui.ru/$1" -o "$response"
    cmp "$response" "$2"
}

tar -xf - --no-same-owner -C "$release"
test -z "$(find "$release" -type l -print -quit)"
chmod -R u=rwX,go=rX "$release"
test -s "$release/index.html"
verify "" "$previous/index.html"
switch_site "$release"
verify "" "$release/index.html"
find "$release" -type f -print | while IFS= read -r file; do
    verify "${file#"$release"/}" "$file"
done
rm -f "$response"
trap - EXIT HUP INT TERM
echo "Published $release; previous site: $previous"
'
