#!/bin/zsh
# make-dmg.zsh — builds the branded Mapper.dmg (the "drag Mapper to Applications" window).
# Usage:   zsh Tools/make-dmg.zsh <path to Mapper.app> <output .dmg>
#
# A DMG's window layout (background picture, icon positions, window size) is stored by Finder in a
# hidden file on the disk image. So this script makes a writable image, asks Finder to arrange its
# window, then turns it into the compressed read-only image people download. A Finder window opens
# briefly while it runs, and macOS may ask once for permission to control Finder.
set -eu
cd "${0:A:h}/.."
app=${1:A}; output=${2:A}
work=$(mktemp -d)

# 1. The folder that becomes the disk: the app, a shortcut to Applications, and the hidden background.
mkdir -p "$work/disk/.background"
ditto "$app" "$work/disk/Mapper.app"
ln -s /Applications "$work/disk/Applications"
swift Tools/make-dmg-background.swift "$work/bg.png" 1
swift Tools/make-dmg-background.swift "$work/bg@2x.png" 2
# One .tiff holding both sizes, so Retina screens get the sharp version.
tiffutil -cathidpicheck "$work/bg.png" "$work/bg@2x.png" -out "$work/disk/.background/background.tiff" >/dev/null

# 2. A writable disk image, mounted so Finder can arrange it.
hdiutil create -volname "Mapper" -srcfolder "$work/disk" -fs HFS+ -format UDRW -ov "$work/writable.dmg" >/dev/null
mount=$(hdiutil attach -readwrite -noverify -noautoopen "$work/writable.dmg" | sed -n 's|.*\(/Volumes/.*\)$|\1|p' | tail -1)
volume=${mount:t}      # usually "Mapper"; macOS adds a number if a disk with that name is already open

# 3. Finder lays out the window: 660 × 400, big icons at fixed spots over the background's arrow.
osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "$volume"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 548}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 128
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "Mapper.app" of container window to {165, 205}
        set position of item "Applications" of container window to {495, 205}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
APPLESCRIPT
sync
hdiutil detach "$mount" -quiet

# 4. Compress to the final read-only image and sign it with the Developer ID certificate.
rm -f "$output"
hdiutil convert "$work/writable.dmg" -format UDZO -imagekey zlib-level=9 -o "$output" >/dev/null
codesign --sign "Developer ID Application" --timestamp "$output"
rm -rf "$work"
echo "Wrote $output"
