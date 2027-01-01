#!/bin/bash
# Looks for anything in the app for other people that nobody told them about: a file that doesn't belong
# in it, code from somebody else, a way to the internet, to other programs, to passwords or to your
# keyboard, and a web address that isn't in App/Links.swift. When it finds something it says what, and
# stops. make-app.sh uses it for every app that is meant for other people.
#
# Usage:  ./scripts/check-hidden.sh <the app>
set -euo pipefail
export LC_ALL=C

APP="${1:?Which app should it look in?}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROGRAM="$APP/Contents/MacOS/CaptureOnly"

# What Clipo never uses. First the parts of macOS that go by a name, wherever that name is in the program.
# Then the functions that it would have to ask macOS for.
NAMES='NSURL(Session|Connection|Download)|NW(Connection|Listener|Browser|PathMonitor)|WKWebView|NSTask|NSAppleScript|NSUser(Unix|Script|AppleScript|Automator)Task|NSXPC|SMAppService|LSSharedFileList|CLLocationManager|CNContactStore|EKEventStore|PHPhotoLibrary|MCSession|CBCentralManager'
CALLS='^_(nw_.*|CFHTTP.*|CFSocket.*|CFStreamCreatePair.*|CFURLConnection.*|socket|connect|getaddrinfo|gethostbyname.*|system|popen|fork|vfork|exec[lv].*|posix_spawn.*|dlopen|NSCreateObjectFileImage.*|Sec(Item|Keychain|Key).*|SMLoginItem.*|SMJob.*|CGEvent(Post|TapCreate|CreateKeyboard|CreateMouse).*|AXUIElement.*|AXObserver.*|IOHID.*)$'
# Two addresses come from Apple's own tools: one is in every list of permissions, and strip leaves the other.
APPLES='^(http://www\.apple\.com/DTDs/PropertyList-1\.0\.dtd|radr://5614542)$'

found=""
report() {
    while IFS= read -r line; do
        if [[ -n "$line" ]]; then echo "    $1: $line" >&2; found=yes; fi
    done <<< "$2"
}

belongs="$(
    printf './Contents/%s\n' Info.plist PkgInfo MacOS/CaptureOnly _CodeSignature/CodeResources \
        Resources/AppIcon.icns "Resources/$(basename "$APP" .app).mcpb"
    for song in "$ROOT"/assets/music/*.m4a; do echo "./Contents/Resources/Music/$(basename "$song")"; done
    for sound in "$ROOT"/assets/sounds/*.m4a; do echo "./Contents/Resources/Sounds/$(basename "$sound")"; done
)"
files="$(cd "$APP" && find . ! -type d)"
report "A file that doesn't belong in it" "$(grep -v -x -F -e "$belongs" <<< "$files" || true)"

libraries="$(otool -arch all -L "$PROGRAM")"
report "Code that isn't from Apple or from us" "$(awk '/^\t/ && $1 !~ /^\/(System\/Library|usr\/lib)\// { print $1 }' <<< "$libraries" | sort -u)"

calls="$(nm -arch all -u -j "$PROGRAM")"
[[ -n "$calls" ]] || report "It can't be looked into" "$PROGRAM"
report "Something it should never use" "$( { grep -a -o -E "$NAMES" "$PROGRAM"; grep -E "$CALLS" <<< "$calls"; } | sort -u || true)"

addresses="$(grep -a -o -E '[a-z][a-z0-9+.-]{2,}://[A-Za-z0-9._~:/?#@!$&()*+,;=%-]{4,}' "$PROGRAM" | sort -u || true)"
known="$(grep -o -E '"[a-z]+://[^"]+"' "$ROOT/Sources/CaptureOnly/App/Links.swift" | tr -d '"')"
report "A web address that isn't in App/Links.swift" "$(grep -v -x -F -e "$known" <<< "$addresses" | grep -v -E "$APPLES" || true)"

if [[ -n "$found" ]]; then
    echo "ERROR: nobody told people about that. Not finishing." >&2
    exit 1
fi
echo "==> Nothing hidden in it: only our own files and Apple's code, and no way to the internet, to other programs or to your keyboard"
