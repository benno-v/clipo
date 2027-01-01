#!/bin/bash
# Builds the downloadable installer, such as build/Clipo-2.4.dmg
#
# The disk image holds the app for other people (make-app.sh says how it differs from your own) and
# a link to the Applications folder, so people install by dragging one onto the other, in a branded
# window with the install guide and Ben's links (assets/installer/links.txt) as clickable icons.
# Nobody needs Terminal to install it; only building it uses Terminal. Next to it comes the same app in
# a .zip, for a Mac that refuses the disk image. Both get a .sha256 file, so anyone can check that the
# download was not changed on the way. Your own app in build/ is left alone, so it can stay open. No
# window opens while it works, unless the look of the installer has changed.
#
# Usage:  ./scripts/make-dmg.sh
#
# Optional, only with a paid Apple Developer ID (needed so other people's Macs open the app
# without a warning). Both are off unless you set them, and only then does this script
# contact Apple's notary service over the internet:
#   CAPTURE_ONLY_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   CAPTURE_ONLY_NOTARY_PROFILE="name-of-your-notarytool-keychain-profile"
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$ROOT/scripts/Info.plist")"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/scripts/Info.plist")"
# No spaces in the name of the download, so a link to it stays in one piece.
DMG="$ROOT/build/${NAME// /-}-$VERSION.dmg"
ZIP="${DMG%.dmg}.zip"
VOLUME="$NAME $VERSION"
# Finder writes down where the installer was made, and people get that too. So it isn't made in your own
# temporary folder, because that one has a code for your account in its name.
WORK="$(mktemp -d /private/tmp/installer.XXXXXX)"
STAGING="$WORK/staging"
RW_DMG="$WORK/rw.dmg"
# It only goes into build/ once everything about it has been checked.
MADE="$WORK/$(basename "$DMG")"
MADE_ZIP="$WORK/$(basename "$ZIP")"
DEVICE=""
cleanup() {
    if [[ -n "$DEVICE" ]]; then hdiutil detach "$DEVICE" -quiet -force >/dev/null 2>&1 || true; fi
    rm -rf "$WORK"
}
trap cleanup EXIT
mkdir -p "$STAGING/.background"

# 1. Build and sign the app for other people. make-app.sh stops when the finished app has no hardened
#    runtime, may do anything else than scripts/CaptureOnly.entitlements says, has something hidden in it,
#    or says something about you or this Mac.
./scripts/make-app.sh share "$STAGING"
APP="$STAGING/$NAME.app"

# 2. Who signed it (make-app.sh has checked the rest).
IDENTITY="$(codesign -d --verbose=2 "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
IDENTITY="${IDENTITY:--}"
echo "    signed by: ${IDENTITY/#-/ad-hoc (no certificate)}"

# 3. Pack it: the app, a link to /Applications, the install guide, Ben's links and a branded
#    window background. Compressed and read-only at the end.
echo "==> Making $(basename "$DMG")"
ln -s /Applications "$STAGING/Applications"
# Every step with a picture, from the first warning to a finished video (design/guide makes it).
GUIDE="How to install.pdf"
cp "$ROOT/assets/installer/$GUIDE" "$STAGING/$GUIDE"
command -v SetFile >/dev/null 2>&1 && SetFile -a E "$STAGING/$GUIDE" || true
# The disk's own icon in Finder and on the desktop: the app icon.
ICON="$APP/Contents/Resources/AppIcon.icns"
if [[ -f "$ICON" ]]; then cp "$ICON" "$STAGING/.VolumeIcon.icns"; fi

# Window background (normal and Retina in one file when tiffutil is there).
BG_NAME="background.png"
cp "$ROOT/assets/installer/background.png" "$STAGING/.background/background.png"
if command -v tiffutil >/dev/null 2>&1 && [[ -f "$ROOT/assets/installer/background@2x.png" ]]; then
    tiffutil -cathidpicheck "$ROOT/assets/installer/background.png" "$ROOT/assets/installer/background@2x.png" \
        -out "$STAGING/.background/background.tiff" >/dev/null 2>&1 && BG_NAME="background.tiff"
fi

