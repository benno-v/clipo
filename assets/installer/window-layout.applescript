tell application "Finder"
    tell disk "Clipo 2.4"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 708}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 80
        set text size of viewOptions to 12
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "Clipo.app" of container window to {170, 160}
        set position of item "Applications" of container window to {490, 160}
        set position of item "How to install.pdf" of container window to {520, 300}
        set position of item "GitHub.webloc" of container window to {110, 450}
        set position of item "YouTube.webloc" of container window to {220, 450}
        set position of item "Substack.webloc" of container window to {330, 450}
        set position of item "Claude.webloc" of container window to {440, 450}
        set position of item "X.webloc" of container window to {550, 450}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
