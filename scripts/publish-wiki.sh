#!/bin/sh
# Publishes docs/wiki/*.md to the GitHub wiki of this repository.
#
# The wiki is its own small git repository (clipo.wiki.git). This script
# copies the pages there, turns links like "Installation.md" into wiki links
# ("Installation"), copies the images from docs/assets into the wiki's images
# folder, and pushes. It only talks to GitHub through your own git login.
#
# Everybody who can see the wiki can also see who changed it. So it stops when Git
# would write the name of this Mac under the change, or any other private address.
#
# One-time setup: on GitHub, open the repository's Wiki tab and click
# "Create the first page", then "Save page". GitHub only creates the wiki
# repository after that first page exists.
#
# Usage:  ./scripts/publish-wiki.sh
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REMOTE="${CAPTURE_ONLY_WIKI_REMOTE:-https://github.com/benno-v/clipo.wiki.git}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

NAME="$(git -C "$ROOT" config user.name || true)" ADDRESS="$(git -C "$ROOT" config user.email || true)"
if [ -z "$NAME" ] || [ -z "$ADDRESS" ]; then
    echo "ERROR: Git doesn't know which name and address to write under your changes. It would make them up from your account and the name of this Mac." >&2
    echo "GitHub has an address for you that says nothing about you. It is on github.com, under Settings > Emails. Type these two lines in this folder:" >&2
    echo "    git config user.name \"Your name\"" >&2
    echo "    git config user.email that@address" >&2
    exit 1
fi

echo "==> Cloning the wiki"
git clone --quiet "$REMOTE" "$WORK/wiki"

echo "==> Copying pages"
find "$WORK/wiki" -maxdepth 1 -name '*.md' -delete
for page in "$ROOT"/docs/wiki/*.md; do
    name="$(basename "$page")"
    [ "$name" = "README.md" ] && continue
    # Page.md -> Page (wiki links), ../assets/x -> images/x (wiki images)
    sed -e 's#](\([A-Za-z0-9_-]*\)\.md)#](\1)#g' \
        -e 's#](\([A-Za-z0-9_-]*\)\.md\(\#[^)]*\))#](\1\2)#g' \
        -e 's#\.\./assets/#images/#g' \
        "$page" > "$WORK/wiki/$name"
done

echo "==> Copying images"
mkdir -p "$WORK/wiki/images"
for img in "$ROOT"/docs/assets/*; do
    case "$img" in *.svg|*.png|*.jpg|*.jpeg|*.gif) cp "$img" "$WORK/wiki/images/" ;; esac
done

cd "$WORK/wiki"
git add -A
if git diff --cached --quiet; then
    echo "The wiki is already up to date."
    exit 0
fi
git -c user.name="$NAME" -c user.email="$ADDRESS" commit --quiet -m "Update wiki from docs/wiki"
"$ROOT/scripts/check-private.sh" --history "$WORK/wiki"
echo "==> Pushing"
git push --quiet
echo "Done: https://github.com/benno-v/clipo/wiki"
