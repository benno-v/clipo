#!/bin/bash
# Builds the app and wraps it into a real Mac app: build/<its name>.app
#
# The name comes from scripts/Info.plist and is the same as Brand.name in the code. Inside, it
# stays CaptureOnly, so macOS keeps your permissions when the name changes.
#
# Why: macOS only lists proper apps (with a bundle identifier) under
# Privacy & Security > Screen Recording. A bare `swift run` binary is not one.
#
# Usage:  ./scripts/make-app.sh                  your own app (release build, the default)
#         ./scripts/make-app.sh debug            the same as a debug build
#         ./scripts/make-app.sh share <folder>   the app for other people, made in that folder. make-dmg.sh uses this
#
# The app for other people is the same app, except for four things:
# - It runs on Macs with an Apple chip and on Macs with an Intel chip.
# - It can't start a script, so the way through Claude Code isn't in it (docs/DISTRIBUTION.md says why).
# - Nothing in it says what your folders, your account or this Mac are called.
# - It is always signed with Ben's certificate, so macOS keeps the permissions of everybody who updates.
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CaptureOnly"
SHOWN_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$ROOT/scripts/Info.plist")"
APP="$ROOT/build/$SHOWN_NAME.app"
FOR_SHARING=""
if [[ "$CONFIG" == "share" ]]; then
    FOR_SHARING=yes
    APP="$(cd "${2:?Which folder should the app for other people be made in?}" && pwd)/$SHOWN_NAME.app"
    [[ ! -e "$APP" ]] || { echo "STOPPED: there is an app in that folder already: $APP" >&2; exit 1; }
fi

cd "$ROOT"

# Who signs it. macOS ties every permission to that, and a next version keeps them when it is signed with the
# same certificate. This only looks for the certificate. make-certificate.sh makes one (docs/LOCAL-SIGNING.md).
#   CAPTURE_ONLY_SIGN_IDENTITY="…" ./scripts/make-app.sh   uses another one ("-" is none, which is called ad-hoc)
CERTIFICATE="Clipo Signing"
# macOS doesn't look at the name but at the number, and this is the number of Ben's. It never changes, because
# then everybody who updates has to allow everything again.
BENS_NUMBER="199C6859E070F6C76426CAB800B60A79B28692BF"
NUMBERS="$(security find-identity -p codesigning 2>/dev/null | sed -n "s/^ *[0-9]*) \([0-9A-F]\{40\}\) \"$CERTIFICATE\".*/\1/p" | sort -u || true)"
if [[ -n "${CAPTURE_ONLY_SIGN_IDENTITY:-}" ]]; then
    IDENTITY="$CAPTURE_ONLY_SIGN_IDENTITY"
    echo "==> Signing with what CAPTURE_ONLY_SIGN_IDENTITY says: $IDENTITY"
elif grep -qx "$BENS_NUMBER" <<< "$NUMBERS"; then
    IDENTITY="$BENS_NUMBER"
    echo "==> Signing with $CERTIFICATE"
elif [[ -n "$FOR_SHARING" ]]; then
    echo "STOPPED: Ben's certificate isn't in the keychain of this Mac. The app for other people needs that one, or" >&2
    echo "everybody who updates has to allow everything again. docs/LOCAL-SIGNING.md says how to bring it here." >&2
    echo "Do you only want to try something? Then put CAPTURE_ONLY_SIGN_IDENTITY=- in front of the command." >&2
    exit 1
elif [[ -n "$NUMBERS" ]]; then
    IDENTITY="${NUMBERS%%$'\n'*}"
    echo "==> Signing with your own $CERTIFICATE"
else
    IDENTITY="-"
    echo ""
    echo "WARNING: signing ad-hoc, because there is no certificate called $CERTIFICATE in your keychain."
    echo "         macOS will treat every rebuild as a new app, so it asks for every permission again."
    echo "         To fix this once, run ./scripts/make-certificate.sh (docs/LOCAL-SIGNING.md says more)."
    echo ""
fi

# A copy that is open is never touched: it may be recording right now.
# It looks at this one only, so your own Clipo in Applications can stay open while you build another.
is_open() { pgrep -f "^$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)/$(basename "$1")/Contents/MacOS/$APP_NAME( |\$)" >/dev/null; }
stop_if_open() {
    if is_open "$APP"; then
        echo "" >&2
        echo "STOPPED: the app is still open, so it was not replaced." >&2
        echo "When it isn't recording, go to it and press Command and Q. Then run this again." >&2
        exit 1
    fi
}
if [[ -n "$FOR_SHARING" ]]; then
    HALVES=()
    for chip in arm64 x86_64; do
        echo "==> Building for other people ($chip)…"
        build=(swift build -c release --arch "$chip" --scratch-path "$ROOT/.build/share-$chip" -Xswiftc -DFOR_SHARING)
        "${build[@]}"
        HALVES+=("$("${build[@]}" --show-bin-path)/$APP_NAME")
    done
    echo "==> Packaging $APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    lipo -create "${HALVES[@]}" -output "$APP/Contents/MacOS/$APP_NAME"
    # Takes out what only helps when you look for a mistake: names in the code, and where it was on this Mac.
    strip -S -x "$APP/Contents/MacOS/$APP_NAME"