# Ben's links as clickable .webloc files, in their own row under the call to action. Only checked https:// addresses and plain labels.
LINKS_ROW=()
LINKS_FILE="$ROOT/assets/installer/links.txt"
URL_PATTERN='^https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~@%+/=?&-]*)?$'
if [[ -f "$LINKS_FILE" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "${line// }" || "$line" == \#* ]] && continue
        label="$(echo "${line%%|*}" | sed 's/^ *//; s/ *$//')"
        url="$(echo "${line#*|}" | sed 's/^ *//; s/ *$//')"
        if [[ "$line" != *"|"* || ! "$label" =~ ^[A-Za-z0-9\ ]{1,24}$ || ! "$url" =~ $URL_PATTERN ]]; then
            echo "WARNING: skipped a line in links.txt that is not 'Label | https://address': $line"
            continue
        fi
        cat > "$STAGING/$label.webloc" <<WEBLOC
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>URL</key>
	<string>$url</string>
</dict>
</plist>
WEBLOC
        command -v SetFile >/dev/null 2>&1 && SetFile -a E "$STAGING/$label.webloc" || true
        LINKS_ROW+=("$label.webloc")
        [[ ${#LINKS_ROW[@]} -ge 6 ]] && break   # room for six links
    done < "$LINKS_FILE"
fi

# Each link gets its platform's icon (assets/installer/icons/<Label>.png), set with macOS's
# own AppKit through osascript. A link without a matching picture keeps the standard icon.
cat > "$WORK/set-icon.js" <<'JXA'
ObjC.import('AppKit');
function run(argv) {
    var image = $.NSImage.alloc.initWithContentsOfFile(argv[0]);
    if (!image || image.isNil()) { return "no image"; }
    return $.NSWorkspace.sharedWorkspace.setIconForFileOptions(image, argv[1], 0) ? "ok" : "failed";
}
JXA
for item in "$GUIDE" ${LINKS_ROW[@]+"${LINKS_ROW[@]}"}; do
    picture="$ROOT/assets/installer/icons/${item%.*}.png"
    if [[ -f "$picture" ]]; then
        result="$(osascript -l JavaScript "$WORK/set-icon.js" "$picture" "$STAGING/$item" 2>/dev/null || echo failed)"
        [[ "$result" == "ok" ]] || echo "WARNING: could not set the icon for $item ($result)."
    fi
done

# The look of the window: its background and the place of every icon. Finder keeps that in a hidden file on
# the disk, and only Finder can make one, with the window open on your screen. So that happens once, and the
# file is kept in assets/installer, next to what Finder was told. Is that still the same? Then no window opens.
LAYOUT="$ROOT/assets/installer/window-layout"
COUNT=${#LINKS_ROW[@]}
has_layout() {
    local file="$1/.DS_Store"
    [[ -f "$file" ]] && LC_ALL=C grep -aq backgroundImageAlias "$file" && (( $(LC_ALL=C grep -ao Iloc "$file" | wc -l) >= COUNT + 3 ))
}
STEP=110                                   # space between icons, narrower when there are many
if (( COUNT > 1 && 520 / (COUNT - 1) < STEP )); then STEP=$(( 520 / (COUNT - 1) )); fi
POSITIONS=""
for (( i = 0; i < COUNT; i++ )); do
    x=$(( 330 + (2 * i - (COUNT - 1)) * STEP / 2 ))
    POSITIONS+="        set position of item \"${LINKS_ROW[$i]}\" of container window to {$x, 450}"$'\n'
done
cat > "$WORK/window.applescript" <<APPLESCRIPT
tell application "Finder"
    tell disk "$VOLUME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 708}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 80
        set text size of viewOptions to 12
        set background picture of viewOptions to file ".background:$BG_NAME"
        set position of item "$NAME.app" of container window to {170, 160}
        set position of item "Applications" of container window to {490, 160}
        set position of item "$GUIDE" of container window to {520, 300}
$POSITIONS        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
APPLESCRIPT
if ! cmp -s "$WORK/window.applescript" "$LAYOUT.applescript"; then
    echo "==> The installer window has changed, so Finder arranges it. It opens on your screen for a few seconds,"
    echo "    and macOS may ask once if Terminal may control Finder. Press OK."
    hdiutil detach "/Volumes/$VOLUME" -quiet -force >/dev/null 2>&1 || true
    hdiutil create -volname "$VOLUME" -srcfolder "$STAGING" -fs HFS+ -format UDRW -ov "$RW_DMG" >/dev/null
    DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | grep -E '^/dev/' | head -1 | awk '{print $1}')"
    if ! osascript "$WORK/window.applescript"; then
        echo "ERROR: Finder didn't arrange the window, so there is no installer. In System Settings, open Privacy &" >&2
        echo "       Security, then Automation, let Terminal control Finder, and run this script again." >&2
        exit 1
    fi
    # Finder saves the look when it has time for it. Going on before that would lose it.
    for (( i = 0; i < 30; i++ )); do
        sync
        if has_layout "/Volumes/$VOLUME"; then break; fi
        sleep 1
    done
    if ! has_layout "/Volumes/$VOLUME"; then
        echo "ERROR: Finder didn't save the look of the window, so there is no installer. Run this script again." >&2
        exit 1
    fi
    # Finder also writes down the ID of the disk in this Mac. It is the same in everything you make, and
    # nobody needs it to see the background, so it goes out.
    ID="$(diskutil info -plist /System/Volumes/Data | plutil -extract VolumeUUID raw -o - -)"
    perl -0777 -pe "s/${ID:?}/00000000-0000-0000-0000-000000000000/g" "/Volumes/$VOLUME/.DS_Store" > "$LAYOUT"
    cp "$WORK/window.applescript" "$LAYOUT.applescript"
    hdiutil detach "$DEVICE" -quiet || hdiutil detach "$DEVICE" -force -quiet
    DEVICE=""
fi
cp "$LAYOUT" "$STAGING/.DS_Store"

# The disk itself, out of Finder's sight. It has to say that it has an icon of its own.
hdiutil create -volname "$VOLUME" -srcfolder "$STAGING" -fs HFS+ -format UDRW -ov "$RW_DMG" >/dev/null
LOOK="$WORK/look"
mkdir "$LOOK"
if command -v SetFile >/dev/null 2>&1; then
    DEVICE="$(hdiutil attach -readwrite -noverify -nobrowse -noautoopen -mountpoint "$LOOK" "$RW_DMG" | grep -E '^/dev/' | head -1 | awk '{print $1}')"
    SetFile -a C "$LOOK" || echo "WARNING: the disk doesn't get an icon of its own."
    sync
    hdiutil detach "$DEVICE" -quiet || hdiutil detach "$DEVICE" -force -quiet
    DEVICE=""
fi
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$MADE" >/dev/null

# 4. Sign the disk image itself, only with a Developer ID. Any other signature means nothing on
#    somebody else's Mac.
if [[ "$IDENTITY" == "Developer ID Application"* ]]; then
    codesign --force --timestamp --sign "$IDENTITY" "$MADE"
fi

# 5. Optional: Apple notarisation (only with a Developer ID and a notary profile).
if [[ -n "${CAPTURE_ONLY_NOTARY_PROFILE:-}" ]]; then
    if [[ "$IDENTITY" != "Developer ID Application"* ]]; then
        echo "ERROR: notarisation needs a Developer ID Application certificate." >&2
        exit 1
    fi
    echo "==> Sending to Apple's notary service (this contacts Apple)…"
    xcrun notarytool submit "$MADE" --keychain-profile "$CAPTURE_ONLY_NOTARY_PROFILE" --wait
    xcrun stapler staple "$MADE"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$MADE"
fi

# 6. Open the finished installer and look at what is really in it, because this is what other people get.
echo "==> Looking inside the finished installer"
DEVICE="$(hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$LOOK" "$MADE" | grep -E '^/dev/' | head -1 | awk '{print $1}')"
codesign --verify --strict "$LOOK/$NAME.app"
"$ROOT/scripts/check-private.sh" "$LOOK"
[[ -f "$LOOK/.VolumeIcon.icns" ]] || echo "WARNING: the disk has no icon of its own. That is only about looks."
if ! has_layout "$LOOK"; then
    echo "ERROR: the installer window has lost its look, so nothing was put in build/. Run this script again." >&2
    exit 1
fi

# 7. A newer macOS can call a disk image that Apple hasn't checked damaged, and then there is no way to
#    open it. So the app that is in there also comes in a .zip. It has to come out of that the same.
ditto -c -k --norsrc --noextattr --keepParent "$LOOK/$NAME.app" "$MADE_ZIP"
ditto -x -k "$MADE_ZIP" "$WORK/unpacked"
codesign --verify --strict "$WORK/unpacked/$NAME.app"
diff -r "$LOOK/$NAME.app" "$WORK/unpacked/$NAME.app"
hdiutil detach "$DEVICE" -quiet || hdiutil detach "$DEVICE" -force -quiet
DEVICE=""

# 8. Everything is fine, so both can go to build/, with a checksum for the download page. Opening the installer
#    left a label on it, with the ID of the disk in this Mac. That isn't in the file, but it can travel along.
#    macOS can't put that label on a file that is read-only, so you can open it before you send it.
xattr -c "$MADE" "$MADE_ZIP"
chmod 444 "$MADE" "$MADE_ZIP"
mkdir -p "$(dirname "$DMG")"
mv -f "$MADE" "$DMG"
mv -f "$MADE_ZIP" "$ZIP"
cd "$(dirname "$DMG")"
for file in "$(basename "$DMG")" "$(basename "$ZIP")"; do shasum -a 256 "$file" > "$file.sha256"; done

echo ""
echo "Done: $DMG"
echo "SHA-256: $(cut -d' ' -f1 "$DMG.sha256")"
echo "The same app for a Mac that says the installer is damaged: $ZIP"
if [[ "$IDENTITY" != "Developer ID Application"* ]]; then
    echo ""
    echo "NOTE: this app is not signed with an Apple Developer ID, so on other Macs macOS will"
    echo "      block it at first and people must allow it in System Settings > Privacy &"
    echo "      Security > Open Anyway. The steps are in the installer ($GUIDE)"
    echo "      and in docs/INSTALL.md."
fi
