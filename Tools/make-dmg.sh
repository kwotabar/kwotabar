#!/bin/bash
# Makes the Kwotabar disk image: a black window with Kwotabar on the left, a green arrow, and the
# Applications folder on the right, so installing is one drag. The disk itself has Kwotabar's icon. Uses only Apple's tools: hdiutil,
# and Finder to lay out the window (macOS may ask once to let Terminal control Finder).
# Usage (from the project folder): Tools/make-dmg.sh path/to/Kwotabar.app path/to/Kwotabar.dmg
# The picture is Resources/dmg-background.tiff, drawn by Tools/make-dmg-background.swift.
set -euo pipefail

APP="$1"
OUT="$2"
NAME="Kwotabar"
MOUNT="/Volumes/$NAME"

STAGE="$(mktemp -d -t kwotabar-dmg)"
RW="$(mktemp -u -t kwotabar-rw).dmg"
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
cp Resources/dmg-background.tiff "$STAGE/.background/background.tiff"

# A leftover Kwotabar disk would make the new one mount under another name.
if [ -d "$MOUNT" ]; then hdiutil detach "$MOUNT" -force -quiet || true; fi

hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"
rm -rf "$STAGE"
DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" 2>/dev/null | grep -E '^/dev/' | head -1 | awk '{print $1}')"

# Finder saves the window's look inside the disk image: icon view, no toolbar or sidebar,
# the picture behind, and the two icons placed to match the arrow in the picture.
# Finder doesn't save a tab's look, and on a Mac set to always prefer tabs (System Settings >
# Desktop & Dock) a new Finder window joins any open one as a tab. So there, Finder's windows
# are closed for a few seconds and the same folders reopened afterwards.
TABS="$(defaults read NSGlobalDomain AppleWindowTabbingMode 2>/dev/null || echo fullscreen)"
osascript >/dev/null <<OSA
tell application "Finder"
  set reopenLater to {}
  if "$TABS" is "always" and (count of Finder windows) > 0 then
    repeat with i from 1 to (count of Finder windows)
      try
        set theFolder to POSIX path of ((target of Finder window i) as alias)
        if theFolder does not start with "$MOUNT" and theFolder is not in reopenLater then set end of reopenLater to theFolder
      end try
    end repeat
    close every Finder window
    delay 1
  end if
  set theDisk to disk "$NAME"
  set theWindow to make new Finder window to theDisk
  tell container window of theDisk
    set current view to icon view
    set toolbar visible to false
    set statusbar visible to false
    set bounds to {200, 120, 840, 548}
  end tell
  set theOptions to the icon view options of container window of theDisk
  tell theOptions
    set arrangement to not arranged
    set icon size to 128
    set text size to 13
  end tell
  set background picture of theOptions to file ".background:background.tiff" of theDisk
  set position of item "$NAME.app" of theDisk to {160, 175}
  set position of item "Applications" of theDisk to {480, 175}
  close theWindow
  -- Reopen and nudge the size, which makes Finder write everything down.
  set theWindow to make new Finder window to theDisk
  delay 1
  set bounds of container window of theDisk to {200, 120, 830, 538}
  delay 1
  set bounds of container window of theDisk to {200, 120, 840, 548}
  update theDisk without registering applications
  delay 3
  close theWindow
  repeat with theFolder in reopenLater
    try
      make new Finder window to (POSIX file (theFolder as text) as alias)
    end try
  end repeat
end tell
OSA

# Wait until Finder has saved the layout, then seal the disk image.
for _ in $(seq 1 20); do [ -f "$MOUNT/.DS_Store" ] && break; sleep 0.5; done
[ -f "$MOUNT/.DS_Store" ] || { echo "Finder didn't save the window layout" >&2; exit 1; }
# The opened disk shows Kwotabar's icon (in Finder's sidebar, the window's title and the desktop):
# the icon file, and the "custom icon" flag in the disk's Finder info. Added after the layout,
# because Finder removes both while it saves the window's look.
cp Resources/AppIcon.icns "$MOUNT/.VolumeIcon.icns"
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$MOUNT"
chmod -Rf go-w "$MOUNT" || true
sync
hdiutil detach "$DEVICE" -quiet
rm -f "$OUT"
hdiutil convert "$RW" -quiet -format UDZO -imagekey zlib-level=9 -o "$OUT"
rm -f "$RW"
echo "Made $OUT"