else
    stop_if_open
    echo "==> Building ($CONFIG)…"
    swift build -c "$CONFIG"
    BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

    stop_if_open
    echo "==> Packaging $APP"
    # Also the one from before a change of name, so there is no second copy with old code. While that
    # one is open it is left alone, and it goes the next time.
    for old in "$ROOT"/build/*.app; do
        if is_open "$old"; then echo "    left alone, because it is open: $old"; else rm -rf "$old"; fi
    done
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
fi
cp "$ROOT/scripts/Info.plist" "$APP/Contents/Info.plist"
# The add-on for the Claude app, which is a zip file with another ending. The app only hands it to
# Claude when someone presses the button, and Claude asks them before it adds it.
(cd "$ROOT/claude-extension" && zip -q -X "$APP/Contents/Resources/$SHOWN_NAME.mcpb" manifest.json server.js answer-schema.json icon.png)
# The music and the soft sounds, made by scripts/make-music.py.
mkdir -p "$APP/Contents/Resources/Music" "$APP/Contents/Resources/Sounds"
cp "$ROOT"/assets/music/*.m4a "$APP/Contents/Resources/Music/"
cp "$ROOT"/assets/sounds/*.m4a "$APP/Contents/Resources/Sounds/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# App icon: built from assets/AppIcon-1024.png with macOS's own tools (sips, iconutil).
ICON_SRC="$ROOT/assets/AppIcon-1024.png"
if [[ -f "$ICON_SRC" ]]; then
    echo "==> App icon"
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z $size $size "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z $double $double "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
    rm -rf "$(dirname "$ICONSET")"
else
    echo "WARNING: $ICON_SRC not found, the app gets the default icon."
fi

# Hardened runtime plus the App Sandbox. Entitlements: the sandbox itself, the Movies folder, the
# camera, the microphone (audio-input), and what you pick yourself: the folder to work from, and
# clips and songs. macOS has no permission for writing in a picked folder but not in a picked file.
# The app's own code never changes a clip or a song that you pick.
# No network, no other folders, no library-validation or DYLD exceptions.
# No --deep: the app has a single executable and nothing nested to sign.
echo "==> Signing (hardened runtime)…"
# A Developer ID (Apple's paid certificate for sharing apps) also needs a secure timestamp,
# which Apple's notary service requires. Local and ad-hoc signing do not.
TIMESTAMP=()
if [[ "$IDENTITY" == "Developer ID Application"* ]]; then
    TIMESTAMP=(--timestamp)
fi
codesign --force --options runtime "${TIMESTAMP[@]+"${TIMESTAMP[@]}"}" \
    --entitlements "$ROOT/scripts/CaptureOnly.entitlements" \
    --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

# Refuse to finish unless the signed app may do exactly what is in that file, and nothing more. The app
# for other people has a program for each kind of Mac in it, so this looks at each of them.
PROGRAM="$APP/Contents/MacOS/$APP_NAME"
permissions() { grep -o '<key>[^<]*</key>' | sort; }
for chip in $(lipo -archs "$PROGRAM"); do
    if [[ "$(codesign -d --architecture "$chip" --entitlements - --xml "$APP" 2>/dev/null | permissions)" != "$(permissions < "$ROOT/scripts/CaptureOnly.entitlements")" ]]; then
        echo "ERROR: the signed app doesn't have exactly the permissions in scripts/CaptureOnly.entitlements. Not finishing." >&2
        exit 1
    fi
    if [[ "$(codesign -d --architecture "$chip" --verbose=2 "$APP" 2>&1 | grep '^CodeDirectory')" != *"runtime"* ]]; then
        echo "ERROR: the signed app doesn't have the hardened runtime. Not finishing." >&2
        exit 1
    fi
    echo "==> App Sandbox and hardened runtime: on ($chip)"
done

# Refuse to finish as well when the app for other people isn't what it says at the top.
if [[ -n "$FOR_SHARING" ]]; then
    if [[ "$(lipo -archs "$PROGRAM" | xargs -n1 | sort | xargs)" != "arm64 x86_64" ]]; then
        echo "ERROR: it isn't made for both kinds of Mac. Not finishing." >&2
        exit 1
    fi
    # This is what macOS asks after an update: is it the same app as the one that got the permissions?
    if [[ "$IDENTITY" == "$BENS_NUMBER" ]]; then
        codesign --verify --all-architectures -R="identifier \"com.benvermeulen.CaptureOnly\" and certificate leaf = H\"$BENS_NUMBER\"" "$APP"
        echo "==> An update keeps the permissions"
    fi
    "$ROOT/scripts/check-hidden.sh" "$APP"
    "$ROOT/scripts/check-private.sh" "$APP"
    exit 0
fi

echo ""
echo "Done: $APP"
echo "Open it with:  open \"$APP\""
