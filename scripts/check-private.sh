#!/bin/bash
# Looks for anything about you or this Mac in what is meant for other people: the names of your folders,
# the name of this Mac and the ID of its disk, and e-mail addresses, also inside a signature. When it finds
# something it says where and stops, and so do make-app.sh and make-dmg.sh, which use this.
#
# Your name in the credits and your own links are meant to be there, so it doesn't look for those.
#
# Usage:  ./scripts/check-private.sh <folder>        the app or the installer, the way people get it
#         ./scripts/check-private.sh --code          every file that Git keeps. A test does this too
#         ./scripts/check-private.sh --history       who made each change, and what was written about it
#
# The last two look at this project, or at the folder of another one that you name after them. Use both
# before anybody else can see the code.
set -euo pipefail
export LC_ALL=C

WHAT="folder"
case "${1:-}" in
    --code | --history) WHAT="${1#--}"; FOLDER="$(cd "${2:-$(dirname "$0")/..}" && pwd)" ;;
    *) FOLDER="${1:?Which folder should it look in?}" ;;
esac

PLACES=("$HOME")
# What the Mac itself is called.
for name in "$(scutil --get LocalHostName 2>/dev/null || true)" "$(scutil --get ComputerName 2>/dev/null || true)" "$(hostname -s 2>/dev/null || true)"; do
    # A name as plain as "Mac" says nothing about you, and is in every app.
    if (( ${#name} > 5 )); then PLACES+=("$name"); fi
done
# And the ID of its disk, which never changes. Finder likes to write that down.
DISK="$(diskutil info -plist /System/Volumes/Data 2>/dev/null | plutil -extract VolumeUUID raw -o - - 2>/dev/null || true)"
if [[ -n "$DISK" ]]; then PLACES+=("$DISK"); fi

PATTERN='[A-Za-z0-9._%+-]{3,}@[A-Za-z0-9.-]{3,}\.[A-Za-z]{2,}'
FINE='^$'
if [[ "$WHAT" == folder ]]; then
    # Every folder of yours has your account in its path, and your temporary folder has a code for it. Finder
    # also writes a path with colons.
    PLACES+=("/Users/" ":Users:" "/var/folders/" ":var:folders:")
else
    # The code talks about such places itself. So here it looks for real ones: a folder with somebody's name,
    # and the name that macOS gives a Mac. And for keys, because those never belong in here.
    PATTERN+='|/Users/[A-Za-z0-9._-]{2,}|[A-Za-z0-9]+s-(MacBook|iMac|Mac)[A-Za-z0-9.-]*'
    PATTERN+='|sk-ant-[A-Za-z0-9_-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[abeprs]-[A-Za-z0-9-]{10,}|BEGIN [A-Z ]*PRIVATE KEY'
    # These addresses say nothing about anybody.
    FINE='@(example\.[a-z]+|anthropic\.com|users\.noreply\.github\.com|noreply\.github\.com|github\.com)$'
fi
# Pages in Claude that only you can open. Claude writes such a link under a change by itself, so not in the history.
if [[ "$WHAT" == code ]]; then PATTERN+='|claude\.ai/(code|chat|artifact|project)/[A-Za-z0-9_-]{8,}'; fi

TEMPORARY="$(mktemp -d)"
trap 'rm -rf "$TEMPORARY"' EXIT
if [[ "$WHAT" == history ]]; then git -C "$FOLDER" log --all --format='%an <%ae>%n%cn <%ce>%n%B' > "$TEMPORARY/history"; fi
all_files() {
    case "$WHAT" in
        folder) find "$FOLDER" -type f -print0 ;;
        code) (cd "$FOLDER" && git ls-files -z | while IFS= read -r -d '' file; do if [[ -f "$file" ]]; then printf '%s\0' "$FOLDER/$file"; fi; done) ;;
        history) printf '%s\0' "$TEMPORARY/history" ;;
    esac
}

found="" looked=0
while IFS= read -r -d '' file; do
    looked=$(( looked + 1 ))
    # Without the empty bytes, words that a Mac writes with two bytes for every letter can be read too.
    tr -d '\000' < "$file" > "$TEMPORARY/words"
    what="$(grep -a -o -E -e "$PATTERN" "$TEMPORARY/words" | grep -a -v -E -e "$FINE" | sort -u | tr '\n' ' ' || true)"
    for place in "${PLACES[@]}"; do
        if grep -a -q -F -e "$place" "$TEMPORARY/words"; then what+="$place "; fi
    done
    # A key that came out of a keychain isn't made of words, so that goes by its name.
    if [[ "$WHAT" == code && "$file" =~ \.(p12|pfx|p8|keychain(-db)?)$ ]]; then what+="a key "; fi
    if [[ -n "$what" ]]; then
        name="${file#"$FOLDER"/}"
        if [[ "$WHAT" == history ]]; then name="The history"; fi
        echo "    $name has: $what" >&2
        found=yes
    fi
done < <(all_files)

if (( looked == 0 )); then
    echo "ERROR: there is nothing to look at in $FOLDER." >&2
    exit 1
fi
if [[ -n "$found" ]]; then
    echo "ERROR: that is still in what other people would get. Not finishing." >&2
    exit 1
fi
echo "==> Nothing about you or this Mac is in it"
